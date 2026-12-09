import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import LidguardKit

/// The shared sprites: Sprites.swift says what art/sprites.txt says, every grid is well formed, and each sprite
/// renders the same pixels as its committed golden at 1x and 2x. Set LIDGUARD_UPDATE_GOLDENS=1 to rewrite the goldens
/// after a deliberate change to a sprite.
final class SpriteTests: XCTestCase {
    static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let repo = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let goldens = here.appendingPathComponent("Goldens")

    static func source() throws -> [String: [String]] {
        let text = try String(contentsOf: repo.appendingPathComponent("art/sprites.txt"), encoding: .utf8)
        var out: [String: [String]] = [:]
        var name: String?
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("== ") {
                name = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                out[name!] = []
            } else if let n = name, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                out[n]!.append(line)
            }
        }
        return out
    }

    func testTheSwiftSpritesAreTheSharedFile() throws {
        let source = try Self.source()
        XCTAssertFalse(source.isEmpty)
        XCTAssertEqual(Set(source.keys), Set(Sprites.grids.keys), "run python3 art/sprites-swift.py")
        for (name, rows) in source {
            XCTAssertEqual(Sprites.grids[name], rows, "\(name): run python3 art/sprites-swift.py")
        }
    }

    func testEveryGridIsWellFormed() {
        for (name, rows) in Sprites.grids {
            let s = PixelSprite(rows: rows, name: name)
            XCTAssertGreaterThan(s.height, 0, name)
            XCTAssertEqual(Set(rows.map(\.count)).count, 1, "\(name): rows of one width")
            XCTAssertTrue(s.letters.isSubset(of: PixelPalette.letters), "\(name): \(s.letters.subtracting(PixelPalette.letters))")
            if name.hasPrefix("bar-") {
                XCTAssertEqual([s.width, s.height], [18, 18], "\(name): the menu bar's 18 pt grid")
                XCTAssertEqual(s.letters, ["q"], "\(name): a template image has one ink")
            }
            if name.hasPrefix("row-") { XCTAssertEqual([s.width, s.height], [10, 10], name) }
        }
        XCTAssertEqual([PixelSprite.named("mascot").width, PixelSprite.named("mascot").height], [16, 15])
        XCTAssertEqual([PixelSprite.named("mascot-small").width, PixelSprite.named("mascot-small").height], [12, 10])
    }

    func testRunsCoverEveryPixelOnce() {
        for (name, rows) in Sprites.grids {
            let s = PixelSprite(rows: rows, name: name)
            let area = s.runs().reduce(0) { $0 + Int($1.rect.width) }
            XCTAssertEqual(area, s.pixels().count, name)
        }
    }

    func testEachSpriteMatchesItsGolden() throws {
        let update = ProcessInfo.processInfo.environment["LIDGUARD_UPDATE_GOLDENS"] == "1"
        if update { try FileManager.default.createDirectory(at: Self.goldens, withIntermediateDirectories: true) }
        for name in Sprites.grids.keys.sorted() {
            let sprite = PixelSprite.named(name)
            for scale in [1, 2] {
                let url = Self.goldens.appendingPathComponent("\(name)@\(scale)x.png")
                let png = try XCTUnwrap(sprite.png(scale: scale, colours: PixelPalette.night), name)
                if update {
                    try png.write(to: url)
                    continue
                }
                guard FileManager.default.fileExists(atPath: url.path) else {
                    XCTFail("\(name)@\(scale)x: no golden (LIDGUARD_UPDATE_GOLDENS=1 writes it)")
                    continue
                }
                let want = try XCTUnwrap(Self.rgba(Data(contentsOf: url)), name)
                let got = try XCTUnwrap(Self.rgba(png), name)
                XCTAssertEqual(got.width, want.width, name)
                XCTAssertEqual(got.height, want.height, name)
                XCTAssertTrue(got.bytes == want.bytes, "\(name)@\(scale)x differs from its golden")
            }
        }
    }

    /// The pixels of a PNG, redrawn into one fixed RGBA layout so encoder details do not matter.
    static func rgba(_ data: Data) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let ctx = PixelSprite.bitmap(width: image.width, height: image.height) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let p = ctx.data else { return nil }
        let count = image.width * image.height * 4
        return (image.width, image.height, Array(UnsafeBufferPointer(start: p.bindMemory(to: UInt8.self, capacity: count), count: count)))
    }
}
