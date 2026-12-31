import Foundation
import XCTest
@testable import hark

final class ModelManifestTests: XCTestCase {
    func testBundledManifestValidAndSupportsChineseAndEnglish() throws {
        let url = try XCTUnwrap(
            Bundle(for: ModelManifestTests.self).url(forResource: "models-manifest", withExtension: "json")
                ?? Bundle.main.url(forResource: "models-manifest", withExtension: "json")
        )
        let data = try Data(contentsOf: url)
        let manifest = try JSONDecoder().decode(ModelManifest.self, from: data)

        XCTAssertEqual(manifest.version, 1)
        XCTAssertNotNil(manifest.auxModel(id: "silero_vad"))
        XCTAssertNotNil(manifest.auxModel(id: "tinylid"))
        XCTAssertNotNil(manifest.auxModel(id: "tinypar"))

        let zhPack = try XCTUnwrap(manifest.pack(id: "zh"))
        XCTAssertTrue(zhPack.bundled)
        XCTAssertEqual(zhPack.languages, ["zh-Hans", "zh-Hant"])

        let enPack = try XCTUnwrap(manifest.pack(id: "en-ru-uk"))
        XCTAssertTrue(enPack.bundled)
        XCTAssertTrue(enPack.languages.contains("en"))

        for pack in manifest.packs {
            XCTAssertEqual(pack.sha256.count, 64, "Invalid SHA-256 length for \(pack.id)")
        }

        // Auto-detect candidates must include ONLY the selected Chinese script, never both.
        let installed: Set<String> = ["zh", "en-ru-uk"]
        let simplifiedCandidates = manifest.autoDetectCandidates(
            installedPackIDs: installed,
            chineseScript: .simplified
        )
        XCTAssertTrue(simplifiedCandidates.contains("zh-Hans"))
        XCTAssertFalse(simplifiedCandidates.contains("zh-Hant"))
        XCTAssertTrue(simplifiedCandidates.contains("en"))

        let traditionalCandidates = manifest.autoDetectCandidates(
            installedPackIDs: installed,
            chineseScript: .traditional
        )
        XCTAssertTrue(traditionalCandidates.contains("zh-Hant"))
        XCTAssertFalse(traditionalCandidates.contains("zh-Hans"))
    }
}
