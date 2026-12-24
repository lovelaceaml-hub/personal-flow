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

/// The Dynamic Island and this Live Activity are always dark.
private let accent = FlowTheme.accent.color(for: .dark)

struct FlowLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlowActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.state.phase == "recording" ? "waveform" : "mic.fill")
                    .font(.title2)
                    .foregroundStyle(context.state.phase == "recording" ? .red : accent)
                    .symbolEffect(.pulse, isActive: context.state.phase == "recording")

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.statusText)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Style: \(context.state.toneName)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }

                Spacer()

                if context.state.phase == "recording" {
                    RecordingTimer(context: context)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.white)

                    Link(destination: URL(string: "personalflow://stop-flow")!) {
                        Text("Stop")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.red.opacity(0.85), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Stop and save note")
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
                            .foregroundStyle(context.state.phase == "recording" ? .red : accent)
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
                    if context.state.phase == "recording" {
                        HStack {
                            RecordingTimer(context: context)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Link("Stop", destination: URL(string: "personalflow://stop-flow")!)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                                .accessibilityLabel("Stop and save note")
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.phase == "recording" ? "waveform" : "mic.fill")
                    .foregroundStyle(context.state.phase == "recording" ? .red : accent)
            } compactTrailing: {
                if context.state.phase == "recording" {
                    RecordingTimer(context: context)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.red)
                } else {
                    Text("Flow")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                }
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(context.state.phase == "recording" ? .red : accent)
            }
        }
    }
}

/// Counts by itself, so it stays right while the app is in the background.
private struct RecordingTimer: View {
    let context: ActivityViewContext<FlowActivityAttributes>

    var body: some View {
        let start = context.attributes.startedAt
        Text(timerInterval: start...max(start, context.state.expiresAt), countsDown: false)
            .multilineTextAlignment(.trailing)
            // Without a width this text takes all the space it is offered.
            .frame(maxWidth: 56, alignment: .trailing)
    }
}

struct StartFlowControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.anthony.personalflow.control.start") {
            ControlWidgetButton(action: StartFlowControlIntent()) {
                Label("Quick Note", systemImage: "mic.badge.plus")
            }
        }
        .displayName("Quick Note")
        .description("Records a voice note in Personal Flow.")
    }
}
