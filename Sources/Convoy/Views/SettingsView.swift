import SwiftUI
import DownloadEngine

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @AppStorage("settingsSelectedSection") private var selectedSectionName = SettingsSection.general.rawValue

    var body: some View {
        TabView(selection: Binding(
            get: { SettingsSection(rawValue: selectedSectionName) ?? .general },
            set: { selectedSectionName = $0.rawValue }
        )) {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape.fill") }
                .tag(SettingsSection.general)

            DownloadSettingsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle.fill") }
                .tag(SettingsSection.downloads)

            BrowserIntegrationView()
                .tabItem { Label("Browser", systemImage: "globe") }
                .tag(SettingsSection.browser)

            YouTubeSettingsView()
                .tabItem { Label("YouTube", systemImage: "play.rectangle.fill") }
                .tag(SettingsSection.youtube)

            TorrentSettingsView()
                .tabItem { Label("Torrents", systemImage: TorrentStyle.symbol) }
                .tag(SettingsSection.torrents)

            AdvancedSettingsView()
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver.fill") }
                .tag(SettingsSection.advanced)
        }
        // No .tabViewStyle needed here — hosting this TabView inside the
        // app's `Settings { }` scene (see ConvoyApp.swift) already
        // makes AppKit render it as a native preference-pane toolbar, the
        // same mechanism Safari/Mail/Xcode use. Letting it size and space
        // the icon+label items itself (rather than the old fixed-width
        // Label wrapper) is what actually reads as "native" — AppKit's own
        // toolbar layout already centers and spaces these correctly.
        .frame(width: 640, height: 400)
        .preferredColorScheme(settings.theme.colorScheme)
        .background(WindowAccessor { window in
            SettingsWindowTracker.shared.register(window)
        })
        // A click on anything but a text field leaves the field being edited
        // focused, so a typed value would sit uncommitted. Letting go of focus
        // commits it. Covers every tab, not just one.
        .background(ClickMonitor { $0.window?.releaseTextFocus() })
        .onAppear {
            SettingsWindowTracker.shared.bringToFront()
        }
        .onChange(of: settings.hideDockIcon) { _, hide in
            DockIconPolicy.settingChanged(hidden: hide)
        }
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general
    case downloads
    case browser
    case youtube
    case torrents
    case advanced

    var id: String { rawValue }
}

struct GeneralSettingsView: View {
    @EnvironmentObject var settings: AppSettings

    private struct LanguageChoice: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    private let audioLanguages = [
        LanguageChoice(code: "", name: "Original"),
        LanguageChoice(code: "en", name: "English"),
        LanguageChoice(code: "es", name: "Spanish"),
        LanguageChoice(code: "fr", name: "French"),
        LanguageChoice(code: "de", name: "German"),
        LanguageChoice(code: "hi", name: "Hindi"),
        LanguageChoice(code: "it", name: "Italian"),
        LanguageChoice(code: "ja", name: "Japanese"),
        LanguageChoice(code: "ko", name: "Korean"),
        LanguageChoice(code: "pt", name: "Portuguese"),
        LanguageChoice(code: "zh", name: "Chinese")
    ]

