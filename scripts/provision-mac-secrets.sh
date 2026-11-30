#!/bin/bash
# Provision Personal Flow v2 Mac Keychain + Secret GitHub Gist + DB migration.
# Never prints secret values to stdout.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="$HOME/Projects/.env.local"
GH_BIN="$HOME/.local/bin/gh"
[ -x "$GH_BIN" ] || GH_BIN="$(command -v gh || true)"

OPENAI_KEY=""
if [ -f "$ENV_FILE" ]; then
  OPENAI_KEY="$(grep -E '^OPENAI_API_KEY=' "$ENV_FILE" | head -n1 | cut -d= -f2- | tr -d '\r"' || true)"
fi

GH_TOKEN=""
if [ -n "${GH_BIN:-}" ]; then
  GH_TOKEN="$("$GH_BIN" auth token 2>/dev/null || true)"
fi

AES_KEY="$(openssl rand -base64 32)"

# Compile and run a small one-shot Swift provisioner against PersonalFlowContracts
WORK_DIR="$(mktemp -d /tmp/pf-provision.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "$WORK_DIR/main.swift" <<'SWIFT'
import Foundation
import PersonalFlowContracts

@main
struct Provisioner {
    static func main() async throws {
        let env = ProcessInfo.processInfo.environment
        let vault = KeychainVault()
        var cfg = vault.loadConfig()

        if cfg.openAIKey.isEmpty, let oai = env["PF_OAI"], !oai.isEmpty {
            cfg.openAIKey = oai
        }
        if cfg.githubToken.isEmpty, let ght = env["PF_GHT"], !ght.isEmpty {
            cfg.githubToken = ght
        }
        if cfg.gistAESKeyBase64.isEmpty, let aes = env["PF_AES"], !aes.isEmpty {
            cfg.gistAESKeyBase64 = aes
        }

        let db = try FlowDatabase.defaultDatabase()
        let sync = EncryptedGistSync()

        if cfg.gistID.isEmpty && !cfg.githubToken.isEmpty && !cfg.gistAESKeyBase64.isEmpty {
            let snap = SyncSnapshot(
                vocabulary: db.listVocabulary(),
                snippets: db.listSnippets(),
                tones: db.listTones(),
                appToneMappings: db.listAppToneMappings(),
                transforms: db.listTransforms(),
                notes: db.listNotes(),
                recentHistory: Array(db.listHistory(limit: 200))
            )
            cfg.gistID = try await sync.createSecretGist(
                token: cfg.githubToken,
                initialSnapshot: snap,
                keyBase64: cfg.gistAESKeyBase64
            )
            print("Created encrypted Secret GitHub Gist.")
        }

        try vault.saveConfig(cfg)
        print("Saved KeychainVault (OpenAI: \(cfg.hasASRKey ? "set" : "missing"), Anthropic: \(cfg.hasAnthropicKey ? "set" : "not set yet - using OpenAI failover"), Gist Sync: \(cfg.hasSyncConfig ? "ready" : "missing")).")

        if cfg.hasSyncConfig {
            _ = try await sync.syncNow(database: db, config: cfg)
            print("Initial encrypted Gist sync complete (Vocab: \(db.listVocabulary().count), Snippets: \(db.listSnippets().count), History: \(db.listHistory(limit: 500).count)).")
        }
    }
}
SWIFT

swiftc \
  -parse-as-library \
  -I /tmp/pf-swiftpm/contracts/arm64-apple-macosx/debug/Modules \
  -L /tmp/pf-swiftpm/contracts/arm64-apple-macosx/debug \
  -lPersonalFlowContracts \
  -lsqlite3 \
  "$WORK_DIR/main.swift" -o "$WORK_DIR/provisioner" 2>/dev/null || {
    # Ensure PersonalFlowContracts static/object files are built first
    swift build --package-path "$ROOT/shared/PersonalFlowContracts" --scratch-path /tmp/pf-swiftpm/contracts >/dev/null
    # Link against built objects cleanly via temporary SwiftPM package
    cat > "$WORK_DIR/Package.swift" <<PKG
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Provisioner",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "$ROOT/shared/PersonalFlowContracts")],
    targets: [.executableTarget(name: "Provisioner", dependencies: [.product(name: "PersonalFlowContracts", package: "PersonalFlowContracts")], path: ".")]
)
PKG
    PF_OAI="$OPENAI_KEY" PF_GHT="$GH_TOKEN" PF_AES="$AES_KEY" \
      swift run --package-path "$WORK_DIR" --scratch-path /tmp/pf-swiftpm/provisioner
    exit 0
  }

PF_OAI="$OPENAI_KEY" PF_GHT="$GH_TOKEN" PF_AES="$AES_KEY" "$WORK_DIR/provisioner"
