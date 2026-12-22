import Foundation
import SwiftUI

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    /// Every stored setting's name. The properties below read theirs from
    /// here, so restoring defaults can't miss one added later.
    private enum Key: String, CaseIterable {
        case downloadDirectory
        case maxConcurrentDownloads
        case defaultSegmentCount
        case speedLimit
        case autoStartDownloads
        case bringWindowToFrontOnCapture
        case confirmCapturedDownloads
        case showNotifications
        case playCompletionSound
        case temporaryFilesNoticeThresholdGB
        case theme
        case preferredAudioLanguage
        case youtubeUseBrowserCookies
        case youtubeCookieBrowser
        case keepHelpersUpToDate
        case downloadCategoriesEnabled
        case downloadCategories
        case hideDockIcon
        case preventSleepWhileDownloading
        case torrentSeedingPolicy
        case torrentSeedRatioLimit
        case torrentSeedDurationMinutes
        case torrentUploadLimitKBps
        case torrentListenPort
        case torrentEnableUPnP
        case torrentEnableLSD
        case torrentPersistDHT
    }
    
    @AppStorage(Key.downloadDirectory.rawValue) public var downloadDirectory: String = ""
    @AppStorage(Key.maxConcurrentDownloads.rawValue) public var maxConcurrentDownloads: Int = 3
    @AppStorage(Key.defaultSegmentCount.rawValue) public var defaultSegmentCount: Int = 8
    @AppStorage(Key.speedLimit.rawValue) public var speedLimit: Int = 0
    @AppStorage(Key.autoStartDownloads.rawValue) public var autoStartDownloads: Bool = true
    /// Whenever a download is captured from the browser (extension button,
    /// context menu, or intercepted native download) or handed off via the
    /// convoy:// URL scheme, bring Convoy's window to the
    /// front so the capture is visible immediately instead of silently
    /// landing in a background window. On by default — that's the behavior
    /// the app already had for YouTube captures specifically, before this
    /// setting existed to also cover it and extend it to every capture path.
    /// Turning it off keeps captures silent (just the flying-file animation
    /// and the new row appearing) for anyone who finds window-stealing
    /// disruptive, e.g. while working in another app.
    @AppStorage(Key.bringWindowToFrontOnCapture.rawValue) public var bringWindowToFrontOnCapture: Bool = true
    /// Whether a download captured from the browser is shown to the person
    /// first — name, size, destination — and only becomes a row in the list
    /// once they confirm. Off restores the original behaviour: the capture
    /// joins the list immediately (and starts, if automatic start is on).
    ///
    /// Applies to captures arriving over IPC (extension button, context menu,
    /// intercepted browser download, stream capture). Not to the YouTube
    /// hand-off or the manual Add Downloads window, which are already dialogs.
    /// On by default: seeing what is about to be added is the point of the
    /// feature, and the dialog's own "Don't ask again" turns it off.
    @AppStorage(Key.confirmCapturedDownloads.rawValue) public var confirmCapturedDownloads: Bool = true
    @AppStorage(Key.showNotifications.rawValue) public var showNotifications: Bool = true
    @AppStorage(Key.playCompletionSound.rawValue) public var playCompletionSound: Bool = true
    /// When on, Convoy lives only in the menu bar — no Dock icon and not shown in the ⌘+Tab app switcher.
    @AppStorage(Key.hideDockIcon.rawValue) public var hideDockIcon: Bool = false
    /// Keeps the Mac from sleeping on its own while a download is transferring
    /// (see `SleepPreventionService`). It doesn't stop a closed lid, the Apple
    /// menu or a low battery from sleeping the Mac, and the display can still
    /// sleep and lock.
    ///
    /// On by default: a Mac that idles to sleep mid-download interrupts the
    /// transfer, which is exactly what nobody who started it wants. It has no
    /// effect when nothing is downloading, because the Mac is only held awake
    /// while something is transferring and sleeps as usual the rest of the time.
    @AppStorage(Key.preventSleepWhileDownloading.rawValue) public var preventSleepWhileDownloading: Bool = true
    /// How much has to pile up before the main window mentions it.
    @AppStorage(Key.temporaryFilesNoticeThresholdGB.rawValue) public var temporaryFilesNoticeThresholdGB: Double =
        TemporaryStorageNotice.defaultThresholdGB
    @AppStorage(Key.theme.rawValue) public var theme: AppTheme = .system
    /// BCP-47 preference used only when a DASH manifest offers more than one
    /// audio track. An empty value leaves the manifest's own default intact.
    @AppStorage(Key.preferredAudioLanguage.rawValue) public var preferredAudioLanguage: String = ""

    /// Opt-in: pass `--cookies-from-browser` to yt-dlp so it downloads using
    /// your logged-in YouTube session.
    ///
    /// Off by default deliberately. It materially improves what YouTube will
    /// serve — a signed-out session is increasingly refused outright, returning
    /// either no usable formats or a URL authorized for only a fraction of the
    /// stream — but it also means reading the browser's cookie store, which
    /// macOS may prompt for Keychain access to do. That's the user's call to
    /// make explicitly, not something to switch on for them.
    @AppStorage(Key.youtubeUseBrowserCookies.rawValue) public var youtubeUseBrowserCookies: Bool = false
    @AppStorage(Key.youtubeCookieBrowser.rawValue) public var youtubeCookieBrowser: String = "safari"

    /// Whether an app update that names newer helpers may fetch them by
    /// itself.
    ///
    /// On by default, because yt-dlp breaking when YouTube changes is the
    /// single most common way a downloader stops working, and a helper the
    /// user never updates is one that eventually fails. Only ever acts for
    /// someone who already installed helpers -- it is maintenance of a choice
    /// already made, not a new one -- and `HelperAutoUpdate` additionally
    /// skips metered and Low Data Mode connections, since yt-dlp alone is
    /// over 50 MB.
    @AppStorage(Key.keepHelpersUpToDate.rawValue) public var keepHelpersUpToDate: Bool = true

    /// Whether finished downloads are filed into folders by type or site. Off
    /// by default: turning it on changes where every future download lands,
    /// so that has to be the person's decision.
    @AppStorage(Key.downloadCategoriesEnabled.rawValue) public var downloadCategoriesEnabled: Bool = false
    /// The categories, as JSON. @AppStorage holds only simple values, so the
    /// list is encoded into one string; use `downloadCategories` instead of
    /// reading this.
    @AppStorage(Key.downloadCategories.rawValue) private var downloadCategoriesJSON: String = ""

    // MARK: - Torrents

    /// Seeding behavior after a torrent finishes downloading. Shared between
    /// `AppSettings` and `TorrentSettingsView` so picker tags can never drift
    /// from the values read here.
    public enum SeedingPolicyMode: String, CaseIterable, Identifiable, Sendable {
        case stopAtCompletion = "stopAtCompletion"
        case untilRatio = "untilRatio"
        case untilDuration = "untilDuration"

        public var id: String { rawValue }

        /// Accepts both the canonical raw values and legacy `"ratio"` / `"duration"`
        /// tags written by earlier builds.
        public init(storedRawValue: String) {
            switch storedRawValue {
            case "untilRatio", "ratio":
                self = .untilRatio
            case "untilDuration", "duration":
                self = .untilDuration
            default:
                self = .stopAtCompletion
            }
        }
    }

    /// How long to seed after a torrent finishes. Prefer `seedingPolicyMode`.
    @AppStorage(Key.torrentSeedingPolicy.rawValue) public var torrentSeedingPolicyRaw: String = SeedingPolicyMode.stopAtCompletion.rawValue
    @AppStorage(Key.torrentSeedRatioLimit.rawValue) public var torrentSeedRatioLimit: Double = 1.0
    @AppStorage(Key.torrentSeedDurationMinutes.rawValue) public var torrentSeedDurationMinutes: Int = 60
    /// Upload speed limit in KB/s (0 = unlimited). Applied on helper launch.
    @AppStorage(Key.torrentUploadLimitKBps.rawValue) public var torrentUploadLimitKBps: Int = 0
    /// Peer listening port: `0` (default) picks a random free port each time
    /// the helper launches; a value in `TorrentHelperConfig.listenPortRange`
    /// pins that fixed port for router or VPN port forwarding.
    @AppStorage(Key.torrentListenPort.rawValue) public var torrentListenPort: Int = 0
    @AppStorage(Key.torrentEnableUPnP.rawValue) public var torrentEnableUPnP: Bool = false
    @AppStorage(Key.torrentEnableLSD.rawValue) public var torrentEnableLSD: Bool = false
    @AppStorage(Key.torrentPersistDHT.rawValue) public var torrentPersistDHT: Bool = false

    public var seedingPolicyMode: SeedingPolicyMode {
        get { SeedingPolicyMode(storedRawValue: torrentSeedingPolicyRaw) }
        set {
            objectWillChange.send()
            torrentSeedingPolicyRaw = newValue.rawValue
        }
    }

    public var seedingPolicy: SeedingPolicy {
        switch seedingPolicyMode {
        case .untilRatio:
            return .untilRatio(max(0.25, torrentSeedRatioLimit))
        case .untilDuration:
            return .untilDuration(TimeInterval(max(15, torrentSeedDurationMinutes) * 60))
        case .stopAtCompletion:
            return .stopAtCompletion
        }
    }

    /// The person's categories in priority order (first match wins).
    ///
    /// Before anything has been saved this is the original set, so a fresh
    /// install shows real categories (with routing still switched off) and
    /// "Reset to Defaults" has something to return to. Once the person has
    /// edited the list, it is exactly what they left, even if that is empty.
    /// See `CategoryStorage` for the three cases.
    public var downloadCategories: [DownloadCategory] {
        get {
            CategoryStorage.load(json: downloadCategoriesJSON, downloadsFolder: downloadDirectory)
        }
        set {
            guard let json = CategoryStorage.encode(newValue) else { return }
            objectWillChange.send()
            downloadCategoriesJSON = json
        }
    }

    /// Puts the original categories back, replacing whatever is there now.
    /// Callers must confirm with the person first: this discards any category
    /// they added or changed. It deliberately leaves the on/off switch alone,
    /// since resetting the list is not a decision about whether to sort
    /// downloads at all.
    public func resetCategoriesToDefaults() {
        downloadCategories = DownloadCategory.suggestedCategories(in: downloadDirectory)
    }

    /// Browsers yt-dlp can read cookies from, limited to those that ship on or
    /// are common on macOS. Values are exactly the keywords yt-dlp's
    /// `--cookies-from-browser` accepts.
    public static let supportedCookieBrowsers = ["safari", "chrome", "brave", "edge", "firefox", "vivaldi", "opera", "chromium"]
    
    public enum AppTheme: String, CaseIterable, Identifiable {
        case light = "Light"
        case dark = "Dark"
        case system = "System"
        
        public var id: String { rawValue }
        public var colorScheme: ColorScheme? {
            switch self {
            case .light: return .light
            case .dark: return .dark
            case .system: return nil
            }
        }
    }
    
    private init() {
        fillDerivedDefaults()
    }

    /// Puts every setting back to its default. Downloads, helpers and window
    /// state aren't settings and are left alone.
    public func restoreDefaults() {
        objectWillChange.send()
        for key in Key.allCases {
            UserDefaults.standard.removeObject(forKey: key.rawValue)
        }
        fillDerivedDefaults()
    }

    /// Defaults that depend on the Mac rather than being constants.
    private func fillDerivedDefaults() {
        if downloadDirectory.isEmpty {
            downloadDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? ""
        }
    }
}
