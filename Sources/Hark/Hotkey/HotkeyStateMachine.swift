import Foundation

/// Pure, deterministic state machine for hark's smart hybrid trigger:
/// - Hold hotkey (`>= holdThreshold`) -> Push-to-talk (release stops).
/// - Double-tap hotkey (two presses within `doubleTapWindow`) -> Hands-free toggle (next press stops).
/// - Chord suppression: any other key pressed while pending cancels the pending modifier press.
/// - Escape key while active -> Cancel dictation immediately.
public struct HotkeyStateMachine: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case pendingFirstPress(pressedAt: TimeInterval)
        case awaitingSecondTap(releasedAt: TimeInterval)
        case pushToTalkActive
        case handsFreeActive
    }

    public enum Input: Equatable, Sendable {
        case hotkeyDown(at: TimeInterval)
        case hotkeyUp(at: TimeInterval)
        case holdTimerFired(at: TimeInterval)
        case doubleTapWindowExpired(at: TimeInterval)
        case otherKeyPressed
        case escapePressed
        case externalStop
    }

    public enum Action: Equatable, Sendable {
        case scheduleHoldTimer(after: TimeInterval)
        case cancelHoldTimer
        case scheduleDoubleTapExpiry(after: TimeInterval)
        case cancelDoubleTapExpiry
        case startPushToTalk
        case startHandsFree
        case stopDictation
        case cancelDictation
    }

    public let holdThreshold: TimeInterval
    public let doubleTapWindow: TimeInterval
    public private(set) var state: State = .idle

    public init(holdThreshold: TimeInterval = 0.25, doubleTapWindow: TimeInterval = 0.30) {
        self.holdThreshold = holdThreshold
        self.doubleTapWindow = doubleTapWindow
    }

    public var isDictationActive: Bool {
        switch state {
        case .pushToTalkActive, .handsFreeActive: return true
        case .idle, .pendingFirstPress, .awaitingSecondTap: return false
        }
    }

    @discardableResult
    public mutating func handle(_ input: Input) -> [Action] {
        switch (state, input) {
        case (.idle, .hotkeyDown(let t)):
            state = .pendingFirstPress(pressedAt: t)
            return [.scheduleHoldTimer(after: holdThreshold)]

        case (.pendingFirstPress(let pressedAt), .holdTimerFired(let now)):
            guard now - pressedAt >= holdThreshold - 0.005 else { return [] }
            state = .pushToTalkActive
            return [.startPushToTalk]

        case (.pendingFirstPress(let pressedAt), .hotkeyUp(let now)):
            if now - pressedAt >= holdThreshold {
                // Hold threshold already reached before timer fired.
                state = .idle
                return [.cancelHoldTimer]
            }
            state = .awaitingSecondTap(releasedAt: now)
            return [.cancelHoldTimer, .scheduleDoubleTapExpiry(after: doubleTapWindow)]

        case (.pendingFirstPress, .otherKeyPressed):
            state = .idle
            return [.cancelHoldTimer]

        case (.awaitingSecondTap(let releasedAt), .hotkeyDown(let now)):
            if now - releasedAt <= doubleTapWindow {
                state = .handsFreeActive
                return [.cancelDoubleTapExpiry, .startHandsFree]
            } else {
                state = .pendingFirstPress(pressedAt: now)
                return [.cancelDoubleTapExpiry, .scheduleHoldTimer(after: holdThreshold)]
            }

        case (.awaitingSecondTap, .doubleTapWindowExpired):
            state = .idle
            return []

        case (.awaitingSecondTap, .otherKeyPressed):
            state = .idle
            return [.cancelDoubleTapExpiry]

        case (.pushToTalkActive, .hotkeyUp):
            state = .idle
            return [.stopDictation]

        case (.handsFreeActive, .hotkeyDown):
            state = .idle
            return [.stopDictation]

        case (.pushToTalkActive, .escapePressed), (.handsFreeActive, .escapePressed):
            state = .idle
            return [.cancelDictation]

        case (_, .externalStop):
            let wasActive = isDictationActive
            state = .idle
            return wasActive ? [.cancelHoldTimer, .cancelDoubleTapExpiry] : [.cancelHoldTimer, .cancelDoubleTapExpiry]

        default:
            return []
        }
    }
}
