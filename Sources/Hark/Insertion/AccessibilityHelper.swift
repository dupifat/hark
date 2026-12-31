import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

public struct FocusedElementContext: Equatable, Sendable {
    public let isAccessibilityTrusted: Bool
    public let isSecureInput: Bool
    public let isLikelyEditable: Bool

    public init(isAccessibilityTrusted: Bool, isSecureInput: Bool, isLikelyEditable: Bool) {
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.isSecureInput = isSecureInput
        self.isLikelyEditable = isLikelyEditable
    }
}

public enum AccessibilityHelper {
    private static let editableOrWebRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField",
        "AXWebArea",
        "AXGroup",
        "AXScrollArea",
        "AXDocument",
        "AXLayoutArea",
        "AXUnknown"
    ]

    public static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func focusedElementContext() -> FocusedElementContext {
        let trusted = AXIsProcessTrusted()
        let secureGlobal = IsSecureEventInputEnabled()
        guard trusted else {
            return FocusedElementContext(
                isAccessibilityTrusted: false,
                isSecureInput: secureGlobal,
                isLikelyEditable: false
            )
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj)
        guard err == .success, let focused = focusedObj,
              CFGetTypeID(focused) == AXUIElementGetTypeID()
        else {
            return FocusedElementContext(
                isAccessibilityTrusted: true,
                isSecureInput: secureGlobal,
                isLikelyEditable: false
            )
        }

        let element = focused as! AXUIElement
        let role = stringAttribute(element, attribute: kAXRoleAttribute as CFString) ?? ""
        let subrole = stringAttribute(element, attribute: kAXSubroleAttribute as CFString) ?? ""
        let isSecureElement = (role == "AXSecureTextField" || subrole == "AXSecureTextField")

        var valueSettable = DarwinBoolean(false)
        let settableErr = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueSettable)
        let isEditable = (settableErr == .success && valueSettable.boolValue)
            || editableOrWebRoles.contains(role)

        return FocusedElementContext(
            isAccessibilityTrusted: true,
            isSecureInput: secureGlobal || isSecureElement,
            isLikelyEditable: isEditable
        )
    }

    /// Returns the focused text caret rect in Quartz top-left screen coordinates, if supported by the focused app.
    public static func focusedCaretRectQuartz() -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj) == .success,
              let focused = focusedObj
        else { return nil }

        let element = focused as! AXUIElement
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeVal = rangeRef
        else { return nil }

        var boundsRef: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeVal,
            &boundsRef
        )
        guard status == .success, let boundsVal = boundsRef,
              CFGetTypeID(boundsVal) == AXValueGetTypeID()
        else { return nil }

        var rect = CGRect.zero
        guard AXValueGetValue(boundsVal as! AXValue, .cgRect, &rect),
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              (rect.width > 0 || rect.height > 0)
        else { return nil }

        return rect
    }

    /// Returns the currently focused window frame in Quartz top-left screen coordinates.
    public static func focusedWindowRectQuartz() -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var appObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &appObj) == .success,
              let appRef = appObj
        else { return nil }

        let appElement = appRef as! AXUIElement
        var windowObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowObj) == .success,
              let windowRef = windowObj
        else { return nil }

        let windowElement = windowRef as! AXUIElement
        guard let pos = pointAttribute(windowElement, attribute: kAXPositionAttribute as CFString),
              let size = sizeAttribute(windowElement, attribute: kAXSizeAttribute as CFString),
              size.width > 0, size.height > 0
        else { return nil }

        return CGRect(origin: pos, size: size)
    }

    private static func stringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    private static func pointAttribute(_ element: AXUIElement, attribute: CFString) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let val = value,
              CFGetTypeID(val) == AXValueGetTypeID()
        else {
            return nil
        }
        var pt = CGPoint.zero
        return AXValueGetValue(val as! AXValue, .cgPoint, &pt) ? pt : nil
    }

    private static func sizeAttribute(_ element: AXUIElement, attribute: CFString) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let val = value,
              CFGetTypeID(val) == AXValueGetTypeID()
        else {
            return nil
        }
        var sz = CGSize.zero
        return AXValueGetValue(val as! AXValue, .cgSize, &sz) ? sz : nil
    }
}