    var body: some View {
        Form {
            UpdatesSection()

            Section {
                Picker("Appearance", selection: $settings.theme) {
                    ForEach(AppSettings.AppTheme.allCases) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Appearance")
            } footer: {
                Text("Choose whether Convoy follows the system appearance or stays light or dark.")
            }

            Section {
                Toggle("Hide Dock icon", isOn: $settings.hideDockIcon)
            } header: {
                Text("Menu Bar")
            } footer: {
                Text("When on, Convoy lives only in the menu bar — no Dock icon and not shown in the ⌘+Tab app switcher. The icon shows while Convoy's window is open.")
            }

            Section {
                Toggle("Show dialog when download is captured", isOn: $settings.confirmCapturedDownloads)
                Toggle("Start downloads automatically", isOn: $settings.autoStartDownloads)
                Toggle("Bring Convoy to the front when a download is captured", isOn: $settings.bringWindowToFrontOnCapture)
                    .disabled(settings.confirmCapturedDownloads)
            } header: {
                Text("Downloads")
            } footer: {
                Text("Dialog shows the file's name, size and destination before a captured download is added.")
            }

            Section {
                Toggle("Keep Mac awake while downloading", isOn: $settings.preventSleepWhileDownloading)
            } header: {
                Text("Sleep")
            } footer: {
                Text("Keeps your Mac from sleeping on its own while a download is running. The display can still turn off, and closing the lid, choosing Sleep, or a low battery still puts your Mac to sleep.")
            }

            Section {
                Toggle("Download notifications", isOn: $settings.showNotifications)
                Toggle("Completion sound", isOn: $settings.playCompletionSound)
                    .disabled(!settings.showNotifications)
            } header: {
                Text("Notifications")
            } footer: {
                Text("Plays whatever sound and respects whatever Focus settings you've chosen for notifications on your Mac.")
            }

            Section {
                Picker("Preferred audio language", selection: $settings.preferredAudioLanguage) {
                    ForEach(audioLanguages) { language in
                        Text(language.name).tag(language.code)
                    }
                }
            } header: {
                Text("Audio language")
            } footer: {
                Text("Used when a video has dubbed audio or several audio tracks, otherwise the original. YouTube downloads can override it per download.")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

struct DownloadSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        Form {
            Section {
                NumericSettingRow(
                    title: "Concurrent downloads",
                    detail: "How many downloads run at once. The rest wait in the queue.",
                    value: $settings.maxConcurrentDownloads,
                    range: 1...10
                )

                NumericSettingRow(
                    title: "Segments per download",
                    detail: "How many parts each file is split into. More can be faster.",
                    value: $settings.defaultSegmentCount,
                    range: 1...16
                )
            } header: {
                Text("Download Settings")
            } footer: {
                Text("The limit applies immediately; segments apply to new downloads only.")
            }

            DownloadLocationSection()

            // Follows the location directly: the original save-in-folders rules
            // are subfolders of it.
            SaveInFoldersSections()
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

/// Where downloads are saved by default. The save-in-folders rules that
/// follow it hang off this folder: the original ones are subfolders of it.
private struct DownloadLocationSection: View {
    @EnvironmentObject var settings: AppSettings
    /// Re-checked on appear and right after choosing a new folder — a plain
    /// computed property here would also re-run FileManager on every
    /// unrelated redraw (every keystroke in another field, etc.), which
    /// isn't worth it for something that only ever changes from user action
    /// or external deletion. Note this deliberately does *not* re-check
    /// live while Settings just sits open in the background — if you delete
    /// the folder in Finder while Settings happens to be open, this won't
    /// notice until the next appear/change. Acceptable: the check that
    /// actually matters (DownloadTask.start()) always runs fresh at
    /// download time regardless of what this shows.
    @State private var folderExists = true

    var body: some View {
        Section {
            LabeledContent("Default folder") {
                HStack(spacing: 10) {
                    if !folderExists {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("This folder can't be found")
                    }
                    Text(settings.downloadDirectory)
                        .foregroundStyle(folderExists ? .secondary : Color.orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Choose…") { selectDirectory() }
                        // Not in the footer, which should say what the setting is.
                        // This is the one catch worth knowing before changing it.
                        .help("The original save-in-folders rules follow this folder. Rules you have changed keep the folder they were given.")
                }
            }
            .onAppear { checkFolderExists() }
            .onChange(of: settings.downloadDirectory) { checkFolderExists() }
        } header: {
            Text("Download Location")
        } footer: {
            if folderExists {
                Text("Where new downloads are saved. Downloads already in progress keep their folder.")
            } else {
                Text("This folder can't be found. Choose another, or new downloads will pause and ask.")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func checkFolderExists() {
        folderExists = FileManager.default.fileExists(atPath: settings.downloadDirectory)
    }

    private func selectDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            settings.downloadDirectory = url.path
        }
    }
}

struct NumericSettingRow: View {
    let title: String
    var detail: String? = nil
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var unit: String? = nil
    var input: Input = .stepper

    /// How the value is edited.
    enum Input {
        /// A value chip beside a stepper. Suits small ranges.
        case stepper
        /// A typed field of fixed width, so rows line up whatever they hold.
        /// Typed values are clamped to `range`, and digits are never grouped,
        /// so a port reads 6881 rather than 6,881.
        case field
    }

    /// `value` held inside `range`.
    static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private var formattedValue: String {
        if let unit { return "\(value) \(unit)" }
        return "\(value)"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            control
        }
        .padding(.vertical, detail == nil ? 2 : 8)
    }

    @ViewBuilder
    private var control: some View {
        switch input {
        case .stepper:
            HStack(spacing: 8) {
                Text(formattedValue)
                    .font(.body.monospacedDigit())
                    .frame(minWidth: unit == nil ? 34 : 56)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel(title)
                    .accessibilityValue(formattedValue)

                Stepper("Adjust \(title)", value: $value, in: range, step: step)
                    .labelsHidden()
                    .controlSize(.small)
            }
        case .field:
            TextField(
                title,
                value: Binding(
                    get: { value },
                    set: { value = Self.clamped($0, to: range) }
                ),
                format: .number.grouping(.never)
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 80)
            .multilineTextAlignment(.trailing)
        }
    }
}

struct AdvancedSettingsView: View {
    var body: some View {
        Form {
            Section {
                TemporaryFilesRow()
                TemporaryFilesThresholdRow()
            } header: {
                Text("Storage")
            } footer: {
                Text("Leftovers from a crash or a force-quit, not belonging to any download in your list. Doesn't affect the files used by unfinished downloads.")
            }

            Section {
                RestoreDefaultsRow()
            } header: {
                Text("Maintenance")
            } footer: {
                Text("Puts every setting back to how it was when you installed the app. Downloads aren't affected.")
            }

        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

private struct UpdatesSection: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updater.automaticallyChecksForUpdates },
                set: { updater.automaticallyChecksForUpdates = $0 }
            ))
            Toggle("Install updates automatically", isOn: Binding(
                get: { updater.automaticallyDownloadsUpdates },
                set: { updater.automaticallyDownloadsUpdates = $0 }
            ))
            .disabled(!updater.allowsAutomaticUpdates)
            LabeledContent("Check now") {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        } header: {
            Text("Updates")
        } footer: {
            if updater.automaticallyDownloadsUpdates {
                Text("Convoy checks when it opens and every few hours, and installs new versions on its own.")
            } else {
                Text("Convoy checks when it opens and every few hours, and asks before installing anything.")
            }
        }
    }
}

/// How much has to accumulate before the main window says so at launch.
///
/// Runs over the index because the stops double (1, 2, 4, 8). No `step:`:
/// a stepped slider draws ticks and AppKit's flat tick-mark style with it,
/// so the binding snaps to whole stops instead.
private struct TemporaryFilesThresholdRow: View {
    @ObservedObject private var settings = AppSettings.shared

    private var choices: [Double] { TemporaryStorageNotice.thresholdChoicesGB }

    var body: some View {
        LabeledContent("Alert when temp files occupy more than") {
            VStack(alignment: .leading, spacing: 3) {
                Slider(value: selectedIndex, in: 0...Double(choices.count - 1))

                HStack(spacing: 0) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { position, gb in
                        Text("\(Int(gb)) GB")
                        if position < choices.count - 1 { Spacer(minLength: 0) }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(width: 220)
        }
    }

    /// Reads through `nearestChoiceGB`, so a value stored by an earlier build
    /// (3.5 GB, say) lands on a real stop instead of between two.
    private var selectedIndex: Binding<Double> {
        Binding(
            get: {
                let snapped = TemporaryStorageNotice.nearestChoiceGB(
                    to: settings.temporaryFilesNoticeThresholdGB
                )
                return Double(choices.firstIndex(of: snapped) ?? 0)
            },
            set: { settings.temporaryFilesNoticeThresholdGB = choices[Int($0.rounded())] }
        )
    }
}

/// Settings → Advanced → Storage.
///
/// Shows only what no download can claim, and clears only that. Files
/// belonging to a download that still exists are not "temporary files" from
/// anyone's point of view — they are that download's progress, and a paused
/// download resumes from exactly those bytes. They are never counted here and
/// never offered, so this control cannot destroy resumable progress however it
/// is pressed. That is why there is no confirmation: with nothing at stake
/// there is nothing to ask.
///
/// The only thing that clears orphans. Nothing sweeps automatically, so what a
/// crashed run stranded sits here until this is pressed; past a threshold the
/// main window says so (`TemporaryStorageNotice`) rather than waiting to be
/// found. The row stays visible at zero so it reads as a status rather than
/// appearing only when something is wrong.
private struct TemporaryFilesRow: View {
    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var isClearing = false

    var body: some View {
        LabeledContent("Temporary files") {
            HStack(spacing: 10) {
                Text(sizeText)
                    .font(.callout)
                    .foregroundStyle(downloadManager.orphanedTemporaryBytes > 0 ? .primary : .secondary)

                // Always present, disabled when there is nothing to act on,
                // rather than appearing and vanishing. A control that comes
                // and goes moves the row around it and needs a message to
                // explain its absence.
                Button("Clear") {
                    Task { await clear() }
                }
                .disabled(isClearing || downloadManager.orphanedTemporaryBytes == 0)
            }
        }
        // Fires when Settings opens, when the Advanced tab is switched to, and
        // when the window is reopened — not when it merely regains focus.
        // Shows the last figure until the walk finishes, so nothing flickers.
        .task { await downloadManager.refreshOrphanedTemporaryBytes() }
    }

    private var sizeText: String {
        let bytes = downloadManager.orphanedTemporaryBytes
        // GB or MB only, and MB alone at zero so nothing reads "0 GB".
        return ByteFormat.size(bytes, in: bytes == 0 ? .mb : [.gb, .mb])
    }

    private func clear() async {
        isClearing = true
        // The re-read inside this is the feedback: whatever was freed stops
        // being counted, so the number falls to nothing and the button goes
        // quiet. Nothing has to be remembered about what just happened.
        await downloadManager.clearOrphanedTemporaryFiles()
        isClearing = false
    }
}

private struct RestoreDefaultsRow: View {
    @State private var isConfirming = false

    var body: some View {
        LabeledContent("Settings") {
            Button("Restore Defaults…") { isConfirming = true }
        }
        .alert("Restore all settings to their defaults?", isPresented: $isConfirming) {
            Button("Restore Defaults", role: .destructive) {
                AppSettings.shared.restoreDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your downloads, their files and the download list stay as they are.")
        }
    }
}
