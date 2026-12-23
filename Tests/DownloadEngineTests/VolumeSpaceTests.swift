import XCTest
@testable import DownloadEngine

final class VolumeSpaceTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("VolumeSpaceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    func testTakesTheBiggerFigure() {
        XCTAssertEqual(VolumeSpace.availableBytes(important: 180, free: 156), 180)
        XCTAssertEqual(VolumeSpace.availableBytes(important: 0, free: 105), 105)
        XCTAssertEqual(VolumeSpace.availableBytes(important: 30, free: 0), 30)
        XCTAssertEqual(VolumeSpace.availableBytes(important: nil, free: 105), 105)
        XCTAssertEqual(VolumeSpace.availableBytes(important: 100, free: nil), 100)
    }

    func testFullVolumeReportsNoSpace() {
        XCTAssertEqual(VolumeSpace.availableBytes(important: 0, free: 0), 0)
        XCTAssertEqual(VolumeSpace.availableBytes(important: nil, free: 0), 0)
    }

    func testUnknownWhenThereIsNoUsableFigure() {
        XCTAssertNil(VolumeSpace.availableBytes(important: nil, free: nil))
        XCTAssertNil(VolumeSpace.availableBytes(important: 0, free: nil))
        XCTAssertNil(VolumeSpace.availableBytes(important: nil, free: -1))
        XCTAssertNil(VolumeSpace.availableBytes(important: 0, free: -1))
        XCTAssertNil(VolumeSpace.availableBytes(important: -1, free: nil))
    }

    func testAnswersForAFolderAndForALinkToOne() throws {
        let link = scratch.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch)

        for folder in [scratch!, link] {
            let available = try XCTUnwrap(VolumeSpace.availableBytes(at: folder), folder.path)
            XCTAssertGreaterThanOrEqual(available, 0)
        }
    }

    func testAFolderThatIsNotThereHasNoFigureOfItsOwn() throws {
        let missing = scratch.appendingPathComponent("gone")
        XCTAssertNil(VolumeSpace.availableBytes(at: missing))

        let dangling = scratch.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: missing)
        XCTAssertNil(VolumeSpace.availableBytes(at: dangling))
    }

    func testExistingAncestorOfAFolderStillToBeCreated() {
        let missing = scratch.appendingPathComponent("a/b")
        XCTAssertEqual(
            VolumeSpace.existingAncestor(of: missing).path,
            scratch.resolvingSymlinksInPath().path
        )
    }

    func testExistingAncestorFollowsASymlink() throws {
        let target = scratch.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let link = scratch.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertEqual(
            VolumeSpace.existingAncestor(of: link.appendingPathComponent("new")).path,
            target.resolvingSymlinksInPath().path
        )
    }
}
