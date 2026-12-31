import CryptoKit
import Foundation
import Observation
import OSLog
import TinyASRKit

public enum PackDownloadState: Equatable, Sendable {
    case notInstalled
    case downloading(progress: Double)
    case verifying
    case installed(bundled: Bool)
    case failed(String)
}

@MainActor
@Observable
public final class ModelManager {
    private static let logger = Logger(subsystem: "dev.hark.app", category: "ModelManager")

    public let manifest: ModelManifest
    public private(set) var packStates: [String: PackDownloadState] = [:]

    private let bundledModelsDirectory: URL
    private let userModelsDirectory: URL
    private var activeDownloads: [String: Task<Void, Never>] = [:]

    public init(
        manifest: ModelManifest? = nil,
        bundledModelsDirectory: URL? = nil,
        userModelsDirectory: URL? = nil
    ) {
        self.manifest = manifest ?? Self.loadBundledManifest()
        self.bundledModelsDirectory = bundledModelsDirectory ?? Self.defaultBundledModelsDirectory()
        self.userModelsDirectory = userModelsDirectory ?? Self.defaultUserModelsDirectory()
        try? FileManager.default.createDirectory(at: self.userModelsDirectory, withIntermediateDirectories: true)
        refreshInstalledStates()
    }

    public var vadModelURL: URL? {
        guard let entry = manifest.auxModel(id: "silero_vad") else { return nil }
        return resolveModelFile(uncompressedFilename: entry.uncompressedFilename)
    }

    public var lidModelURL: URL? {
        guard let entry = manifest.auxModel(id: "tinylid") else { return nil }
        return resolveModelFile(uncompressedFilename: entry.uncompressedFilename)
    }

    public var paraModelURL: URL? {
        guard let entry = manifest.auxModel(id: "tinypar") else { return nil }
        return resolveModelFile(uncompressedFilename: entry.uncompressedFilename)
    }

    public var installedPackIDs: Set<String> {
        Set(packStates.compactMap { key, state in
            if case .installed = state { return key }
            return nil
        })
    }

    public func installedPackDescriptors() -> [InstalledPackDescriptor] {
        manifest.packs.compactMap { pack in
            guard let url = resolveModelFile(uncompressedFilename: pack.uncompressedFilename) else {
                return nil
            }
            return InstalledPackDescriptor(id: pack.id, path: url, languages: pack.languages)
        }
    }

    public func installedLanguages(chineseScript: ChineseScriptPreference) -> [String] {
        manifest.autoDetectCandidates(installedPackIDs: installedPackIDs, chineseScript: chineseScript)
    }

    public func refreshInstalledStates() {
        let fm = FileManager.default
        for pack in manifest.packs {
            if case .downloading = packStates[pack.id] { continue }
            if case .verifying = packStates[pack.id] { continue }

            let bundledPath = bundledModelsDirectory.appendingPathComponent(pack.uncompressedFilename)
            let userPath = userModelsDirectory.appendingPathComponent(pack.uncompressedFilename)
            if fm.fileExists(atPath: bundledPath.path) {
                packStates[pack.id] = .installed(bundled: true)
            } else if fm.fileExists(atPath: userPath.path) {
                packStates[pack.id] = .installed(bundled: false)
            } else {
                packStates[pack.id] = .notInstalled
            }
        }
    }

