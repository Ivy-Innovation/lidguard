import CoreText
import Foundation
import XCTest
@testable import LidguardKit

/// The bundled faces: each file is in Resources/Fonts, CoreText reads it, and it carries the PostScript name the app
/// asks for; the licence travels with them.
final class TypefaceTests: XCTestCase {
    static let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/Fonts")

    func testEveryFaceLoadsUnderItsName() throws {
        for (face, file) in zip(Typeface.faces, Typeface.files) {
            let url = Self.fonts.appendingPathComponent(file)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), file)
            let descriptors = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? []
            XCTAssertEqual(descriptors.count, 1, file)
            let name = descriptors.first.flatMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
            XCTAssertEqual(name, face, file)
        }
        let licence = try String(contentsOf: Self.fonts.appendingPathComponent(Typeface.licence), encoding: .utf8)
        XCTAssertTrue(licence.contains("SIL Open Font License, Version 1.1"))
    }

    func testOnlyTheNamedFacesShip() throws {
        let shipped = try FileManager.default.contentsOfDirectory(atPath: Self.fonts.path).filter { $0.hasSuffix(".ttf") }.sorted()
        XCTAssertEqual(shipped, Typeface.files.sorted())
    }
}
