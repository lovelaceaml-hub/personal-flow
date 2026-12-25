import SwiftUI

/// Ask AI: a conversation about the person's own records, the same on both devices. On a phone it is a sheet
/// with a Close button, in the Mac window a page.
public struct AskView: View {
    @Bindable private var model: AskModel
    private let config: CloudConfig
    private let close: (() -> Void)?
    private let open: (AskSource) -> Void
    @FocusState private var typing: Bool
    @State private var showsPast = false
    @State private var deleting: AskConversation?

    public init(model: AskModel, config: CloudConfig, close: (() -> Void)? = nil, open: @escaping (AskSource) -> Void) {
        self.model = model
        self.config = config
        self.close = close
        self.open = open
    }

    private var turns: [AskTurn] { model.current.turns }
    private var canAsk: Bool { AskModel.canAsk(config) }

    public var body: some View {
        VStack(spacing: 0) {
            header
            if showsPast { past } else { conversation }
        }
        .task { await model.forgetMissing() }
        .confirmationDialog("Send this question?", isPresented: Binding(get: { model.request != nil }, set: { shown in
            // Tapping beside it. A button has already taken the request.
            if !shown, model.request != nil { model.stop() }
        }), titleVisibility: .visible, presenting: model.request) { request in
            Button("Send and ask") { model.confirm(request, config: config) }
            Button("Only show matches") { model.showMatches(request) }
            Button("Cancel", role: .cancel) { model.stop() }
        } message: { request in
            Text("\(request.contents) go to \(AskModel.service(config)). Nothing else is sent. It usually costs about 1 cent.")
        }
        .confirmationDialog("Delete this conversation?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { conversation in
            Button("Delete conversation", role: .destructive) { model.delete(conversation) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Your meetings, notes and dictations stay.") }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            icon(showsPast ? "Back to the conversation" : "Past conversations", showsPast ? "chevron.left" : "clock.arrow.circlepath") {
                showsPast.toggle()
            }
            .disabled(!showsPast && model.conversations.isEmpty)
            icon("New conversation", "square.and.pencil") {
                model.startOver()
                showsPast = false
                typing = true
            }
            .disabled(model.asking != nil || (turns.isEmpty && !showsPast))
            Spacer(minLength: 8)
            if let close { icon("Close", "xmark", close) }
        }
        .overlay {
            Text(showsPast ? "Past conversations" : "Ask AI")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 2 * FlowTheme.target + 8)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func icon(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: FlowTheme.target, height: FlowTheme.target).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    // MARK: Conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if turns.isEmpty, model.asking == nil { start }
                    ForEach(turns) { turn in AskTurnView(turn: turn, open: open).id(turn.id) }
                    if let asking = model.asking {
                        VStack(alignment: .leading, spacing: 12) {
                            QuestionBubble(text: asking)
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(model.request == nil ? "Looking through your records" : "Waiting for your yes").foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                if model.request == nil {
                                    Button { model.stop() } label: { Text("Stop").frame(minWidth: FlowTheme.target, minHeight: FlowTheme.target).contentShape(Rectangle()) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                        .id("asking")
                    }
                    if let problem = model.problem { Text(problem).font(.callout).foregroundStyle(FlowTheme.failure) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .onChange(of: turns.last?.id) { _, last in if let last { withAnimation { proxy.scrollTo(last, anchor: .top) } } }
            .onChange(of: model.asking) { _, asking in if asking != nil { withAnimation { proxy.scrollTo("asking", anchor: .bottom) } } }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Ask about your own records").font(.title3.weight(.semibold))
            Text(canAsk ? "Answers come only from what you recorded, with links to where it was said."
                 : "Without an AI key in Settings you get the matching passages, and nothing leaves this device.")
                .foregroundStyle(.secondary)
            Toggle("Also read dictations and notes", isOn: $model.readsAll)
                .frame(minHeight: FlowTheme.target)
                .disabled(model.asking != nil)
                .padding(.top, 8)
            Text(canAsk ? "Off, only meetings are read. On, passages that fit from dictations and notes also go to \(AskModel.service(config)), after your yes to each question."
                 : "Off, only meetings are searched. Nothing leaves this device either way.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if turns.isEmpty, model.asking == nil {
                WrapLayout {
                    ForEach(AskModel.ready, id: \.self) { question in
                        Button { ask(question) } label: { Text(question).frame(minHeight: FlowTheme.target - 14) }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 4) {
                TextField("Ask a question", text: $model.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .focused($typing)
                    .onSubmit { ask(model.draft) }
                    #if os(iOS)
                    .submitLabel(.send)
                    #endif
                    .padding(.vertical, 11)
                    .frame(minHeight: FlowTheme.target)
                Button { ask(model.draft) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).frame(width: FlowTheme.target, height: FlowTheme.target).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(model.asking != nil || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask")
            }
            .padding(.leading, 16)
            .padding(.trailing, 2)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 24))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func ask(_ question: String) {
        typing = false
        model.send(question, config: config)
    }

    // MARK: Past conversations

    private var past: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.conversations) { conversation in
                    HStack(spacing: 0) {
                        Button {
                            model.open(conversation)
                            showsPast = false
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(conversation.title).lineLimit(2).multilineTextAlignment(.leading)
                                Text(FlowWords.moment(conversation.date)).font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: FlowTheme.target, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.asking != nil)
                        icon("Delete \(conversation.title)", "trash") { deleting = conversation }.foregroundStyle(.secondary)
                    }
                    Divider()
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .overlay { if model.conversations.isEmpty { ContentUnavailableView("No conversations", systemImage: "clock.arrow.circlepath") } }
    }
}

private struct QuestionBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 18))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 40)
            .accessibilityLabel("You asked: \(text)")
    }
}

/// An answer as the service writes it: plain lines, and points that start with a dash.
struct AnswerLine: Equatable {
    var text: String
    var isPoint: Bool

