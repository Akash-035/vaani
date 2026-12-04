import AppKit
import Carbon

struct Hotkey: Equatable {
    static let defaultShortcut = Hotkey(keyCode: 29, modifiers: [.control], keyName: "0")
    static let supportedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    static let requiredModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags
    let keyName: String

    var identifier: String { "\(keyCode):\(modifiers.rawValue):\(keyName)" }

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    init?(identifier: String) {
        let fields = identifier.split(separator: ":", maxSplits: 2)
        guard fields.count >= 2, let keyCode = UInt16(fields[0]), let flags = UInt(fields[1]) else { return nil }
        let modifiers = NSEvent.ModifierFlags(rawValue: flags)
        guard modifiers.subtracting(Self.supportedModifiers).isEmpty,
              !modifiers.intersection(Self.requiredModifiers).isEmpty else { return nil }
        let keyName = fields.count == 3 ? String(fields[2]) : Self.specialKeyName(keyCode)
        guard let keyName, !keyName.isEmpty else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers, keyName: keyName)
    }

    init?(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(Self.supportedModifiers)
        guard !modifiers.intersection(Self.requiredModifiers).isEmpty else { return nil }
        let characters = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let keyName = Self.specialKeyName(event.keyCode) ?? characters.uppercased()
        guard !keyName.isEmpty,
              !keyName.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        self.init(keyCode: event.keyCode, modifiers: modifiers, keyName: keyName)
    }

    private static func specialKeyName(_ keyCode: UInt16) -> String? {
        switch keyCode {
        case 29: "0"
        case 36: "Return"
        case 48: "Tab"
        case 49: "Space"
        case 51: "Delete"
        case 53: "Escape"
        case 123: "←"
        case 124: "→"
        case 125: "↓"
        case 126: "↑"
        default: nil
        }
    }

    var displayName: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")
        ]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + " " + keyName
    }

    var carbonModifiers: UInt32 {
        let flags: [(NSEvent.ModifierFlags, Int)] = [
            (.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)
        ]
        return flags.reduce(0) { result, flag in
            modifiers.contains(flag.0) ? result | UInt32(flag.1) : result
        }
    }
}

/// Register only the chosen combination so the focused app never receives its keypress.
final class HotkeyMonitor {
    private static let signature: OSType = 0x5661616E // Vaan
    private let onPress: () -> Void
    private let onRelease: () -> Void
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var isHeld = false
    private var shortcut: Hotkey?
    private var releaseTimer: Timer?

    init(onPress: @escaping () -> Void, onRelease: @escaping () -> Void) {
        self.onPress = onPress
        self.onRelease = onRelease
    }

    func start(_ shortcut: Hotkey) -> OSStatus {
        stop()
        let target = GetApplicationEventTarget()
        let eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let handlerStatus = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<HotkeyMonitor>.fromOpaque(context).takeUnretainedValue().handle(event)
        }, eventTypes.count, eventTypes, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard handlerStatus == noErr else { return handlerStatus }

        let identifier = EventHotKeyID(signature: Self.signature, id: 1)
        let result = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers, identifier,
                                        target, UInt32(kEventHotKeyExclusive), &registration)
        if result == noErr {
            self.shortcut = shortcut
        } else {
            stop()
        }
        return result
    }

    func stop() {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
        shortcut = nil
        release()
    }

    deinit { stop() }

    private func handle(_ event: EventRef) -> OSStatus {
        var identifier = EventHotKeyID()
        let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
        guard result == noErr, identifier.signature == Self.signature, identifier.id == 1 else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyPressed) {
            press()
        } else {
            release()
        }
        return noErr
    }

    func press() {
        guard !isHeld else { return }
        isHeld = true
        onPress()
        guard let shortcut else { return }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            let keyIsDown = CGEventSource.keyState(.combinedSessionState, key: shortcut.keyCode)
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let modifiersAreDown = NSEvent.ModifierFlags(rawValue: UInt(flags.rawValue)).contains(shortcut.modifiers)
            self?.checkHeldState(keyIsDown && modifiersAreDown)
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseTimer = timer
    }

    func checkHeldState(_ stillHeld: Bool) {
        if !stillHeld { release() }
    }

    func release() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        guard isHeld else { return }
        isHeld = false
        onRelease()
    }
}
