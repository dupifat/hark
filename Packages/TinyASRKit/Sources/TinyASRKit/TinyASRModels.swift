import CTinyASR
import Darwin
import Dispatch
import Foundation

private struct UncheckedRawPtr: @unchecked Sendable {
    let raw: UnsafeMutableRawPointer?
}

private let gcdTinyASRParallelFor: @convention(c) (
    UnsafeMutableRawPointer?,
    Int,
    tinyasr_task?,
    UnsafeMutableRawPointer?
) -> Void = { _, count, task, ctx in
    guard let task, count > 0 else { return }
    let boxed = UncheckedRawPtr(raw: ctx)
    DispatchQueue.concurrentPerform(iterations: count) { index in
        task(boxed.raw, index)
    }
}

public enum AppleSiliconConcurrency {
    public static var performanceCoreCount: UInt32 {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return UInt32(count)
        }
        let fallback = ProcessInfo.processInfo.activeProcessorCount
        return UInt32(max(1, min(fallback, 4)))
    }
}

/// Safe RAII wrapper around `tinyasr_models` (streaming tensor loader + optional `tinypar`).
/// Not thread-safe across concurrent mutations; owned and serialized by `TinyASREngine`.
public final class TinyASRModelPack: @unchecked Sendable {
    internal let handle: OpaquePointer
    public let languages: [String]
    public let chunkMilliseconds: UInt32

    public static var libraryVersion: UInt32 {
        tinyasr_version()
    }

    public init(
        asrPath: URL,
        vadPath: URL,
        paraPath: URL? = nil,
        threads: UInt32 = AppleSiliconConcurrency.performanceCoreCount
    ) throws {
        var errBuf = [CChar](repeating: 0, count: 512)
        let errLen = errBuf.count
        let loaded = asrPath.path.withCString { asrCStr in
            vadPath.path.withCString { vadCStr in
                tinyasr_load_file(asrCStr, vadCStr, &errBuf, errLen)
            }
        }
        guard let handle = loaded else {
            let reason = String(cString: errBuf)
            throw TinyASRError.modelLoadFailed(reason.isEmpty ? "Unknown error" : reason)
        }

        if let paraPath {
            var paraErr = [CChar](repeating: 0, count: 512)
            let paraErrLen = paraErr.count
            let ok = paraPath.path.withCString { paraCStr in
                tinyasr_set_para_file(handle, paraCStr, &paraErr, paraErrLen)
            }
            if ok != 1 {
                tinyasr_free(handle)
                let reason = String(cString: paraErr)
                throw TinyASRError.paragraphModelLoadFailed(reason.isEmpty ? "Unknown error" : reason)
            }
        }

        if threads > 1 {
            tinyasr_set_parallel_for(handle, gcdTinyASRParallelFor, nil, threads)
        } else {
            tinyasr_set_threads(handle, 1)
        }

        self.handle = handle
        self.chunkMilliseconds = tinyasr_chunk_ms(handle)

        let langCount = tinyasr_lang_count(handle)
        var parsedLangs: [String] = []
        parsedLangs.reserveCapacity(Int(langCount))
        for i in 0..<langCount {
            if let cStr = tinyasr_lang(handle, i) {
                parsedLangs.append(String(cString: cStr))
            }
        }
        self.languages = parsedLangs
    }

    deinit {
        tinyasr_free(handle)
    }

    public func makeSession(
        language: String,
        beam: UInt32 = 4,
        lowCPU: Bool = false
    ) throws -> TinyASRStreamingSession {
        try TinyASRStreamingSession(model: self, language: language, beam: beam, lowCPU: lowCPU)
    }

    public func transcribeFullContext(
        samples: [Float],
        language: String,
        beam: UInt32 = 4
    ) throws -> [TinyASRWord] {
        var errBuf = [CChar](repeating: 0, count: 512)
        let errLen = errBuf.count
        let filePtr = language.withCString { langCStr in
            tinyasr_file_new(handle, langCStr, beam, &errBuf, errLen)
        }
        guard let filePtr else {
            let reason = String(cString: errBuf)
            throw TinyASRError.fileTranscriberCreationFailed(reason.isEmpty ? "Unknown error" : reason)
        }
        defer { tinyasr_file_free(filePtr) }

        var collectedWords: [TinyASRWord] = []
        let chunkSize = 16_000 * 10 // 10 s chunks
        var offset = 0
        while offset < samples.count {
            let end = min(offset + chunkSize, samples.count)
            samples[offset..<end].withUnsafeBufferPointer { buf in
                if let base = buf.baseAddress {
                    tinyasr_file_push(filePtr, base, buf.count)
                }
            }
            try drainFileWords(filePtr, into: &collectedWords)
            offset = end
        }

        tinyasr_file_finish(filePtr)
        try drainFileWords(filePtr, into: &collectedWords)
        return collectedWords
    }

    private func drainFileWords(_ filePtr: OpaquePointer, into words: inout [TinyASRWord]) throws {
        while let cJSON = tinyasr_file_next(filePtr) {
            let jsonStr = String(cString: cJSON)
            guard let data = jsonStr.data(using: .utf8) else {
                throw TinyASRError.invalidJSON("Non-UTF8 output from tinyasr_file_next")
            }
            let decoded = try JSONDecoder().decode([TinyASRWord].self, from: data)
            words.append(contentsOf: decoded)
        }
    }
}

/// Safe RAII wrapper around `tinyasr_session` (live streaming recognition).
/// Retains `TinyASRModelPack` so the underlying `tinyasr_models` pointer remains valid for its lifetime.
public final class TinyASRStreamingSession: @unchecked Sendable {
    private let model: TinyASRModelPack
    private let handle: OpaquePointer
    public let resolvedLanguage: String

    internal init(
        model: TinyASRModelPack,
        language: String,
        beam: UInt32,
        lowCPU: Bool
    ) throws {
        var errBuf = [CChar](repeating: 0, count: 512)
        let errLen = errBuf.count
        let ptr = language.withCString { langCStr in
            tinyasr_session_new(model.handle, langCStr, nil, beam, lowCPU ? 1 : 0, &errBuf, errLen)
        }
        guard let ptr else {
            let reason = String(cString: errBuf)
            throw TinyASRError.sessionCreationFailed(reason.isEmpty ? "Unknown error" : reason)
        }
        self.model = model
        self.handle = ptr
        if let langPtr = tinyasr_session_lang(ptr) {
            self.resolvedLanguage = String(cString: langPtr)
        } else {
            self.resolvedLanguage = language
        }
    }

    deinit {
        tinyasr_session_free(handle)
    }

    public func push(samples: [Float]) throws -> [TinyASREvent] {
        guard !samples.isEmpty else { return [] }
        let cJSON: UnsafePointer<CChar>? = samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return nil }
            return tinyasr_session_push(handle, base, buf.count)
        }
        guard let cJSON else { return [] }
        return try TinyASREvent.decodeArray(from: String(cString: cJSON))
    }

    public func finish() throws -> [TinyASREvent] {
        guard let cJSON = tinyasr_session_finish(handle) else { return [] }
        return try TinyASREvent.decodeArray(from: String(cString: cJSON))
    }
}
