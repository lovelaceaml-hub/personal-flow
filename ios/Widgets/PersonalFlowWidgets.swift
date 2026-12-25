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
        DictateControlWidget()
    }
}

/// The Dynamic Island and this Live Activity are always dark.
private let accent = FlowTheme.accent.color(for: .dark)

struct FlowLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlowActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.isRecording ? "waveform" : "mic.fill")
                    .font(.title2)
                    .foregroundStyle(context.isRecording ? .red : accent)
                    .symbolEffect(.pulse, isActive: context.isRecording)

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(context.detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }

                Spacer()

                if context.isRecording {
                    RecordingTimer(context: context)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.white)

                    StopControl(context: context) {
                        Text("Stop")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.red.opacity(0.85), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(14)
            .activityBackgroundTint(.black.opacity(0.82))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.isRecording ? "waveform" : "mic.fill")
                            .foregroundStyle(context.isRecording ? .red : accent)
                        Text(context.title)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.attributes.isDictation != true {
                        Text(context.state.toneName)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.15), in: Capsule())
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.isRecording {
                        HStack {
                            RecordingTimer(context: context)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            StopControl(context: context) {
                                Text("Stop").font(.caption.weight(.semibold)).foregroundStyle(.red)
                            }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.isRecording ? "waveform" : "mic.fill")
                    .foregroundStyle(context.isRecording ? .red : accent)
            } compactTrailing: {
                if context.isRecording {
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
                    .foregroundStyle(context.isRecording ? .red : accent)
            }
        }
    }
}

private extension ActivityViewContext<FlowActivityAttributes> {
    /// A dictation renews its sign every few seconds. Without that, the app is gone and the microphone is off.
    var isRecording: Bool { state.phase == "recording" && !(isStale && attributes.isDictation == true) }
    var title: String { state.phase == "recording" && !isRecording ? "Stopped" : state.statusText }
    var detail: String {
        guard attributes.isDictation == true else { return "Style: \(state.toneName)" }
        return isRecording ? "Finish in the keyboard" : "Open Personal Flow to save it"
    }
}

/// Stop for a note opens the app, where the note appears. Stop for a dictation leaves the person where they are.
private struct StopControl<Label: View>: View {
    let context: ActivityViewContext<FlowActivityAttributes>
    @ViewBuilder let label: Label

    var body: some View {
        if context.attributes.isDictation == true {
            Button(intent: StopDictationIntent()) { label }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop and save dictation")
        } else {
            Link(destination: URL(string: "personalflow://stop-flow")!) { label }
                .accessibilityLabel("Stop and save note")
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

struct DictateControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.anthony.personalflow.control.dictate") {
            ControlWidgetButton(action: DictateControlIntent()) {
                Label("Dictate", systemImage: "waveform")
            }
        }
        .displayName("Dictate")
        .description("Starts listening without opening Personal Flow. Finish in the keyboard. Press again to stop and save.")
    }
}
