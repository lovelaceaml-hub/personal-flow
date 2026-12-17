import Foundation
import PersonalFlowCore

// Launch with exactly one profile UUID. No archive path, network listener or credentials.
guard CommandLine.arguments.count == 2, let profile = UUID(uuidString: CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("Usage: PersonalFlowMCP <profile-uuid>\n".utf8))
    exit(64)
}
let store = MeetingShareStore(profileID: profile)

func send(_ object: [String: Any]) {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
}

func reply(_ id: Any, _ result: [String: Any]) {
    send(["jsonrpc": "2.0", "id": id, "result": result])
}

func error(_ id: Any, _ code: Int, _ message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

let tools: [[String: Any]] = [
    ["name": "list_meetings", "description": "List explicitly shared meetings.",
     "inputSchema": ["type": "object", "properties": [String: String](), "additionalProperties": false] as [String: Any]],
    ["name": "search_meetings", "description": "Search explicitly shared meeting titles and transcripts.",
     "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]], "required": ["query"], "additionalProperties": false] as [String: Any]],
    ["name": "read_meeting", "description": "Read one explicitly shared meeting by ID.",
     "inputSchema": ["type": "object", "properties": ["id": ["type": "string"]], "required": ["id"], "additionalProperties": false] as [String: Any]]
]

while let line = readLine() {
    guard let data = line.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          obj["jsonrpc"] as? String == "2.0", let method = obj["method"] as? String else {
        error(NSNull(), -32700, "Invalid JSON-RPC request")
        continue
    }
    guard let id = obj["id"] else { continue }
    let params = obj["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let requested = params["protocolVersion"] as? String ?? ""
        let supported = ["2024-11-05", "2025-03-26", "2025-06-18"]
        reply(id, ["protocolVersion": supported.contains(requested) ? requested : "2025-06-18",
                   "capabilities": ["tools": [String: String]()],
                   "serverInfo": ["name": "personal-flow-meetings", "version": "1.0"]])
    case "ping": reply(id, [:])
    case "tools/list": reply(id, ["tools": tools])
    case "tools/call":
        guard let name = params["name"] as? String else { error(id, -32602, "Missing tool name"); continue }
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            let result: Any
            switch name {
            case "list_meetings":
                guard args.isEmpty else { error(id, -32602, "Unexpected arguments"); continue }
                result = try store.list().map { ["id": $0.id.uuidString, "title": $0.title,
                    "startedAt": ISO8601DateFormatter().string(from: $0.startedAt)] }
            case "search_meetings":
                guard args.count == 1, let q = args["query"] as? String else { error(id, -32602, "Expected query"); continue }
                result = try store.search(q).map { ["id": $0.id.uuidString, "title": $0.title] }
            case "read_meeting":
                guard args.count == 1, let raw = args["id"] as? String, let uuid = UUID(uuidString: raw) else {
                    error(id, -32602, "Expected meeting UUID"); continue
                }
                guard let meeting = try store.read(uuid) else {
                    reply(id, ["isError": true, "content": [["type": "text", "text": "Meeting is not shared."]]])
                    continue
                }
                result = ["id": meeting.id.uuidString, "title": meeting.title, "transcript": meeting.transcript]
            default: error(id, -32602, "Unknown tool"); continue
            }
            let encoded = try JSONSerialization.data(withJSONObject: result)
            reply(id, ["content": [["type": "text", "text": String(decoding: encoded, as: UTF8.self)]]])
        } catch {
            reply(id, ["isError": true, "content": [["type": "text", "text": "Unable to read shared meetings."]]])
        }
    default: error(id, -32601, "Method not found")
    }
}
