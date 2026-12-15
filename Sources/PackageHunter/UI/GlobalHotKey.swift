import Carbon
import Foundation

/// A global shortcut via Carbon `RegisterEventHotKey` — no
/// permission, no event tap, works from any app. The handler runs
/// on the main queue.
@MainActor
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let handler: () -> Void

    init?(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        self.handler = handler
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let box = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { box.handler() }
                return noErr
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &eventHandlerRef) as OSStatus
        guard status == noErr else { return nil }
        let hotKeyID = EventHotKeyID(signature: OSType(0x5048_4B31), id: 1) // "PHK1"
        guard RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr else { return nil }
    }

    deinit {
        // Instances live on the main actor (created in attach,
        // handlers hop to the main queue), so assume isolation here.
        MainActor.assumeIsolated {
            if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
            if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
        }
    }
}
