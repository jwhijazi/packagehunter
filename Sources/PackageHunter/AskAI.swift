import AppKit
import Foundation
import PackageHunterKit
import Security

/// Ask AI (S-066): the AI explains a package from facts the app
/// already has; the app decides. Nothing here executes, updates, or
/// removes anything except by routing a button press through the
/// existing `PackageAction` flows and their confirmation dialogs.
/// The provider plumbing lives in PackageHunterKit; this file owns
/// the grounded context, the read-only tool execution, the thread
/// store, and the answer cache.

// MARK: - API keys (Keychain, one per provider)

enum AIKeychain {
    private static let service = "com.jwhijazi.packagehunter.ai"

    static func key(for kind: AIProviderKind) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setKey(_ key: String, for kind: AIProviderKind) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.rawValue,
        ]
        if trimmed.isEmpty {
            SecItemDelete(query as CFDictionary)
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(trimmed.utf8)]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            for (key, value) in attributes { query[key] = value }
            SecItemAdd(query as CFDictionary, nil)
        }
    }
}

// MARK: - Conversation store (one thread per package, persisted)

@Observable
final class AskAIController {
    struct Entry: Identifiable, Codable, Equatable, Sendable {
        var id: UUID = UUID()
        var isUser: Bool
        var text: String
        var verdict: AIVerdict?
        /// Inline error text; Retry re-asks `retryQuestion`.
        var errorMessage: String?
        var retryQuestion: String?
        /// Question family ("safety"/"update"/…) for follow-up chips.
        var questionType: String = "general"
    }

    /// threadKey -> entries, oldest first.
    var threads: [String: [Entry]] = [:]
    var streamingText: String?
    var isStreaming = false

    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var userStopped = false
    @ObservationIgnored private var cache: [String: Entry] = [:]
    @ObservationIgnored private var releaseNotesCache: [String: String] = [:]
    @ObservationIgnored private var didLoad = false

    static func threadKey(for app: DiscoveredApp) -> String {
        "\(app.appKind.rawValue)|\(app.uuid.uuidString)"
    }

    func entries(for key: String) -> [Entry] {
        loadIfNeeded()
        return threads[key] ?? []
    }

    func append(_ entry: Entry, threadKey: String) {
        threads[threadKey, default: []].append(entry)
        save()
    }

    func cachedAnswer(key: String) -> Entry? {
        loadIfNeeded()
        return cache[key]
    }

    func storeInCache(_ entry: Entry, key: String) {
        cache[key] = entry
        save()
    }

    func cachedReleaseNotes(key: String) -> String? { releaseNotesCache[key] }
    func storeReleaseNotes(_ text: String, key: String) { releaseNotesCache[key] = text }

    func stop() {
        userStopped = true
        task?.cancel()
    }

    // MARK: Persistence (AskAI.json beside the store)

    private struct Persisted: Codable {
        var threads: [String: [Entry]]
        var cache: [String: Entry]
    }