    static func lines(of answer: String) -> [AnswerLine] {
        answer.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard let mark = ["- ", "• ", "* "].first(where: line.hasPrefix) else { return line.isEmpty ? nil : AnswerLine(text: line, isPoint: false) }
            return AnswerLine(text: line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces), isPoint: true)
        }
    }
}

private struct AnswerText: View {
    let lines: [AnswerLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines.indices, id: \.self) { index in
                if lines[index].isPoint {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(lines[index].text)
                    }
                    .padding(.leading, 4)
                } else {
                    Text(lines[index].text)
                }
            }
        }
        .textSelection(.enabled)
    }
}

/// A question, its answer and the records it came from.
private struct AskTurnView: View {
    let turn: AskTurn
    let open: (AskSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            QuestionBubble(text: turn.question)
            if !turn.answer.isEmpty { AnswerText(lines: AnswerLine.lines(of: turn.answer)) }
            if let words { Text(words).foregroundStyle(isProblem ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary)) }
            if !turn.sources.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(turn.outcome == .answered ? "From your records. Check the answer against them." : "Matching passages")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(turn.sources, id: \.place) { source in
                        Button { open(source) } label: { row(source) }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(_ source: AskSource) -> some View {
        HStack(spacing: 10) {
            Image(systemName: source.symbol).foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(source.title) · \(FlowWords.moment(source.date))").font(.subheadline.weight(.medium)).lineLimit(1)
                // A dictation has no title but its words.
                if source.kind != .dictation, turn.outcome != .answered {
                    Text(source.quote).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: FlowTheme.target)
        .contentShape(Rectangle())
    }

    private var isProblem: Bool { if case .notAsked = turn.outcome { true } else { false } }

    private var words: String? {
        switch turn.outcome {
        case .answered: nil
        case .matches: "Nothing was sent. These passages match."
        case .nothingFound: "Nothing in the records Ask AI reads says this. Try other words, or name a time such as last week."
        case .notAsked(let reason): reason
        case .removed: "A record this answer came from was deleted, so the answer is gone too."
        }
    }
}
