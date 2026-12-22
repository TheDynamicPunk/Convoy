import XCTest
@testable import DownloadEngine

/// Which statuses count as a download doing work, which is what decides when
/// the Mac is held awake.
final class DownloadStatusTests: XCTestCase {

    func testStatusesThatAreMovingOrPreparingToMoveBytesAreTransferring() {
        // Starting, validating and refreshing a link are steps inside a
        // transfer that is under way (a probe, a torrent's file check, a
        // fresh stream URL), so they count: dropping out between them would
        // let an idle Mac sleep in the middle of a download.
        let transferring: [DownloadStatus] = [.starting, .validating, .refreshingLink, .downloading]
        for status in transferring {
            XCTAssertTrue(status.isTransferring, "\(status)")
        }
    }

    func testIdleAndFinishedStatusesAreNotTransferring() {
        // .waiting is queued behind a full set of slots and
        // .awaitingDuplicateResolution is deliberately stopped until the
        // person answers the conflict sheet; neither is moving anything.
        let notTransferring: [DownloadStatus] = [
            .waiting,
            .paused,
            .completed,
            .failed(nil),
            .cancelled,
            .urlExpired(referrerURL: nil),
            .destinationMissing,
            .awaitingDuplicateResolution
        ]
        for status in notTransferring {
            XCTAssertFalse(status.isTransferring, "\(status)")
        }
    }
}
