import SwiftUI

public struct FloatingHUDView: View {
    @Bindable var coordinator: DictationCoordinator
    @State private var isHovering: Bool = false

    public init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerRow

            if showTranscriptBody {
                transcriptScrollArea
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minWidth: 220, maxWidth: 420, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18.0))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .padding(8)
    }

    private var showTranscriptBody: Bool {
        switch coordinator.state {
        case .recording, .finalizing:
            return true
        case .feedback, .error, .idle:
            return false
        }
    }

    @ViewBuilder
    private var headerRow: some View {
        HStack(spacing: 8) {
            leadingStatusIndicator

            Text(statusHeadline)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if coordinator.state.isRecording || coordinator.state == .finalizing {
                Text(LanguageNames.shortBadge(for: coordinator.activeLanguageCode))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.primary.opacity(0.1), in: Capsule())
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 8)

            if case .recording(let mode) = coordinator.state {
                if coordinator.recordingElapsed >= 10 {
                    Text(formattedElapsed(coordinator.recordingElapsed))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                if isHovering || mode == .handsFree {
                    HStack(spacing: 4) {
                        if mode == .handsFree {
                            Button {
                                coordinator.stopAndFinalize()
                            } label: {
                                Image(systemName: "stop.circle.fill")
                                    .font(.system(size: 14))
                            }
                            .buttonStyle(.plain)
                            .help("Stop & Insert")
                        }

                        Button {
                            coordinator.cancelDictation()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Cancel (Esc)")
                    }
                }
            } else if coordinator.state == .finalizing && isHovering {
                Button {
                    coordinator.cancelDictation()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Cancel (Esc)")
            }
        }
    }

    @ViewBuilder
    private var leadingStatusIndicator: some View {
        switch coordinator.state {
        case .recording:
            AudioLevelBars(level: coordinator.audioLevel)
        case .finalizing:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 18, height: 14)
        case .feedback(.inserted):
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: 14))
        case .feedback(.copied):
            Image(systemName: "doc.on.clipboard.fill")
                .foregroundStyle(.blue)
                .font(.system(size: 14))
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 14))
        case .idle:
            EmptyView()
        }
    }

    private var statusHeadline: String {
        switch coordinator.state {
        case .recording(.pushToTalk):
            return "Listening"
        case .recording(.handsFree):
            return "Hands-free"
        case .finalizing:
            return "Finalizing…"
        case .feedback(.inserted):
            return "Inserted"
        case .feedback(.copied(let reason)):
            switch reason {
            case .secureFieldFocused:
                return "Secure field — Copied"
            case .accessibilityNotGranted:
                return "Copied (no Accessibility)"
            case .noEditableTarget, .pasteEventFailed:
                return "Copied to clipboard"
            }
        case .error(let message):
            return message
        case .idle:
            return ""
        }
    }

    private var transcriptScrollArea: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(coordinator.livePreviewText.isEmpty ? "Speak now…" : coordinator.livePreviewText)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(coordinator.livePreviewText.isEmpty ? .tertiary : .primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
            }
            .frame(maxHeight: 62) // ~3 lines of 14 pt text
            .onChange(of: coordinator.livePreviewText) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private func formattedElapsed(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct AudioLevelBars: View {
    let level: Float
    private let multipliers: [CGFloat] = [0.45, 0.85, 1.0, 0.75, 0.5]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<multipliers.count, id: \.self) { index in
                let clamped = CGFloat(max(0.08, min(1.0, level)))
                let height = max(3, min(14, 3 + clamped * 11 * multipliers[index]))
                Capsule()
                    .fill(.red.opacity(0.85))
                    .frame(width: 2.5, height: height)
                    .animation(.linear(duration: 0.06), value: level)
            }
        }
        .frame(width: 20, height: 14, alignment: .center)
    }
}
