import AppKit
import Foundation

public struct PasteboardItemSnapshot: Equatable, Sendable {
    public let representations: [String: Data]

    public init(representations: [String: Data]) {
        self.representations = representations
    }
}

public struct PasteboardSnapshot: Equatable, Sendable {
    public let items: [PasteboardItemSnapshot]

    public init(items: [PasteboardItemSnapshot]) {
        self.items = items
    }
}

@MainActor
public protocol PasteboardClient: AnyObject {
    var changeCount: Int { get }
    func captureSnapshot() -> PasteboardSnapshot
    func writeText(_ text: String, transient: Bool) -> Int
    func restoreSnapshot(_ snapshot: PasteboardSnapshot)
}

@MainActor
public final class SystemPasteboardClient: PasteboardClient {
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    public func captureSnapshot() -> PasteboardSnapshot {
        guard let pbItems = pasteboard.pasteboardItems else {
            return PasteboardSnapshot(items: [])
        }
        let snapshots: [PasteboardItemSnapshot] = pbItems.compactMap { item in
            var reps: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    reps[type.rawValue] = data
                }
            }
            return reps.isEmpty ? nil : PasteboardItemSnapshot(representations: reps)
        }
        return PasteboardSnapshot(items: snapshots)
    }

    @discardableResult
    public func writeText(_ text: String, transient: Bool) -> Int {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if transient {
            item.setData(Data(), forType: Self.transientType)
        }
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    public func restoreSnapshot(_ snapshot: PasteboardSnapshot) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }
        let pbItems: [NSPasteboardItem] = snapshot.items.map { itemSnap in
            let item = NSPasteboardItem()
            for (rawType, data) in itemSnap.representations {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            return item
        }
        pasteboard.writeObjects(pbItems)
    }
}
