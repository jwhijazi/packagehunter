import AppKit
import PackageHunterKit
import SwiftData
import SwiftUI

/// The trailing-inspector pane (S-066). One thread per package,
/// opened from the toolbar sparkles, the overflow menu, a row's
/// context menu, or ⌥⌘I. The detail view presents this same view
/// in a sheet when the window is too narrow for four columns.
struct AskAIPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    /// Width captured when a resize drag begins (S-067).
    @State private var resizeStartWidth: Double?

    var body: some View {
        Group {
        if let app = apps.first(where: { $0.uuid == model.selection }) {
            if !model.aiEnabled {
                AskAIEmptyState(
                    title: "Ask AI is off",
                    systemImage: "sparkles",
                    message: "Ask AI explains packages using facts PackageHunter already has. It's off until you pick a provider in Settings.",
                    buttonTitle: "Open Settings") {
                        model.settingsTab = .ai
                        openSettings()
                    }
            } else if !model.aiIsConfigured {
                AskAIEmptyState(
                    title: "No provider configured",
                    systemImage: "sparkles",
                    message: "Pick a provider and, for cloud providers, save an API key in Settings › AI. Keys stay in your Keychain.",
                    buttonTitle: "Open Settings") {
                        model.settingsTab = .ai
                        openSettings()
                    }
            } else {
                let context = model.packageContext(for: app, among: apps)
                AskAIConversationView(
                    packageName: app.name,
                    kindLabel: app.appKind.label,
                    contextJSON: context.jsonText,
                    hasDuplicates: !context.duplicates.isEmpty,
                    entries: model.askAI.entries(for: AskAIController.threadKey(for: app)),
                    isStreaming: model.askAI.isStreaming,
                    streamingText: model.askAI.streamingText ?? "",
                    canUpdate: PackageAction.update.isAvailable(for: app, model: model),
                    canRemove: PackageAction.remove.isAvailable(for: app, model: model),
                    onSend: { question in model.aiAsk(question, for: app, among: apps) },
                    onStop: { model.askAI.stop() },
                    onUpdateAction: { PackageAction.update.perform(for: app, model: model) },
                    onRemoveAction: { PackageAction.remove.perform(for: app, model: model) })
                    .id(app.uuid)
            }
        } else {
            ContentUnavailableView("No Package Selected", systemImage: "sparkles",
                                   description: Text("Select a package to ask about it."))
        }
        }
        // Explicit drag handle on the leading edge (S-067):
        // SwiftUI's own inspector divider takes no accessibility
        // actions and its drag is inconsistent, so the pane
        // carries its own resize affordance. It writes the same
        // stored width the geometry sync below maintains.
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: 12)
                .contentShape(Rectangle())
                .gesture(resizeGesture)
                .onHover { hovering in
                    if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
                .help("Drag to resize the Ask AI panel")
                .accessibilityHidden(true)
        }
        // No geometry sync (S-067): the inspector animates
        // through transient widths on open, which would fight
        // the stored width. The drag handle above is the one
        // writer; the stored width is the column's ideal.
    }
}

extension AskAIPane {
    /// Dragging the leading edge left widens the pane; the
    /// stored width is clamped to the column's 300...720 range
    /// and remembered across launches.
    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if resizeStartWidth == nil { resizeStartWidth = model.aiPanelWidth }
                let width = (resizeStartWidth ?? 340) - Double(value.translation.width)
                model.aiPanelWidth = AppModel.clampedAIPanelWidth(width)
            }
            .onEnded { _ in resizeStartWidth = nil }
    }
}

/// The conversation itself. Pure value inputs + closures so every
/// state (empty, streaming, verdict, errors, narrow sheet) has a
/// #Preview without a running model.
struct AskAIConversationView: View {
    let packageName: String
    let kindLabel: String
    let contextJSON: String
    let hasDuplicates: Bool
    let entries: [AskAIController.Entry]
    let isStreaming: Bool
    let streamingText: String
    let canUpdate: Bool
    let canRemove: Bool
    var onSend: (String) -> Void = { _ in }
    var onStop: () -> Void = {}
    var onUpdateAction: () -> Void = {}
    var onRemoveAction: () -> Void = {}