    private var fileURL: URL {
        Store.url.deletingLastPathComponent().appending(path: "AskAI.json")
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Persisted.self, from: data) else { return }
        threads = decoded.threads
        cache = decoded.cache
    }

    func save() {
        loadIfNeeded()
        let persisted = Persisted(threads: threads, cache: cache)
        guard let data = try? JSONEncoder().encode(persisted) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - AppModel: context, tools, sending

extension AppModel {

    /// Present Ask AI for a package (toolbar, menu, context menu):
    /// selects it as context first, then opens the inspector (or
    /// the sheet when the window is too narrow for four columns).
    func presentAskAI(for app: DiscoveredApp? = nil) {
        if let app { selection = app.uuid }
        aiInspectorPresented = true
    }

    /// Toolbar sparkles / ⌥⌘I: toggle the pane, stopping any
    /// in-flight answer when it closes.
    func toggleAskAI() {
        if aiInspectorPresented {
            aiInspectorPresented = false
            askAI.stop()
        } else {
            presentAskAI()
        }
    }

    var aiIsConfigured: Bool {
        guard aiEnabled else { return false }
        let kind = aiProviderKind
        if kind == .apple { return true }
        if kind.requiresAPIKey, (AIKeychain.key(for: kind) ?? "").isEmpty { return false }
        if kind == .custom, aiCustomBaseURL.isEmpty { return false }
        if (kind == .custom || kind == .lmStudio), aiModel(for: kind).isEmpty { return false }
        return true
    }

    func aiModel(for kind: AIProviderKind) -> String {
        aiModels[kind.rawValue] ?? kind.defaultModel
    }

    func setAIModel(_ model: String, for kind: AIProviderKind) {
        if model.isEmpty || model == kind.defaultModel {
            aiModels.removeValue(forKey: kind.rawValue)
        } else {
            aiModels[kind.rawValue] = model
        }
    }

    func makeAIProvider() -> any AIProvider {
        let kind = aiProviderKind
        let key = AIKeychain.key(for: kind)
        switch kind {
        case .apple:
            return AppleFoundationProvider()
        case .anthropic:
            return AnthropicProvider(model: aiModel(for: kind), apiKey: key)
        case .gemini:
            return GeminiProvider(model: aiModel(for: kind), apiKey: key)
        default:
            return OpenAICompatibleProvider(
                kind: kind,
                baseURL: kind == .custom ? aiCustomBaseURL : nil,
                model: aiModel(for: kind),
                apiKey: kind.requiresAPIKey || kind == .custom ? key : nil)
        }
    }

    /// The grounded facts sent with every request: this package's
    /// identity, versions, size, license, runtime, the app's own
    /// dependents/dependencies, Core status, and its duplicates.
    /// Home paths are redacted; no file contents are read.
    func packageContext(for app: DiscoveredApp, among apps: [DiscoveredApp]) -> PackageContext {
        let dependents = usedBy(app, among: apps).map(\.name)
        let duplicates = apps
            .filter { $0.uuid != app.uuid && $0.name == app.name }
            .map { other -> AIDuplicateInfo in
                AIDuplicateInfo(
                    name: other.name,
                    source: other.appKind.label,
                    version: other.version,
                    nodeVersion: (other.appKind == .npm || other.appKind == .bun)
                        ? NodeRuntime.activeVersion(commandFolder: other.sourceFolder) : nil,
                    manager: other.sourceFolder)
            }
        let dependencies = Array(app.dependencyNames.sorted().prefix(80))
        let formatter = ISO8601DateFormatter()
        return PackageContext(
            name: app.name,
            source: app.appKind.label,
            version: app.version,
            latestVersion: app.latestVersion,
            updateType: PackageContext.updateType(installed: app.version, latest: app.latestVersion),
            updateAvailable: app.isOutdated,
            description: SummaryExtractor.plainText(app.summary),
            homepage: app.homepage,
            license: app.license,
            sizeBytes: app.sizeBytes,
            installDate: app.installedAt.map { formatter.string(from: $0) },
            installedOnRequest: (app.appKind == .brew && app.brewDepsFetched) ? app.installedOnRequest : nil,
            dependents: dependents,
            dependencies: dependencies,
            dependentsKnown: !(app.appKind == .brew && !app.brewDepsFetched),
            requiredRuntime: app.runtimeRequirement,
            installedRuntime: (app.appKind == .npm || app.appKind == .bun)
                ? NodeRuntime.activeVersion(commandFolder: app.sourceFolder) : nil,
            isCore: app.isCore,
            isPinned: app.isPinned,
            path: app.path,
            sourceFolder: app.sourceFolder,
            repositoryURL: app.repositoryURL,
            duplicates: duplicates).redacted()
    }

    /// The five read-only tools, answered from grounded data only.
    /// Runs off the entries above; `releaseNotes` is the fetched
    /// text for update questions (nil = none fetched).
    nonisolated static func executeAITool(_ call: AIToolCall, context: PackageContext,
                                          releaseNotes: String?) -> String {
        switch call.name {
        case "get_package_info":
            return context.jsonText
        case "get_dependents":
            return (try? JSONEncoder().encode(context.dependents)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        case "get_dependencies":
            return (try? JSONEncoder().encode(context.dependencies)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        case "get_release_notes":
            if let releaseNotes, !releaseNotes.isEmpty {
                return AIPromptBuilder.delimited("Fetched release notes (read-only tool result)", releaseNotes)
            }
            return "No release notes were fetched for this package."
        case "list_duplicates":
            return (try? JSONEncoder().encode(context.duplicates)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        default:
            return "Unknown tool."
        }
    }

    /// Recent GitHub release notes for update questions, fetched by
    /// the app (never the model's memory). Best-effort: nil when the
    /// package has no GitHub repository or the fetch fails.
    func fetchReleaseNotes(for app: DiscoveredApp) async -> String? {
        let cacheKey = "\(app.uuid)|\(app.version)|\(app.latestVersion)"
        if let cached = askAI.cachedReleaseNotes(key: cacheKey) { return cached }
        let source = app.repositoryURL.isEmpty ? app.homepage : app.repositoryURL
        guard let repo = Self.githubRepo(from: source),
             let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=3") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("PackageHunter", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let releases = try? JSONDecoder().decode([GitHubRelease].self, from: data),
              !releases.isEmpty else { return nil }
        let text = releases.map { release in
            "## \(release.tagName) \(release.name ?? "")\n\(release.body ?? "")"
        }.joined(separator: "\n\n")
        let trimmed = String(text.prefix(3000))
        askAI.storeReleaseNotes(trimmed, key: cacheKey)
        return trimmed
    }

    private static func githubRepo(from urlString: String) -> String? {
        guard let url = URL(string: urlString),
              url.host?.lowercased().hasSuffix("github.com") == true else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        return "\(parts[0])/\(parts[1])"
    }

    /// Cache key for a typed answer: package, its version, its
    /// dependents fingerprint, and the question family. Changing
    /// the version or the dependents misses the cache naturally.
    private func aiCacheKey(for app: DiscoveredApp, context: PackageContext, questionType: String) -> String {
        "\(AskAIController.threadKey(for: app))|\(app.version)|\(app.latestVersion)"
            + "|\(context.dependents.joined(separator: ","))|\(questionType)"
    }

    /// Ask one question about one package. Appends the user entry,
    /// streams into `askAI.streamingText`, then appends the answer
    /// (verdict card clamped by app data, or plain text, or an
    /// inline error with Retry). Suggested actions never run here:
    /// the card's buttons call the existing PackageAction flows.
    func aiAsk(_ question: String, for app: DiscoveredApp, among apps: [DiscoveredApp]) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !askAI.isStreaming else { return }
        let threadKey = AskAIController.threadKey(for: app)
        askAI.append(AskAIController.Entry(isUser: true, text: trimmed), threadKey: threadKey)

        let context = packageContext(for: app, among: apps)
        let questionType = AIPromptBuilder.questionType(trimmed)
        let structured = AIPromptBuilder.wantsVerdict(trimmed)

        // Typed answers are cached per version + dependents.
        if questionType != "general" {
            let key = aiCacheKey(for: app, context: context, questionType: questionType)
            if let cached = askAI.cachedAnswer(key: key) {
                askAI.append(cached, threadKey: threadKey)
                return
            }
        }

        let history = askAI.entries(for: threadKey).map { entry -> AIMessage in
            AIMessage(role: entry.isUser ? .user : .assistant,
                      content: entry.verdict?.whatItDoes ?? entry.text)
        }
        let provider = makeAIProvider()
        askAI.isStreaming = true
        askAI.streamingText = ""
        askAI.userStopped = false

        askAI.task = Task { @MainActor in
            defer {
                askAI.isStreaming = false
                askAI.streamingText = nil
                askAI.task = nil
            }
            let releaseNotes = questionType == "update" ? await fetchReleaseNotes(for: app) : nil
            let messages = AIPromptBuilder.messages(context: context, history: Array(history.dropLast()),
                                                    question: trimmed, releaseNotes: releaseNotes,
                                                    structured: structured)
            let handlerContext = context
            let handlerNotes = releaseNotes
            let toolHandler: AIToolHandler = { call in
                Self.executeAITool(call, context: handlerContext, releaseNotes: handlerNotes)
            }
            var fullText = ""
            var structuredRaw: String?
            do {
                for try await event in provider.stream(messages: messages, tools: AIToolDefinition.readOnlyTools,
                                                       structured: structured, toolHandler: toolHandler) {
                    switch event {
                    case .textDelta(let delta):
                        fullText += delta
                        askAI.streamingText = fullText
                    case .toolCall:
                        break
                    case .structuredResult(let raw):
                        structuredRaw = raw
                    case .finished(let text):
                        if text.isEmpty { fullText = text } else if fullText.isEmpty { fullText = text }
                    }
                }
            } catch let error as AIProviderError {
                if error == .cancelled || askAI.userStopped {
                    if !fullText.isEmpty {
                        askAI.append(AskAIController.Entry(isUser: false, text: fullText,
                                                           questionType: questionType), threadKey: threadKey)
                    }
                    return
                }
                askAI.append(AskAIController.Entry(isUser: false, text: "",
                                                   errorMessage: error.userMessage,
                                                   retryQuestion: trimmed,
                                                   questionType: questionType), threadKey: threadKey)
                return
            } catch {
                let mapped = AIProviderError.unavailable(error.localizedDescription)
                askAI.append(AskAIController.Entry(isUser: false, text: "",
                                                   errorMessage: mapped.userMessage,
                                                   retryQuestion: trimmed,
                                                   questionType: questionType), threadKey: threadKey)
                return
            }

            // Structured answers: a parseable verdict becomes the
            // card (clamped by app data); anything else falls back
            // to the plain text. An empty structured reply is a
            // malformed-output error with Retry.
            if structured {
                if let parsed = AIVerdict.parse(from: structuredRaw ?? fullText) {
                    let clamped = AIVerdictClamp.apply(parsed, context: context)
                    let entry = AskAIController.Entry(
                        isUser: false,
                        text: clamped.whatItDoes.isEmpty ? "Here's what I found." : clamped.whatItDoes,
                        verdict: clamped, questionType: questionType)
                    askAI.append(entry, threadKey: threadKey)
                    askAI.storeInCache(entry, key: aiCacheKey(for: app, context: context, questionType: questionType))
                    return
                }
                if fullText.isEmpty {
                    askAI.append(AskAIController.Entry(isUser: false, text: "",
                                                       errorMessage: AIProviderError.malformedOutput.userMessage,
                                                       retryQuestion: trimmed,
                                                       questionType: questionType), threadKey: threadKey)
                    return
                }
            }
            let entry = AskAIController.Entry(isUser: false,
                                              text: fullText.isEmpty ? "The model didn't return an answer." : fullText,
                                              questionType: questionType)
            askAI.append(entry, threadKey: threadKey)
            if questionType != "general" {
                askAI.storeInCache(entry, key: aiCacheKey(for: app, context: context, questionType: questionType))
            }
        }
    }

    /// Settings › AI "Test connection": one tiny streamed reply.
    func aiTestConnection() async -> String {
        let provider = makeAIProvider()
        let messages = [AIMessage(role: .user, content: "Reply with the single word: ready")]
        do {
            var reply = ""
            for try await event in provider.stream(messages: messages, tools: [], structured: false,
                                                   toolHandler: { _ in "" }) {
                if case .textDelta(let delta) = event {
                    reply += delta
                    if !reply.isEmpty { break }
                }
                if case .finished = event { break }
            }
            return reply.isEmpty ? "Connected — the provider answered with no text."
                                 : "Connected — the provider answered."
        } catch let error as AIProviderError {
            return error.userMessage
        } catch {
            return AIProviderError.unavailable(error.localizedDescription).userMessage
        }
    }
}

private struct GitHubRelease: Decodable {
    var tagName: String
    var name: String?
    var body: String?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body
    }
}
