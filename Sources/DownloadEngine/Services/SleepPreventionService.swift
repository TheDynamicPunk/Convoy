import Combine
import Foundation
import os

/// Starts and stops preventing the Mac from sleeping just because it is idle.
///
/// A seam, so tests can count calls instead of changing the power state of the
/// machine they run on.
@MainActor
protocol IdleSleepBlocker {
    /// Sleep stays prevented only while the caller holds the returned token.
    func begin(reason: String) -> any NSObjectProtocol
    func end(_ token: any NSObjectProtocol)
}

/// Prevents idle sleep with a `ProcessInfo` activity, which takes a
/// `PreventUserIdleSystemSleep` power assertion on the app's behalf.
///
/// That assertion only stops the Mac sleeping because nobody is using it. Per
/// Apple's IOKit documentation for it, a closed lid, the Apple menu and a low
/// battery still sleep the Mac, the display may still sleep, and it has no
/// effect while the Mac is in Dark Wake, so a Mac in a bag can't be held awake
/// by it. The system drops it if the process dies. While it is held it shows
/// in `pmset -g assertions` and in Activity Monitor's Preventing Sleep column,
/// under the reason.
///
/// `.userInitiated` is Apple's option for work the person started, such as
/// downloading a file. It includes `.idleSystemSleepDisabled`, which is what
/// this exists for, and it rules out App Nap's timer and I/O throttling by
/// contract instead of leaving that to the system's heuristics. (A hidden
/// Convoy downloading a torrent wasn't napped even without it, when checked in
/// Activity Monitor.) It also covers sudden and automatic termination, which do
/// nothing for Convoy today because it doesn't opt in to either.
struct ProcessInfoIdleSleepBlocker: IdleSleepBlocker {
    /// Must always include `.idleSystemSleepDisabled`; a test holds it to that.
    static let options: ProcessInfo.ActivityOptions = .userInitiated

    func begin(reason: String) -> any NSObjectProtocol {
        ProcessInfo.processInfo.beginActivity(options: Self.options, reason: reason)
    }

    func end(_ token: any NSObjectProtocol) {
        ProcessInfo.processInfo.endActivity(token)
    }
}

/// Keeps the Mac from idle-sleeping while a download is transferring, if the
/// person has that turned on (`AppSettings.preventSleepWhileDownloading`).
///
/// What counts as transferring is `DownloadStatus.isTransferring`, so a queued,
/// paused or finished download, one stopped at a filename-conflict sheet, and a
/// torrent that is only seeding all let the Mac sleep.
///
/// Turning the setting off releases at once. When the last download stops
/// transferring, the Mac is held for `releaseDelay` longer before it is let
/// go. That gap exists because a Mac that has already been idle longer than its
/// sleep timeout sleeps the moment nothing holds it awake, and the moment
/// between one download finishing and the next queued one starting must never
/// be that moment.
@MainActor
public final class SleepPreventionService {
    private let isEnabled: @MainActor () -> Bool
    private let hasTransferringDownload: @MainActor () -> Bool
    private let changes: AnyPublisher<Void, Never>
    private let blocker: any IdleSleepBlocker
    private let releaseDelay: Duration
    private let logger = Logger(subsystem: "Convoy", category: "SleepPrevention")

    private var subscription: AnyCancellable?
    /// Held for exactly as long as sleep is being prevented.
    private var activity: (any NSObjectProtocol)?
    /// The scheduled release, while the grace period is running. Readable by
    /// tests, which await it instead of sleeping for a guessed time.
    private(set) var pendingRelease: Task<Void, Never>?

    var isPreventingSleep: Bool { activity != nil }

    /// - Parameters:
    ///   - isEnabled: Whether the person has asked for sleep to be prevented.
    ///   - hasTransferringDownload: Whether any download is transferring now.
    ///   - changes: Fires after either of the above may have changed. Must
    ///     deliver once the new value can be read; see `deferredChanges`.
    ///   - releaseDelay: How long to hold on after the last download stops.
    init(
        isEnabled: @escaping @MainActor () -> Bool,
        hasTransferringDownload: @escaping @MainActor () -> Bool,
        changes: AnyPublisher<Void, Never>,
        blocker: any IdleSleepBlocker,
        releaseDelay: Duration = .seconds(5)
    ) {
        self.isEnabled = isEnabled
        self.hasTransferringDownload = hasTransferringDownload
        self.changes = changes
        self.blocker = blocker
        self.releaseDelay = releaseDelay
    }

    public convenience init(manager: DownloadManager) {
        let settings = AppSettings.shared
        self.init(
            isEnabled: { settings.preventSleepWhileDownloading },
            hasTransferringDownload: { manager.tasks.contains { $0.status.isTransferring } },
            // The manager sends one of these for every task's status change.
            changes: SleepPreventionService.deferredChanges(manager.objectWillChange, settings.objectWillChange),
            blocker: ProcessInfoIdleSleepBlocker()
        )
    }

    /// One signal for any of the given "something is about to change" signals,
    /// delivered a turn of the run loop later.
    ///
    /// `objectWillChange` fires before the new value lands, which is why
    /// DownloadManager defers its own read of the settings the same way.
    /// Delivering a turn late is what makes `evaluate()` see what was just
    /// written instead of what was there a moment before.
    static func deferredChanges(_ sources: ObservableObjectPublisher...) -> AnyPublisher<Void, Never> {
        Publishers.MergeMany(sources)
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// Begins following the setting and the downloads. Safe to call twice.
    public func start() {
        guard subscription == nil else { return }
        subscription = changes.sink { [weak self] _ in self?.evaluate() }
        // Something may already be transferring, such as a download that
        // started before this was set up.
        evaluate()
    }

    /// Stops following the setting and the downloads and lets the Mac sleep
    /// again. The app itself never needs this, because the system drops the
    /// assertion when the process ends; it pairs `start()` for tearing the
    /// service down, which tests do. Calling `start()` again resumes.
    public func stop() {
        subscription = nil
        release()
    }

    /// Brings the assertion in line with the setting and the downloads as
    /// they are now. Idempotent, so any number of redundant signals is harmless.
    func evaluate() {
        guard isEnabled() else {
            release()
            return
        }
        if hasTransferringDownload() {
            cancelPendingRelease()
            acquire()
        } else {
            scheduleRelease()
        }
    }

    private func acquire() {
        guard activity == nil else { return }
        activity = blocker.begin(reason: "Convoy is downloading")
        logger.notice("keeping the Mac awake: a download is transferring")
    }

    private func release() {
        cancelPendingRelease()
        guard let activity else { return }
        blocker.end(activity)
        self.activity = nil
        logger.notice("no longer keeping the Mac awake")
    }

    private func scheduleRelease() {
        guard activity != nil, pendingRelease == nil else { return }
        pendingRelease = Task { [weak self, releaseDelay] in
            try? await Task.sleep(for: releaseDelay)
            // Cancelled when a download started transferring again, or the
            // setting changed, while this was waiting.
            guard !Task.isCancelled else { return }
            self?.release()
        }
    }

    private func cancelPendingRelease() {
        pendingRelease?.cancel()
        pendingRelease = nil
    }
}
