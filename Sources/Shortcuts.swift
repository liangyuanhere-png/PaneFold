import Carbon
import Foundation

enum ShortcutAction {
    case swapLeft, swapRight, swapUp, swapDown
    case grid, columns, rows, leftMain, rightMain, toggle
    case screenshot, ocr, note, toggleCards
}

@MainActor
final class ShortcutManager {
    private static let signature: OSType = 0x506E4664 // PnFd
    private static let swap = UInt32(controlKey | optionKey)
    private static let layout = swap | UInt32(cmdKey)
    private typealias Binding = (action: ShortcutAction, key: Int, modifiers: UInt32, label: String)
    private static let bindings: [Binding] = [
        (.swapLeft, kVK_LeftArrow, swap, "⌃⌥←"),
        (.swapRight, kVK_RightArrow, swap, "⌃⌥→"),
        (.swapUp, kVK_UpArrow, swap, "⌃⌥↑"),
        (.swapDown, kVK_DownArrow, swap, "⌃⌥↓"),
        (.grid, kVK_ANSI_1, layout, "⌃⌥⌘1"),
        (.columns, kVK_ANSI_2, layout, "⌃⌥⌘2"),
        (.rows, kVK_ANSI_3, layout, "⌃⌥⌘3"),
        (.leftMain, kVK_ANSI_4, layout, "⌃⌥⌘4"),
        (.rightMain, kVK_ANSI_5, layout, "⌃⌥⌘5"),
        (.toggle, kVK_ANSI_P, layout, "⌃⌥⌘P"),
        (.screenshot, kVK_ANSI_S, layout, "⌃⌥⌘S"),
        (.ocr, kVK_ANSI_O, layout, "⌃⌥⌘O"),
        (.note, kVK_ANSI_N, layout, "⌃⌥⌘N"),
        (.toggleCards, kVK_ANSI_H, layout, "⌃⌥⌘H")
    ]

    // Carbon keeps a raw context pointer. Give each registration its own lifetime
    // so an earlier callback can never dispatch through a replacement handler.
    @MainActor
    private final class Registration {
        var handler: ((ShortcutAction) -> Void)?
        var keys: [UInt32: (action: ShortcutAction, ref: EventHotKeyRef)] = [:]
        var listener: EventHandlerRef?

        func cancel() {
            handler = nil
            for key in keys.values { UnregisterEventHotKey(key.ref) }
            keys.removeAll()
            if let listener, RemoveEventHandler(listener) == noErr {
                self.listener = nil
                Unmanaged.passUnretained(self).release()
            }
        }
    }

    private var registration: Registration?

    func register(tiling: Bool, _ handler: @escaping (ShortcutAction) -> Void) -> [String] {
        unregister()
        let state = Registration()
        let context = Unmanaged.passRetained(state)
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(target, { _, event, data in
            let ignored = OSStatus(eventNotHandledErr)
            guard let event, let data, Thread.isMainThread else { return ignored }
            var id = EventHotKeyID()
            guard GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            ) == noErr else { return ignored }
            return MainActor.assumeIsolated {
                let state = Unmanaged<Registration>.fromOpaque(data).takeUnretainedValue()
                guard id.signature == ShortcutManager.signature,
                      let key = state.keys[id.id], let handler = state.handler else { return ignored }
                handler(key.action)
                return noErr
            }
        }, 1, &type, context.toOpaque(), &state.listener)
        guard status == noErr else {
            context.release()
            return Self.bindings.map(\.label)
        }

        state.handler = handler
        registration = state
        var failed: [String] = []
        for (index, binding) in Self.bindings.enumerated() {
            if !tiling {
                switch binding.action {
                case .screenshot, .ocr, .note, .toggleCards: break
                default: continue
                }
            }
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(
                UInt32(binding.key), binding.modifiers, id, target, UInt32(kEventHotKeyExclusive), &ref
            )
            if result == noErr, let ref {
                state.keys[id.id] = (binding.action, ref)
            } else {
                failed.append(binding.label)
            }
        }
        if state.keys.isEmpty { unregister() }
        return failed
    }

    func unregister() {
        registration?.cancel()
        registration = nil
    }

    deinit {
        guard let registration else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { registration.cancel() }
        } else {
            DispatchQueue.main.async { registration.cancel() }
        }
    }
}
