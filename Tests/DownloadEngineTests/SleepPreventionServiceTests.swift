import Combine
import XCTest
@testable import DownloadEngine

/// When the Mac is held awake: only while the setting is on and a download is
/// transferring, with a short grace period before it is let go.
///
/// The service is driven through its injected inputs, so these tests touch
/// neither the machine's real power state nor a download manager. The grace
/// period is awaited through the service's own pending release rather than a
/// guessed sleep, so nothing here depends on timing.
@MainActor
final class SleepPreventionServiceTests: XCTestCase {

    /// Stands in for the system and holds the service to what it promises:
    /// never more than one live assertion, a reason to show in `pmset`, and only
    /// tokens it was handed, each ended once.
    @MainActor
    private final class FakeBlocker: IdleSleepBlocker {
        private(set) var beginCount = 0
        private(set) var endCount = 0
        private var live: Set<ObjectIdentifier> = []

        func begin(reason: String) -> any NSObjectProtocol {
            XCTAssertFalse(reason.isEmpty, "the reason is what pmset and Activity Monitor show")
            XCTAssertTrue(live.isEmpty, "a second assertion was taken while one was still held")
            let token = NSObject()
            live.insert(ObjectIdentifier(token))
            beginCount += 1
            return token
        }

        func end(_ token: any NSObjectProtocol) {
            XCTAssertNotNil(live.remove(ObjectIdentifier(token)), "ended a token that wasn't live")
            endCount += 1
        }
    }

    private var enabled = true
    private var transferring = false
    private var enabledReads = 0
    private let changes = PassthroughSubject<Void, Never>()
    private let blocker = FakeBlocker()

    private func makeService() -> SleepPreventionService {
        SleepPreventionService(
            isEnabled: { [unowned self] in
                self.enabledReads += 1
                return self.enabled
            },
            hasTransferringDownload: { [unowned self] in self.transferring },
            changes: changes.eraseToAnyPublisher(),
            blocker: blocker,
            releaseDelay: .milliseconds(1)
        )
    }

    /// Sets what the service will read, then sends the change signal.
    private func update(enabled: Bool? = nil, transferring: Bool? = nil) {
        if let enabled { self.enabled = enabled }
        if let transferring { self.transferring = transferring }
        changes.send()
    }

    // MARK: - Holding and releasing

