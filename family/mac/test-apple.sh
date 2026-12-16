#!/bin/bash
set -euo pipefail
umask 077
w="$(mktemp -d -t pf-family)"
trap '/usr/bin/trash "$w"' EXIT
cd "$(dirname "$0")/../.."
cp family/mac/AppleTest.swift "$w/AppleTest.swift"
d=shared/PersonalFlowContracts/Sources/PersonalFlowContracts;sed -n '1,/^struct FamilyTransport:/{ /^struct FamilyTransport:/!p; }' "$d/FamilyConnection.swift" > "$w/Link.swift";sed -n '/^struct FamilySocketFactory/,$p' "$d/FamilyConnection.swift" >> "$w/Link.swift";sed -n '1,/^struct URLSessionRealtimeWebSocketFactory/{ /^struct URLSessionRealtimeWebSocketFactory/!p; }' "$d/OpenAIRealtimeStreamer.swift" >> "$w/Link.swift"
head -32 "$d/OpenAITranscriber.swift" >> "$w/Link.swift"
taskpolicy -b nice -n 19 xcrun swiftc -swift-version 6 -parse-as-library "$w/AppleTest.swift" "$w/Link.swift" -o "$w/CheckPhone" > "$w/swift.log" 2>&1 || { head -20 "$w/swift.log";exit 1; }
cd family/mac;node localApple.mjs "$w/CheckPhone";date
