import Foundation
import FoundationModels
import PackageHunterKit

/// Apple Foundation Models (on-device, macOS 26+). The grounded
/// context — including everything the read-only tools would
/// return — rides in the session instructions, because the
/// on-device session's tool surface is code-generated types; the
/// tool definitions are the same five read-only names, and their
/// results are already in the context. Nothing leaves the Mac.
struct AppleFoundationProvider: AIProvider {
    var kind: AIProviderKind { .apple }

    func stream(messages: [AIMessage], tools: [AIToolDefinition], structured: Bool,
                toolHandler: @escaping AIToolHandler) -> AsyncThrowingStream<AIStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    guard #available(macOS 26.0, *) else {
                        throw AIProviderError.unavailable("Ask AI needs macOS 26 or later for Apple Intelligence.")
                    }
                    switch SystemLanguageModel.default.availability {
                    case .available:
                        break
                    case .unavailable(let reason):
                        throw AIProviderError.unavailable(Self.message(for: reason))
                    }
                    let instructions = messages.filter { $0.role == .system }.map(\.content)
                        .joined(separator: "\n\n")
                    let transcript = messages.filter { $0.role == .user || $0.role == .assistant }
                        .map { "\($0.role == .user ? "User" : "Assistant"): \($0.content)" }
                        .joined(separator: "\n\n")
                    let session = LanguageModelSession(instructions: instructions)
                    var previous = ""
                    var full = ""
                    for try await partial in session.streamResponse(to: transcript) {
                        if Task.isCancelled { throw CancellationError() }
                        let snapshot = partial.content
                        let delta = snapshot.hasPrefix(previous)
                            ? String(snapshot.dropFirst(previous.count)) : snapshot
                        previous = snapshot
                        full = snapshot
                        if !delta.isEmpty { continuation.yield(.textDelta(delta)) }
                    }
                    if structured, !full.isEmpty, AIVerdict.parse(from: full) != nil {
                        continuation.yield(.structuredResult(full))
                    }
                    continuation.yield(.finished(fullText: full))
                    continuation.finish()
                } catch let error as AIProviderError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish(throwing: AIProviderError.cancelled)
                } catch {
                    continuation.finish(throwing: Self.map(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @available(macOS 26.0, *)
    private static func message(for reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            "Apple Intelligence isn't available on this Mac."
        case .appleIntelligenceNotEnabled:
            "Apple Intelligence is turned off. Enable it in System Settings › Apple Intelligence & Siri."
        case .modelNotReady:
            "The on-device model is still downloading. Try again in a little while."
        @unknown default:
            "The on-device model isn't available right now."
        }
    }

    private static func map(_ error: Error) -> AIProviderError {
        let text = error.localizedDescription.lowercased()
        if text.contains("refus") || text.contains("guardrail") || text.contains("policy") {
            return .refused
        }
        return .unavailable(error.localizedDescription)
    }
}