    func testHoldsTheMacAwakeOnlyWhileADownloadIsTransferring() async {
        let service = makeService()
        service.start()
        XCTAssertFalse(service.isPreventingSleep)

        update(transferring: true)
        XCTAssertTrue(service.isPreventingSleep)

        update(transferring: false)
        XCTAssertTrue(service.isPreventingSleep, "still held through the grace period")
        XCTAssertNotNil(service.pendingRelease)

        await service.pendingRelease?.value
        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.beginCount, 1)
        XCTAssertEqual(blocker.endCount, 1)
    }

    func testRepeatedSignalsDoNotStackAssertions() {
        let service = makeService()
        service.start()

        update(transferring: true)
        update(transferring: true)
        update(transferring: true)

        XCTAssertTrue(service.isPreventingSleep)
        XCTAssertEqual(blocker.beginCount, 1)
    }

    func testHoldsTheMacAwakeIfADownloadIsAlreadyTransferringAtStart() {
        transferring = true
        let service = makeService()

        service.start()

        XCTAssertTrue(service.isPreventingSleep)
    }

    func testStartingTwiceFollowsTheSignalsOnlyOnce() {
        let service = makeService()
        service.start()
        service.start()
        XCTAssertEqual(enabledReads, 1, "the second start does nothing")

        changes.send()

        XCTAssertEqual(enabledReads, 2, "one signal is one evaluation, not two")
    }

    // MARK: - The grace period

    func testADownloadStartingDuringTheGracePeriodKeepsTheSameAssertion() async {
        let service = makeService()
        service.start()
        update(transferring: true)
        update(transferring: false)
        let pending = service.pendingRelease
        XCTAssertNotNil(pending)

        update(transferring: true)
        XCTAssertNil(service.pendingRelease, "the release is cancelled, not left to fire")

        // The cancelled release has to stay cancelled once it wakes.
        await pending?.value
        XCTAssertTrue(service.isPreventingSleep)
        XCTAssertEqual(blocker.beginCount, 1, "no gap and no second assertion")
        XCTAssertEqual(blocker.endCount, 0)
    }

    func testRedundantSignalsDuringTheGracePeriodDoNotRestartIt() async {
        let service = makeService()
        service.start()
        update(transferring: true)
        update(transferring: false)
        let pending = service.pendingRelease
        XCTAssertNotNil(pending)

        update(transferring: false)
        update(transferring: false)

        XCTAssertEqual(service.pendingRelease, pending, "the countdown keeps running; it isn't replaced or extended")
        await pending?.value
        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.endCount, 1)
    }

    func testNothingIsScheduledWhenNothingIsHeld() {
        let service = makeService()
        service.start()

        update(transferring: false)

        XCTAssertNil(service.pendingRelease)
        XCTAssertEqual(blocker.endCount, 0)
    }

    // MARK: - The setting

    func testTurningTheSettingOffReleasesImmediately() {
        let service = makeService()
        service.start()
        update(transferring: true)

        update(enabled: false)

        XCTAssertFalse(service.isPreventingSleep, "no grace period when the person turns it off")
        XCTAssertEqual(blocker.endCount, 1)
        XCTAssertNil(service.pendingRelease)
    }

    func testTurningTheSettingOffDuringTheGracePeriodReleasesOnlyOnce() async {
        let service = makeService()
        service.start()
        update(transferring: true)
        update(transferring: false)
        let pending = service.pendingRelease

        update(enabled: false)
        await pending?.value

        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.endCount, 1)
    }

    func testTurningTheSettingOffAndBackOnWhileDownloadingTakesANewAssertion() {
        let service = makeService()
        service.start()
        update(transferring: true)

        update(enabled: false)
        update(enabled: true)

        XCTAssertTrue(service.isPreventingSleep)
        XCTAssertEqual(blocker.beginCount, 2)
        XCTAssertEqual(blocker.endCount, 1)
    }

    func testTurningTheSettingOnWhileDownloadingHoldsTheMac() {
        enabled = false
        transferring = true
        let service = makeService()
        service.start()
        XCTAssertFalse(service.isPreventingSleep)

        update(enabled: true)

        XCTAssertTrue(service.isPreventingSleep)
    }

    func testTurningTheSettingOnWhileIdleHoldsNothing() {
        enabled = false
        let service = makeService()
        service.start()

        update(enabled: true)

        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.beginCount, 0)
        XCTAssertNil(service.pendingRelease)
    }

    func testNeverHoldsTheMacWhileTheSettingIsOff() {
        enabled = false
        let service = makeService()
        service.start()

        update(transferring: true)

        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.beginCount, 0)
    }

    // MARK: - Stopping

    func testStopLetsGoAtOnceAndIgnoresLaterSignalsUntilStartedAgain() {
        let service = makeService()
        service.start()
        update(transferring: true)

        service.stop()
        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.endCount, 1)

        update(transferring: true)
        XCTAssertFalse(service.isPreventingSleep, "no longer following the signals")

        service.start()
        XCTAssertTrue(service.isPreventingSleep, "start() after stop() picks the downloads up again")
        XCTAssertEqual(blocker.beginCount, 2)
    }

    func testStopDuringTheGracePeriodReleasesOnlyOnce() async {
        let service = makeService()
        service.start()
        update(transferring: true)
        update(transferring: false)
        let pending = service.pendingRelease

        service.stop()
        await pending?.value

        XCTAssertFalse(service.isPreventingSleep)
        XCTAssertEqual(blocker.endCount, 1)
        XCTAssertNil(service.pendingRelease)
    }

    // MARK: - The change signals the real service listens to

    func testChangeSignalsArriveAfterTheValueTheyAnnounceHasLanded() async {
        let source = ObservableObjectPublisher()
        var value = 0
        var seen: [Int] = []
        let delivered = expectation(description: "delivered")
        let subscription = SleepPreventionService.deferredChanges(source).sink { _ in
            seen.append(value)
            delivered.fulfill()
        }

        source.send()   // like objectWillChange: it fires before the change lands
        value = 1
        XCTAssertTrue(seen.isEmpty, "delivered in the same turn, before the new value could be read")

        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(seen, [1])
        subscription.cancel()
    }

    func testChangeSignalsFromEverySourceAreDelivered() async {
        let first = ObservableObjectPublisher()
        let second = ObservableObjectPublisher()
        let delivered = expectation(description: "one signal per source")
        delivered.expectedFulfillmentCount = 2
        let subscription = SleepPreventionService.deferredChanges(first, second).sink { _ in
            delivered.fulfill()
        }

        first.send()
        second.send()

        await fulfillment(of: [delivered], timeout: 5)
        subscription.cancel()
    }

    // MARK: - The real blocker

    func testTheRealBlockerAlwaysPreventsIdleSleep() {
        // Every other test uses a fake, so none of them would notice the options
        // sent to the system losing the one bit this service exists for.
        XCTAssertTrue(ProcessInfoIdleSleepBlocker.options.contains(.idleSystemSleepDisabled))
    }

    // MARK: - The setting itself

    func testTheSettingIsOnByDefault() throws {
        // This only reads. It can't set the value first and restore defaults,
        // because AppSettings keeps its value cached and removing the stored key
        // doesn't reset it (see the test below). So it relies on the cache having
        // been filled from a clean start, which holds as long as every test that
        // changes this setting puts it back, as the one below does. A leftover
        // stored value from an aborted run would be read instead of the declared
        // default, so say that rather than fail for the wrong reason.
        try XCTSkipIf(
            UserDefaults.standard.object(forKey: "preventSleepWhileDownloading") != nil,
            "a stored value is hiding the declared default"
        )

        XCTAssertTrue(AppSettings.shared.preventSleepWhileDownloading)
    }

    func testTheSettingIsStoredWhereRestoreDefaultsClearsIt() {
        // restoreDefaults() clears every stored setting, not just this one, so
        // put back the whole stored domain afterwards, and this property's
        // in-memory value too: AppSettings keeps that cached, and removing a
        // key doesn't reset it.
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let savedDomain = defaults.persistentDomain(forName: domain)
        let settings = AppSettings.shared
        let previous = settings.preventSleepWhileDownloading
        defer {
            settings.preventSleepWhileDownloading = previous
            if let savedDomain {
                defaults.setPersistentDomain(savedDomain, forName: domain)
            } else {
                defaults.removePersistentDomain(forName: domain)
            }
        }

        // The key is spelled out on purpose: it is what is stored on people's
        // Macs, so renaming it would quietly reset their choice.
        let key = "preventSleepWhileDownloading"
        settings.preventSleepWhileDownloading = false
        XCTAssertEqual(defaults.object(forKey: key) as? Bool, false)

        settings.restoreDefaults()

        XCTAssertNil(defaults.object(forKey: key), "restoreDefaults() only clears keys listed in Key.allCases")
    }
}
