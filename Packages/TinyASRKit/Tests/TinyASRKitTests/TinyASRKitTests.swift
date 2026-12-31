import Foundation
import XCTest
@testable import TinyASRKit

final class TinyASRKitTests: XCTestCase {
    func testLibraryVersionIsAtLeast10() {
        XCTAssertGreaterThanOrEqual(TinyASRModelPack.libraryVersion, 10)
    }

    func testTranscriptAssemblerJoiningAndReplace() {
        var assembler = TinyASRTranscriptAssembler()

        assembler.apply([
            .commit([
                TinyASRWord(text: "Hello,", start: 0.1, end: 0.4, join: false),
                TinyASRWord(text: "world.", start: 0.5, end: 0.8, join: false)
            ]),
            .partial(
                open: [TinyASRWord(text: "How", start: 1.0, end: 1.2, join: false)],
                tail: [TinyASRWord(text: "are", start: 1.2, end: 1.4, join: false)]
            )
        ])
        XCTAssertEqual(assembler.renderedText, "Hello, world. How are")

        // Replace event (from tinypar) replaces all committed words with paragraph breaks.
        assembler.apply([
            .replace([
                TinyASRWord(text: "First", join: false),
                TinyASRWord(text: "line.", join: false),
                TinyASRWord(text: "\n\n", join: true),
                TinyASRWord(text: "Second", join: false),
                TinyASRWord(text: "paragraph.", join: false)
            ])
        ])
        XCTAssertEqual(assembler.renderedText, "First line.\n\nSecond paragraph.")
    }

    func testChineseCharacterJoiningNoExtraSpaces() {
        let words: [TinyASRWord] = [
            TinyASRWord(text: "你", join: false),
            TinyASRWord(text: "好", join: true),
            TinyASRWord(text: "世", join: true),
            TinyASRWord(text: "界", join: true),
            TinyASRWord(text: "。", join: true)
        ]
        XCTAssertEqual(TinyASRTranscriptAssembler.joinWords(words), "你好世界。")
    }

    func testPackLRUCacheEvictionAndRecency() {
        var cache = PackLRUCache<String, Int>(capacity: 2)
        XCTAssertNil(cache.insert(1, forKey: "en-ru-uk"))
        XCTAssertNil(cache.insert(2, forKey: "zh"))
        XCTAssertEqual(cache.keysInRecencyOrder, ["en-ru-uk", "zh"])

        // Touch en-ru-uk so zh becomes oldest.
        XCTAssertEqual(cache.get("en-ru-uk"), 1)
        XCTAssertEqual(cache.keysInRecencyOrder, ["zh", "en-ru-uk"])

        let evicted = cache.insert(3, forKey: "ja")
        XCTAssertEqual(evicted?.evictedKey, "zh")
        XCTAssertEqual(evicted?.evictedValue, 2)
        XCTAssertEqual(cache.keysInRecencyOrder, ["en-ru-uk", "ja"])
    }

    func testRealBundledModelsSmokeTest() async throws {
        // Locate repo's fetched Models directory relative to this test file.
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent() // TinyASRKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // TinyASRKit
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // hark

        let modelsDir = repoRoot.appendingPathComponent("Sources/Hark/Resources/Models")
        let vadURL = modelsDir.appendingPathComponent("silero_vad.onnx")
        let lidURL = modelsDir.appendingPathComponent("tinylid.bin")
        let paraURL = modelsDir.appendingPathComponent("tinypar.tpar")
        let enURL = modelsDir.appendingPathComponent("en-ru-uk.tzf")
        let zhURL = modelsDir.appendingPathComponent("zh.tzf")

        let fm = FileManager.default
        guard fm.fileExists(atPath: vadURL.path),
              fm.fileExists(atPath: lidURL.path),
              fm.fileExists(atPath: paraURL.path),
              fm.fileExists(atPath: enURL.path),
              fm.fileExists(atPath: zhURL.path)
        else {
            throw XCTSkip("Bundled models not populated; run scripts/fetch-models.sh first.")
        }

        let engine = TinyASREngine(
            config: .init(vadPath: vadURL, lidPath: lidURL, paraPath: paraURL, lruCapacity: 2)
        )
        await engine.updateInstalledPacks([
            InstalledPackDescriptor(id: "en-ru-uk", path: enURL, languages: ["en", "ru", "uk"]),
            InstalledPackDescriptor(id: "zh", path: zhURL, languages: ["zh-Hans", "zh-Hant"])
        ])

        try await engine.warmUp(preferredLanguages: ["zh-Hans", "en"])

        let resolvedZh = try await engine.startSession(
            initialLanguage: "zh-Hans",
            autoDetect: true,
            candidateLanguages: ["zh-Hans", "en"]
        )
        XCTAssertEqual(resolvedZh, "zh-Hans")

        // Feed 1.5 seconds of silence (16 kHz mono f32) and verify clean streaming + second pass.
        let silence = [Float](repeating: 0, count: 16_000)
        _ = try await engine.pushAudio(silence)
        _ = try await engine.pushAudio(Array(silence.prefix(8_000)))
        let result = try await engine.finishSession()
        XCTAssertEqual(result.text, "")

        // Switch to English pack (hot in 2-pack LRU cache) and verify session lifecycle.
        let resolvedEn = try await engine.startSession(
            initialLanguage: "en",
            autoDetect: false,
            candidateLanguages: ["en"]
        )
        XCTAssertEqual(resolvedEn, "en")
        _ = try await engine.pushAudio(silence)
        let enResult = try await engine.finishSession()
        XCTAssertEqual(enResult.language, "en")
    }
}
