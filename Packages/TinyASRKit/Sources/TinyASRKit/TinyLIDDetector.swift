import CTinyASR
import Dispatch
import Foundation

private struct UncheckedLIDPtr: @unchecked Sendable {
    let raw: UnsafeMutableRawPointer?
}

private let gcdTinyLIDParallelFor: @convention(c) (
    UnsafeMutableRawPointer?,
    Int,
    tinylid_task?,
    UnsafeMutableRawPointer?
) -> Void = { _, count, task, ctx in
    guard let task, count > 0 else { return }
    let boxed = UncheckedLIDPtr(raw: ctx)
    DispatchQueue.concurrentPerform(iterations: count) { index in
        task(boxed.raw, index)
    }
}

/// Safe RAII wrapper around `TinylidModel` (spoken language identification with Silero VAD).
public final class TinyLIDDetector: @unchecked Sendable {
    private let handle: OpaquePointer

    public init(
        modelPath: URL,
        vadPath: URL,
        threads: UInt32 = AppleSiliconConcurrency.performanceCoreCount
    ) throws {
        let modelData = try Data(contentsOf: modelPath)
        let vadData = try Data(contentsOf: vadPath)

        let loaded: OpaquePointer? = modelData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return tinylid_load(base, rawBuf.count)
        }
        guard let handle = loaded else {
            throw TinyASRError.lidLoadFailed("tinylid_load returned NULL for \(modelPath.lastPathComponent)")
        }

        let vadStatus: Int32 = vadData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return tinylid_set_vad(handle, base, rawBuf.count)
        }
        if vadStatus != 0 {
            tinylid_free(handle)
            throw TinyASRError.vadAttachmentFailed
        }

        if threads > 1 {
            tinylid_set_parallel_for(handle, gcdTinyLIDParallelFor, nil, threads)
        } else {
            tinylid_set_threads(handle, 1)
        }

        self.handle = handle
    }

    deinit {
        tinylid_free(handle)
    }

    /// Returns the number of speech samples detected by Silero VAD in `samples` (16 kHz mono f32).
    public func speechSampleCount(in samples: [Float]) -> Int {
        guard !samples.isEmpty else { return 0 }
        var out = [Float](repeating: 0, count: samples.count)
        let written: Int64 = samples.withUnsafeBufferPointer { inBuf in
            out.withUnsafeMutableBufferPointer { outBuf in
                guard let inBase = inBuf.baseAddress, let outBase = outBuf.baseAddress else {
                    return -1
                }
                return tinylid_speech(handle, inBase, inBuf.count, outBase)
            }
        }
        return written > 0 ? Int(written) : 0
    }

    /// Detects the spoken language among `candidates` (e.g. `["en", "zh-Hans"]`).
    /// Returns `nil` when there is no speech or none of the candidates match.
    public func detect(samples: [Float], candidates: [String]) -> TinyLIDResult? {
        guard !samples.isEmpty else { return nil }
        let candidateList = candidates.joined(separator: ",")
        var langBuf = [CChar](repeating: 0, count: 64)
        let langBufLen = langBuf.count
        var prob: Float = 0

        let status: Int32 = samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return -1 }
            return candidateList.withCString { candCStr in
                tinylid_detect(handle, base, buf.count, candCStr, &langBuf, langBufLen, &prob)
            }
        }
        guard status == 1 else { return nil }
        let code = String(cString: langBuf)
        guard !code.isEmpty else { return nil }
        return TinyLIDResult(language: code, probability: prob)
    }
}
