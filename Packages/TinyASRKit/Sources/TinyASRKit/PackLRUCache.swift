import Foundation

/// Fixed-capacity LRU cache (default capacity = 2 for instant Chinese <-> English switching).
public struct PackLRUCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    public let capacity: Int
    private var storage: [Key: Value] = [:]
    private var order: [Key] = [] // most-recently-used at the end

    public init(capacity: Int = 2) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { storage.count }
    public var keysInRecencyOrder: [Key] { order }

    public mutating func get(_ key: Key) -> Value? {
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    @discardableResult
    public mutating func insert(_ value: Value, forKey key: Key) -> (evictedKey: Key, evictedValue: Value)? {
        if storage[key] != nil {
            storage[key] = value
            touch(key)
            return nil
        }
        var evicted: (Key, Value)?
        if storage.count >= capacity, let oldest = order.first {
            order.removeFirst()
            if let oldVal = storage.removeValue(forKey: oldest) {
                evicted = (oldest, oldVal)
            }
        }
        storage[key] = value
        order.append(key)
        return evicted
    }

    public mutating func removeValue(forKey key: Key) -> Value? {
        order.removeAll { $0 == key }
        return storage.removeValue(forKey: key)
    }

    public mutating func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: Key) {
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
    }
}
