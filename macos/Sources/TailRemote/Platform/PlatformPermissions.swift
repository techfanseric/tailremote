import AppKit
import ApplicationServices
import ScreenCaptureKit

enum PlatformPermissions {
    static func status() -> [String: Bool] {
        ["screen": CGPreflightScreenCaptureAccess(), "control": AXIsProcessTrusted()]
    }

    private static let screenPromptedKey = "TailRemote.screenPermissionPrompted"
    private static let controlPromptedKey = "TailRemote.controlPermissionPrompted"

    @MainActor static func request(_ name: String) -> Bool {
        switch name {
        case "screen":
            if CGPreflightScreenCaptureAccess() { return true }
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { _, _ in }
            if !UserDefaults.standard.bool(forKey: screenPromptedKey) {
                UserDefaults.standard.set(true, forKey: screenPromptedKey)
                return CGRequestScreenCaptureAccess()
            }
            openSettings(name)
            return false
        case "control":
            if AXIsProcessTrusted() { return true }
            if !UserDefaults.standard.bool(forKey: controlPromptedKey) {
                UserDefaults.standard.set(true, forKey: controlPromptedKey)
                return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            }
            openSettings(name)
            return false
        default:
            return false
        }
    }

    @MainActor static func openSettings(_ name: String) {
        let anchor: String
        switch name {
        case "screen": anchor = "Privacy_ScreenCapture"
        case "control": anchor = "Privacy_Accessibility"
        default: return
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}
