import ActivityKit
import AppIntents
import PersonalFlowContracts
import SwiftUI
import WidgetKit

@main
struct PersonalFlowWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FlowLiveActivityWidget()
        StartFlowControlWidget()
    }
}

struct FlowLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlowActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.state.phase == "recording" ? "waveform" : "mic.fill")
                    .font(.title2)
                    .foregroundStyle(context.state.phase == "recording" ? .red : .cyan)
                    .symbolEffect(.pulse, isActive: context.state.phase == "recording")

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.statusText)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Tone: \(context.state.toneName)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }

                Spacer()

                Link(destination: URL(string: "pff13dffad81c8://quick-note")!) {
                    Image(systemName: "note.text.badge.plus")
                        .font(.callout.weight(.semibold))
                        .padding(8)
                        .background(.white.opacity(0.16), in: Circle())
                        .foregroundStyle(.white)
                }

                Link(destination: URL(string: "pff13dffad81c8://stop-flow")!) {
                    Text("Stop")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.red.opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .padding(14)
            .activityBackgroundTint(.black.opacity(0.82))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.phase == "recording" ? "waveform" : "mic.fill")
                            .foregroundStyle(context.state.phase == "recording" ? .red : .cyan)
                        Text(context.state.statusText)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.toneName)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.15), in: Capsule())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text("Session ends \(context.state.expiresAt, style: .relative)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Link("Quick Note", destination: URL(string: "pff13dffad81c8://quick-note")!)
                            .font(.caption.weight(.semibold))
                        Link("Stop Flow", destination: URL(string: "pff13dffad81c8://stop-flow")!)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.phase == "recording" ? "waveform" : "mic.fill")
                    .foregroundStyle(context.state.phase == "recording" ? .red : .cyan)
            } compactTrailing: {
                if context.state.phase == "recording" {
                    Text(String(format: "%d:%02d", context.state.elapsedSeconds / 60, context.state.elapsedSeconds % 60))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.red)
                } else {
                    Text("Flow")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.cyan)
                }
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(context.state.phase == "recording" ? .red : .cyan)
            }
        }
    }
}

struct StartFlowControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Personal Flow"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct StartFlowControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.personalflow.pff13dffad81c8.control.start") {
            ControlWidgetButton(action: StartFlowControlIntent()) {
                Label("Personal Flow", systemImage: "waveform")
            }
        }
        .displayName("Personal Flow")
        .description("Start warm voice dictation session.")
    }
}