    public func downloadPack(_ pack: ModelPackEntry, onInstalled: (@MainActor () -> Void)? = nil) {
        guard activeDownloads[pack.id] == nil else { return }
        guard let url = URL(string: manifest.baseURL + pack.filename) else {
            packStates[pack.id] = .failed("Invalid download URL")
            return
        }

        packStates[pack.id] = .downloading(progress: 0)
        let destURL = userModelsDirectory.appendingPathComponent(pack.uncompressedFilename)

        let task = Task { [weak self] in
            guard let self else { return }
            defer { self.activeDownloads.removeValue(forKey: pack.id) }

            do {
                try await Self.downloadVerifyAndDecompress(
                    from: url,
                    expectedSHA256: pack.sha256,
                    expectedBytes: pack.compressedBytes,
                    destinationURL: destURL,
                    onProgress: { progress in
                        Task { @MainActor [weak self] in
                            self?.packStates[pack.id] = .downloading(progress: progress)
                        }
                    },
                    onVerifying: {
                        Task { @MainActor [weak self] in
                            self?.packStates[pack.id] = .verifying
                        }
                    }
                )
                self.packStates[pack.id] = .installed(bundled: false)
                onInstalled?()
            } catch is CancellationError {
                self.packStates[pack.id] = .notInstalled
            } catch {
                Self.logger.error("Pack download failed for \(pack.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                self.packStates[pack.id] = .failed(error.localizedDescription)
            }
        }
        activeDownloads[pack.id] = task
    }

    public func cancelDownload(packID: String) {
        activeDownloads[packID]?.cancel()
        activeDownloads.removeValue(forKey: packID)
        refreshInstalledStates()
    }

    public func deleteDownloadedPack(_ pack: ModelPackEntry, onRemoved: (@MainActor () -> Void)? = nil) {
        guard !pack.bundled else { return }
        let userPath = userModelsDirectory.appendingPathComponent(pack.uncompressedFilename)
        try? FileManager.default.removeItem(at: userPath)
        refreshInstalledStates()
        onRemoved?()
    }

    // MARK: - Private Helpers

    private func resolveModelFile(uncompressedFilename: String) -> URL? {
        let fm = FileManager.default
        let bundled = bundledModelsDirectory.appendingPathComponent(uncompressedFilename)
        if fm.fileExists(atPath: bundled.path) { return bundled }
        let user = userModelsDirectory.appendingPathComponent(uncompressedFilename)
        if fm.fileExists(atPath: user.path) { return user }
        return nil
    }

    private nonisolated static func downloadVerifyAndDecompress(
        from url: URL,
        expectedSHA256: String,
        expectedBytes: Int64,
        destinationURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
        onVerifying: @escaping @Sendable () -> Void
    ) async throws {
        let fm = FileManager.default
        let tmpDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let tmpGzURL = tmpDir.appendingPathComponent(".\(destinationURL.lastPathComponent).gz.tmp")
        let tmpOutURL = tmpDir.appendingPathComponent(".\(destinationURL.lastPathComponent).tmp")
        defer {
            try? fm.removeItem(at: tmpGzURL)
            try? fm.removeItem(at: tmpOutURL)
        }

        var request = URLRequest(url: url)
        request.setValue("hark/0.1", forHTTPHeaderField: "User-Agent")

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "HarkModelDownloader",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Server returned an error downloading model."]
            )
        }

        let totalExpected = http.expectedContentLength > 0 ? http.expectedContentLength : expectedBytes
        fm.createFile(atPath: tmpGzURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmpGzURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(256 * 1024)
        var downloaded: Int64 = 0
        var lastReported: Double = 0

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 256 * 1024 {
                hasher.update(data: buffer)
                try handle.write(contentsOf: buffer)
                downloaded += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if totalExpected > 0 {
                    let progress = min(0.99, Double(downloaded) / Double(totalExpected))
                    if progress - lastReported >= 0.01 {
                        lastReported = progress
                        onProgress(progress)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            hasher.update(data: buffer)
            try handle.write(contentsOf: buffer)
            downloaded += Int64(buffer.count)
        }
        try handle.close()

        onVerifying()

        let digest = hasher.finalize()
        let actualSHA = digest.map { String(format: "%02x", $0) }.joined()
        guard actualSHA.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
            throw NSError(
                domain: "HarkModelDownloader",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "SHA-256 verification failed for downloaded model."]
            )
        }

        // Decompress gzip archive cleanly using macOS system gunzip (streaming, zero extra RAM).
        try gunzipFile(from: tmpGzURL, to: tmpOutURL)

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tmpOutURL, to: destinationURL)
    }

    private nonisolated static func gunzipFile(from gzURL: URL, to outURL: URL) throws {
        let fm = FileManager.default
        fm.createFile(atPath: outURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: outURL)
        defer { try? outHandle.close() }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        proc.arguments = ["-c", gzURL.path]
        proc.standardOutput = outHandle
        let errPipe = Pipe()
        proc.standardError = errPipe

        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? "gunzip exited with \(proc.terminationStatus)"
            throw NSError(
                domain: "HarkModelDownloader",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Failed to decompress model: \(errText)"]
            )
        }
    }

    private static func loadBundledManifest() -> ModelManifest {
        if let url = Bundle.main.url(forResource: "models-manifest", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(ModelManifest.self, from: data)
        {
            return decoded
        }
        return ModelManifest(version: 1, baseURL: "", auxModels: [], packs: [])
    }

    private static func defaultBundledModelsDirectory() -> URL {
        if let url = Bundle.main.url(forResource: "Models", withExtension: nil) {
            return url
        }
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Models")
    }

    private static func defaultUserModelsDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("hark/models", isDirectory: true)
    }
}