    @State private var draft = ""
    @State private var showShared = false

    /// Context-aware quick questions shown on an empty thread.
    var quickQuestions: [String] {
        var questions = ["What is this?", "Is it safe to remove?", "Should I update?"]
        if hasDuplicates { questions.append("Why do I have two of these?") }
        return questions
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            inputRow
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(packageName)
                    .font(.headline)
                    .lineLimit(1)
                Text(kindLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
            Spacer(minLength: Space.sm)
            Button { showShared = true } label: {
                Label("What's shared", systemImage: "lock.shield")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("See exactly what is sent to the provider")
            .accessibilityLabel("What's shared with the provider")
            .popover(isPresented: $showShared) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("What's shared").font(.headline)
                    Text("This exact JSON, plus your question, is sent to the provider you picked in Settings › AI. Your home folder appears as ~ and no file contents are sent.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(contextJSON)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(Space.lg)
                .frame(width: 360, height: 320)
            }
        }
        .padding(Space.lg)
    }

    @ViewBuilder
    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    if entries.isEmpty && !isStreaming {
                        Text("Ask about \(packageName). Answers use what PackageHunter knows about it — and say so when they don't.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        chipWrap(quickQuestions) { question in onSend(question) }
                    }
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        entryView(entry, isLast: index == entries.count - 1)
                            .id(entry.id)
                    }
                    if isStreaming {
                        AskAIStreamingView(text: streamingText, onStop: onStop)
                    }
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: entries.count) { _, _ in
                if let last = entries.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onChange(of: streamingText) { _, _ in
                withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func entryView(_ entry: AskAIController.Entry, isLast: Bool) -> some View {
        if entry.isUser {
            HStack {
                Spacer(minLength: Space.xxl)
                Text(entry.text)
                    .font(.callout)
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("You asked: \(entry.text)")
            }
        } else if let message = entry.errorMessage {
            AskAIErrorView(message: message) {
                if let retry = entry.retryQuestion { onSend(retry) }
            }
        } else {
            VStack(alignment: .leading, spacing: Space.sm) {
                if let verdict = entry.verdict {
                    AskAIVerdictCardView(verdict: verdict, canUpdate: canUpdate, canRemove: canRemove,
                                         onUpdate: onUpdateAction, onRemove: onRemoveAction)
                }
                if !entry.text.isEmpty {
                    MarkdownMessageView(text: entry.text)
                }
                if isLast && !isStreaming {
                    followUps(for: entry)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 2–3 follow-up chips after the latest answer.
    @ViewBuilder
    private func followUps(for entry: AskAIController.Entry) -> some View {
        let suggestions = entry.verdict?.followUps.isEmpty == false
            ? Array(entry.verdict!.followUps.prefix(3))
            : defaultFollowUps(for: entry.questionType)
        if !suggestions.isEmpty {
            chipWrap(suggestions) { question in onSend(question) }
        }
    }

    private func defaultFollowUps(for questionType: String) -> [String] {
        switch questionType {
        case "safety": ["What will break if I remove it?", "How do I reinstall it later?"]
        case "update": ["What changed in the latest version?"]
        case "duplicates": ["Which one should I keep?"]
        default: ["Is it safe to remove?", "Should I update?"]
        }
    }

    private func chipWrap(_ questions: [String], action: @escaping (String) -> Void) -> some View {
        ChipFlowLayout(spacing: Space.xs, lineSpacing: Space.xs) {
            ForEach(questions, id: \.self) { question in
                Button(question) { action(question) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Ask: \(question)")
                    .accessibilityLabel("Ask: \(question)")
            }
        }
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: Space.sm) {
            TextField("Ask about \(packageName)…", text: $draft, axis: .vertical)
                .lineLimit(1...3)
                .onKeyPress(keys: [.return]) { press in
                    if press.modifiers.contains(.shift) { return .ignored }
                    sendDraft()
                    return .handled
                }
                .help("Return sends, Shift-Return for a new line")
                .accessibilityLabel("Ask about \(packageName)")
            if isStreaming {
                Button("Stop") { onStop() }
                    .buttonStyle(.bordered)
                    .help("Stop the current answer")
                    .accessibilityLabel("Stop generating")
            } else {
                Button { sendDraft() } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Send question")
                .accessibilityLabel("Send question")
            }
        }
        .padding(Space.lg)
    }

    private func sendDraft() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isStreaming else { return }
        draft = ""
        onSend(question)
    }
}

// MARK: - Verdict card

struct AskAIVerdictCardView: View {
    let verdict: AIVerdict
    var canUpdate = false
    var canRemove = false
    var onUpdate: () -> Void = {}
    var onRemove: () -> Void = {}

    private var iconAndColor: (String, Color) {
        switch verdict.verdict {
        case .keep: ("shield.fill", .secondary)
        case .safeToRemove: ("checkmark.shield.fill", .green)
        case .updateRecommended: ("arrow.down.circle.fill", .green)
        case .updateWithCaution: ("exclamationmark.triangle.fill", .orange)
        case .skipUpdate: ("pause.circle.fill", .secondary)
        case .unsure: ("questionmark.circle.fill", .secondary)
        }
    }

    private var title: String {
        switch verdict.verdict {
        case .keep: "Keep this"
        case .safeToRemove: "Safe to remove"
        case .updateRecommended: "Update recommended"
        case .updateWithCaution: "Update with caution"
        case .skipUpdate: "Skip the update"
        case .unsure: "Not sure"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Image(systemName: iconAndColor.0)
                        .foregroundStyle(iconAndColor.1)
                        .accessibilityHidden(true)
                    Text(title).font(.headline)
                }
                if !verdict.whatItDoes.isEmpty {
                    Text(verdict.whatItDoes).font(.callout)
                }
                if !verdict.usedBy.isEmpty {
                    Label("Used by: \(verdict.usedBy.joined(separator: ", "))",
                          systemImage: "link")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !verdict.ifRemoved.isEmpty {
                    Text("If removed: \(verdict.ifRemoved)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if verdict.confidence > 0 {
                    Text("Confidence: \(Int((verdict.confidence * 100).rounded()))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !verdict.sources.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(verdict.sources, id: \.self) { source in
                            if let url = URL(string: source) {
                                Link(source, destination: url)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                Text("Based on what PackageHunter knows; the app's data decides.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            // VoiceOver reads the verdict as one phrase.
            .accessibilityElement(children: .combine)
            .accessibilityLabel(verdict.accessibilityPhrase)

            if verdict.suggestedAction == .update, canUpdate {
                Button("Update…", action: onUpdate)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Update through PackageHunter (asks to confirm first)")
                    .accessibilityLabel("Update this package")
            }
            if verdict.suggestedAction == .remove, canRemove {
                Button(role: .destructive) { onRemove() } label: { Text("Remove…") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Remove through PackageHunter (asks to confirm first)")
                    .accessibilityLabel("Remove this package")
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Streaming, errors, empty states

struct AskAIStreamingView: View {
    let text: String
    var onStop: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if text.isEmpty {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Thinking…").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Thinking")
            } else {
                MarkdownMessageView(text: text)
            }
            HStack(spacing: Space.sm) {
                Spacer(minLength: Space.sm)
                Button("Stop", action: onStop)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Stop the current answer")
                    .accessibilityLabel("Stop generating")
            }
        }
        .id("streaming")
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AskAIErrorView: View {
    let message: String
    var onRetry: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            Button("Retry", action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Try that question again")
                .accessibilityLabel("Retry")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }
}

struct AskAIEmptyState: View {
    let title: String
    let systemImage: String
    let message: String
    let buttonTitle: String
    var action: () -> Void = {}

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .help(buttonTitle)
                .accessibilityLabel(buttonTitle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Markdown with copyable code blocks

struct MarkdownMessageView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                segmentView(segment)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private enum Segment { case markdown(String), code(String) }

    private var segments: [Segment] {
        let parts = text.components(separatedBy: "```")
        return parts.enumerated().map { index, part in
            if index % 2 == 1 {
                var code = part
                if let firstNewline = code.firstIndex(of: "\n") {
                    let firstLine = code[..<firstNewline]
                    if !firstLine.contains(" ") && !firstLine.isEmpty {
                        code = String(code[code.index(after: firstNewline)...])
                    }
                }
                return .code(code.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if part.isEmpty { return .markdown("") }
            return .markdown(part)
        }.filter { segment in
            switch segment {
            case .markdown(let text): return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .code(let text): return !text.isEmpty
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: Segment) -> some View {
        switch segment {
        case .markdown(let chunk):
            if let attributed = try? AttributedString(markdown: chunk) {
                Text(attributed).font(.callout)
            } else {
                Text(chunk).font(.callout)
            }
        case .code(let code):
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Spacer(minLength: Space.sm)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy code")
                    .accessibilityLabel("Copy code block")
                }
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Space.sm)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: - Chip wrap layout

private struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 0
        var totalHeight: CGFloat = 0
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0 && rowWidth + spacing + size.width > width {
                totalHeight += rowHeight + lineSpacing
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += (rowWidth > 0 ? spacing : 0) + size.width
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: totalHeight + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + spacing + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Previews

private let previewContextJSON = """
{
  "name" : "uuid",
  "source" : "npm",
  "version" : "8.3.2",
  "latestVersion" : "14.0.3",
  "isCore" : false,
  "path" : "~/.npm-global/lib/node_modules/uuid"
}
"""

private let previewVerdict = AIVerdict(
    verdict: .safeToRemove, whatItDoes: "Generates RFC4122 UUIDs.",
    usedBy: [], ifRemoved: "Nothing on this Mac depends on it.",
    suggestedAction: .remove, confidence: 0.9,
    sources: ["https://github.com/uuidjs/uuid"],
    followUps: ["What will break if I remove it?", "How do I reinstall it later?"])

#Preview("Empty thread") {
    AskAIConversationView(packageName: "uuid", kindLabel: "npm", contextJSON: previewContextJSON,
                          hasDuplicates: true, entries: [], isStreaming: false, streamingText: "",
                          canUpdate: true, canRemove: true)
        .frame(width: 340, height: 560)
}

#Preview("Streaming") {
    AskAIStreamingView(text: "I'd **keep** it:\n\n```\nnpm ls -g uuid\n```")
        .padding()
        .frame(width: 340)
}

#Preview("Verdict card") {
    AskAIVerdictCardView(verdict: previewVerdict, canUpdate: true, canRemove: true)
        .padding()
        .frame(width: 340)
}

#Preview("Error states") {
    VStack(alignment: .leading, spacing: Space.md) {
        AskAIErrorView(message: AIProviderError.offline.userMessage)
        AskAIErrorView(message: AIProviderError.missingAPIKey.userMessage)
        AskAIErrorView(message: AIProviderError.rateLimited.userMessage)
        AskAIErrorView(message: AIProviderError.unavailable("The on-device model isn't available.").userMessage)
        AskAIErrorView(message: AIProviderError.refused.userMessage)
        AskAIErrorView(message: AIProviderError.malformedOutput.userMessage)
        AskAIErrorView(message: AIProviderError.cancelled.userMessage)
    }
    .padding()
    .frame(width: 340)
}

#Preview("Not configured") {
    AskAIEmptyState(title: "Ask AI is off", systemImage: "sparkles",
                    message: "Ask AI explains packages using facts PackageHunter already has.",
                    buttonTitle: "Open Settings")
        .frame(width: 340, height: 420)
}

#Preview("Narrow sheet fallback") {
    AskAIConversationView(
        packageName: "openssl@4", kindLabel: "Homebrew", contextJSON: previewContextJSON,
        hasDuplicates: false,
        entries: [
            AskAIController.Entry(isUser: true, text: "Is it safe to remove?"),
            AskAIController.Entry(isUser: false, text: "It's a Core package.",
                                  verdict: AIVerdict(verdict: .keep,
                                                     whatItDoes: "Homebrew's TLS library; other tools link against it.",
                                                     usedBy: ["git", "curl"],
                                                     suggestedAction: .none, confidence: 0.95)),
        ],
        isStreaming: false, streamingText: "", canUpdate: true, canRemove: false)
        .frame(width: 320, height: 600)
}
