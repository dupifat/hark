import Carbon.HIToolbox
import CoreGraphics
import Foundation

public struct HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case modifierOnly
        case keyCombo
    }

    public let kind: Kind
    public let keyCode: UInt16
    /// Relevant CGEventFlags raw value for modifier mask matching.
    public let modifierFlagsRaw: UInt64
    public let displayName: String

    public init(kind: Kind, keyCode: UInt16, modifierFlagsRaw: UInt64, displayName: String) {
        self.kind = kind
        self.keyCode = keyCode
        self.modifierFlagsRaw = modifierFlagsRaw
        self.displayName = displayName
    }

    /// Default binding: Right Option (`⌥`).
    public static let defaultRightOption = HotkeyBinding(
        kind: .modifierOnly,
        keyCode: UInt16(kVK_RightOption),
        modifierFlagsRaw: CGEventFlags.maskAlternate.rawValue,
        displayName: "Right ⌥"
    )

    public var modifierFlags: CGEventFlags {
        CGEventFlags(rawValue: modifierFlagsRaw)
    }

    public static let relevantModifierMask: CGEventFlags = [
        .maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn
    ]

    public static func modifierFlag(forKeyCode keyCode: UInt16) -> CGEventFlags? {
        switch Int(keyCode) {
        case kVK_RightOption, kVK_Option:
            return .maskAlternate
        case kVK_RightCommand, kVK_Command:
            return .maskCommand
        case kVK_RightControl, kVK_Control:
            return .maskControl
        case kVK_RightShift, kVK_Shift:
            return .maskShift
        case kVK_Function:
            return .maskSecondaryFn
        default:
            return nil
        }
    }

    public static func modifierDisplayName(forKeyCode keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_RightOption: return "Right ⌥"
        case kVK_Option: return "Left ⌥"
        case kVK_RightCommand: return "Right ⌘"
        case kVK_Command: return "Left ⌘"
        case kVK_RightControl: return "Right ⌃"
        case kVK_Control: return "Left ⌃"
        case kVK_RightShift: return "Right ⇧"
        case kVK_Shift: return "Left ⇧"
        case kVK_Function: return "Fn / 🌐"
        default: return "Key \(keyCode)"
        }
    }

    public static func keyComboDisplayName(keyCode: UInt16, flags: CGEventFlags) -> String {
        var parts = ""
        if flags.contains(.maskControl) { parts += "⌃" }
        if flags.contains(.maskAlternate) { parts += "⌥" }
        if flags.contains(.maskShift) { parts += "⇧" }
        if flags.contains(.maskCommand) { parts += "⌘" }
        parts += keyLabel(for: keyCode)
        return parts
    }

    public static func keyLabel(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "Esc"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        default: return "Key(\(keyCode))"
        }
    }
}
