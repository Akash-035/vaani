import AppKit
import XCTest
@testable import GujType

final class HotkeyTests: XCTestCase {
    func testRepeatedSessionsAndDuplicateEvents() {
        var presses = 0, releases = 0
        let monitor = HotkeyMonitor(onPress: { presses += 1 }, onRelease: { releases += 1 })
        for _ in 0..<10 {
            monitor.press()
            monitor.press()
            monitor.release()
            monitor.release()
        }
        XCTAssertEqual(presses, 10)
        XCTAssertEqual(releases, 10)
    }

    func testPhysicalStateCheckRecoversMissingRelease() {
        var presses = 0, releases = 0
        let monitor = HotkeyMonitor(onPress: { presses += 1 }, onRelease: { releases += 1 })
        monitor.press()
        monitor.checkHeldState(true)
        XCTAssertEqual(releases, 0)
        monitor.checkHeldState(false)
        monitor.press()
        monitor.release()
        XCTAssertEqual(presses, 2)
        XCTAssertEqual(releases, 2)
    }

    func testLegacyShortcutMigratesAndCustomShortcutRoundTrips() throws {
        let legacyDefault = "29:\(NSEvent.ModifierFlags.control.rawValue)"
        XCTAssertEqual(Hotkey(identifier: legacyDefault), .defaultShortcut)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control, .shift],
            timestamp: 0, windowNumber: 0, context: nil,
            characters: "V", charactersIgnoringModifiers: "V", isARepeat: false, keyCode: 9
        ))
        let captured = try XCTUnwrap(Hotkey(event: event))
        XCTAssertEqual(captured.displayName, "⌃⇧ V")
        XCTAssertEqual(Hotkey(identifier: captured.identifier), captured)
    }
}
