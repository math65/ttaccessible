//
//  AppDelegate.swift
//  ttaccessible
//
//  Created by Mathieu Martin on 17/03/2026.
//

import AppKit
import Combine
import UserNotifications
import UniformTypeIdentifiers
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private struct PendingUnsavedServerConfiguration {
        var record: SavedServerRecord
        var password: String
        var initialChannelPassword: String
        var clientPrivateKeyPEM = ""
    }

    private struct ParsedTTLink {
        var host: String
        var tcpPort: Int
        var udpPort: Int
        var encrypted: Bool
        var username: String
        var password: String
        var channel: String
        var channelPassword: String
    }

    private enum TeamTalkImportSource {
        case configurationFile
        case ttFile
        case ttLink
    }

    private enum ServerExportDestination {
        case ttFile
        case ttLink
    }

    private enum ServerListExportMode {
        case singleFile
        case filePerServer
        case htmlLinks
    }

    private struct ServerExportChannelContext {
        var name: String
        var path: String
        var password: String
    }

    private struct ServerExportContext {
        var record: SavedServerRecord
        var password: String
        var channelPassword: String
        var currentChannel: ServerExportChannelContext?
    }

    private let store = SavedServerStore()
    private let passwordStore = ServerPasswordStore()
    private let preferencesStore = AppPreferencesStore()
    private let ttFileService = TTFileService()
    private let voiceOverAppleScriptAnnouncementService = VoiceOverAppleScriptAnnouncementService()
    private let macOSTextToSpeechAnnouncementService = MacOSTextToSpeechAnnouncementService()
    private let menuState = SavedServersMenuState.shared
    private let audioDeviceChangeMonitor = AudioDeviceChangeMonitor()
    private lazy var connectionController = TeamTalkConnectionController(preferencesStore: preferencesStore, passwordStore: passwordStore)
    private lazy var advancedMicrophoneSettingsStore = AdvancedMicrophoneSettingsStore(
        preferencesStore: preferencesStore,
        connectionController: connectionController
    )
    private var savedServersWindowController: SavedServersWindowController?
    private var privateMessagesWindowController: PrivateMessagesWindowController?
    private var channelFilesWindowController: ChannelFilesWindowController?
    private var statsWindowController: NSWindowController?
    private weak var statsViewController: StatsViewController?
    private var preferencesWindowController: PreferencesWindowController?
    private var feedbackWindowController: FeedbackWindowController?
    private let announcementService = AnnouncementService()
    private var userAccountsWindowController: NSWindowController?
    private var bannedUsersWindowController: NSWindowController?
    private var userInfoWindowController: UserInfoWindowController?
    private var connectedUsersWindowController: ConnectedUsersWindowController?
    var profilesWindowController: ProfilesWindowController?
    private weak var savedServersViewController: SavedServersViewController?
    private weak var connectedServerViewController: ConnectedServerViewController?
    private weak var privateMessagesViewController: PrivateMessagesViewController?
    private weak var channelFilesViewController: ChannelFilesViewController?
    private weak var userAccountsViewController: UserAccountsViewController?
    private weak var bannedUsersViewController: BannedUsersViewController?
    private weak var userInfoViewController: UserInfoViewController?
    private weak var connectedUsersViewController: ConnectedUsersViewController?
    weak var profilesViewController: ProfilesViewController?
    private var hasFinishedLaunching = false
    private var pendingTTFileURLs: [URL] = []
    private var userInfoUserID: Int32?
    private var lastObservedSessionHistory: [SessionHistoryEntry] = []
    private var recordingAccessedFolder: URL?
    private var activeRecordingMode: Int = 0
    private var recordingStopKeyMonitor: Any?
    private var microphoneMenuKeyMonitor: Any?
    private var lastObservedChannelID: Int32 = 0
    private var pendingUnsavedServerConfiguration: PendingUnsavedServerConfiguration?

    private var deviceChangeObserver: Any?
    private var hasLoggedAppMenuLayout = false

    private lazy var updaterController: SPUStandardUpdaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: self,
        userDriverDelegate: nil
    )
    private var updaterAutoCheckCancellable: AnyCancellable?
    private var nicknameCancellable: AnyCancellable?
    private var userMenuVisibilityCancellable: AnyCancellable?
    private var hotkeyPrefsCancellable: AnyCancellable?
    private var userNameDisplayStyleCancellable: AnyCancellable?
    private var channelSortModeCancellable: AnyCancellable?
    private let pushToTalkMonitor = HotkeyMonitor()
    private let muteHotkeyMonitor = HotkeyMonitor()

    func applicationWillFinishLaunching(_ notification: Notification) {
        // First, before the SDK and the audio engines start their threads (see there).
        EmbeddedPython.prepareEnvironment()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProfileInstanceLock.acquire(for: ProfileContext.current)
        AudioLogger.clear()
        let sdkVersion = String(cString: TT_GetVersion())
        AudioLogger.log("App launched — TeamTalk SDK %@ — profile %@", sdkVersion, ProfileContext.current.slug)
        // Start Sparkle before the rest of the launch work so the update check isn't
        // held back by window setup, auto-connect or the SDK prewarm.
        syncSparkleAutoCheckPreference()
        checkForUpdatesAtLaunch()
        #if DEBUG
        _ = AudioPCMResamplerSelfTest.runAll()
        #endif
        connectionController.delegate = self
        connectionController.audioDeviceChangeMonitor = audioDeviceChangeMonitor
        UNUserNotificationCenter.current().delegate = self
        audioDeviceChangeMonitor.startListening()

        deviceChangeObserver = NotificationCenter.default.addObserver(
            forName: AudioDeviceChangeMonitor.audioDevicesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let selector = notification.userInfo?[AudioDeviceChangeMonitor.selectorUserInfoKey] as? UInt32 ?? 0
            // Delivered on the main queue (`queue: .main`).
            MainActor.assumeIsolated {
                self?.connectionController.handleDebouncedAudioHardwareChange(selector: selector)
            }
        }
        requestNotificationPermission()
        promptInitialLanguageIfNeeded()
        showSavedServersWindow()
        connectToLastServerOnLaunchIfEnabled()
        DispatchQueue.main.async { [weak self] in
            self?.preloadPreferencesWindow()
        }
        hasFinishedLaunching = true
        // Create the first TeamTalk instance in the background now. TT_InitTeamTalkPoll
        // enumerates all CoreAudio devices (~12 s on a large rig); prewarming it here
        // keeps that cost off the connect path so connecting is fast.
        connectionController.prewarmConnection()
        handleLaunchTTFilesIfNeeded()
        processPendingTTFileURLsIfPossible()
        syncNicknamePreference()
        // yt-dlp (Stream URL's web pages) keeps itself current, apart from app updates.
        YtDlpUpdater.shared.scheduleLaunchCheck()
        configurePushToTalkObservers()
        installRecordingStopKeyMonitor()
        installMicrophoneMenuKeyMonitor()
        configureUserMenuVisibility()
        // Slight delay so the announcement alert never races the main window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.announcementService.checkAtLaunch()
        }
    }

    /// Flush any pending debounced writes of the live preference / saved-server
    /// stores to the current profile's UserDefaults suite. Called before
    /// duplicating the current profile so the copy captures the latest edits.
    func flushPersistableStores() {
        store.flushPendingChanges()
        preferencesStore.flushPendingChanges()
    }

    /// The User command menu is declared unconditionally — macOS 12's
    /// CommandsBuilder cannot express a conditional menu, and the Optional
    /// Commands conformance an availability split would need doesn't exist at
    /// runtime before macOS 13. Its menu-bar visibility is managed here at the
    /// AppKit layer instead: hidden unless connected, the same behavior the
    /// SwiftUI-level `if` used to provide. Re-applied (idempotently) after any
    /// menuState change, since SwiftUI may rebuild the main menu then.
    private func configureUserMenuVisibility() {
        userMenuVisibilityCancellable = menuState.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.applyUserMenuVisibility()
                // A rebuild restores whatever SwiftUI would have produced on its
                // own, so the repairs have to be re-applied alongside the
                // visibility — otherwise connecting once would take Quit away
                // again on the systems that need it.
                self?.repairMainMenuIfNeeded()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self?.applyUserMenuVisibility()
                    self?.repairMainMenuIfNeeded()
                }
            }
        // SwiftUI installs the main menu after launch finishes — apply once
        // now and again after it has settled.
        applyUserMenuVisibility()
        repairMainMenuIfNeeded()
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.applyUserMenuVisibility()
                self?.repairMainMenuIfNeeded()
            }
        }
        // Photographed well after the passes above, so the picture is of the
        // menu the user actually gets rather than one still being assembled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.logAppMenuLayoutOnce()
        }
    }

    /// Records what the app menu actually holds, once per launch — the only
    /// report we get from the systems this app can't be run on. A tester's
    /// audio.log then says whether Quit is there, instead of us inferring it
    /// from what they thought to list.
    private func logAppMenuLayoutOnce() {
        guard hasLoggedAppMenuLayout == false,
              let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
        hasLoggedAppMenuLayout = true
        let titles = appMenu.items.map { $0.isSeparatorItem ? "—" : $0.title }
        AudioLogger.log("app menu: %@", titles.joined(separator: " | "))
    }

    /// Repairs what SwiftUI's menu leaves in an unusable state on older systems.
    ///
    /// This app declares only a `Settings` scene — every window is AppKit — and
    /// on macOS 12 that combination costs the app menu its Quit item: a tester
    /// on a 2014 Mac mini could only leave the app through the Dock or a force
    /// quit. The same system keeps an empty File menu that
    /// `CommandGroup(replacing: .newItem) {}` removes on current macOS.
    ///
    /// Quit is declared in SwiftUI at `.appTermination`, which is where the fix
    /// belongs — in the menu's own construction. This stays as the safety net
    /// for a system that doesn't honor that placement either, and it can only
    /// ever be a net: repairing a built menu is timing-dependent, since any
    /// rebuild restores SwiftUI's version, which is why it is re-applied on
    /// every menuState change. Hooking the menu itself was tried and dropped —
    /// `NSMenu.didBeginTrackingNotification` never arrives here, and the app
    /// menu already has a delegate of SwiftUI's own that must not be displaced.
    /// Both checks are no-ops when the menu is already right — the case on
    /// macOS 13+, where this must stay invisible.
    private func repairMainMenuIfNeeded() {
        guard let mainMenu = NSApp.mainMenu, let appMenu = mainMenu.items.first?.submenu else { return }

        // Matched on the key equivalent as well as the action: the SwiftUI-declared
        // Quit carries a closure, not `terminate(_:)`, and would otherwise be
        // missed here — adding a second Quit next to the one already there.
        let hasQuitItem = appMenu.items.contains { item in
            item.action == #selector(NSApplication.terminate(_:))
                || (item.keyEquivalent == "q" && item.keyEquivalentModifierMask == .command)
        }
        if hasQuitItem == false {
            AudioLogger.log("app menu: no Quit item — adding one")
            appMenu.addItem(.separator())
            // Named from the app menu's own title, which AppKit fills with the
            // display name — and localized through L10n, so the wording follows
            // the app's language preference like the Help menu does.
            let quitItem = NSMenuItem(
                title: L10n.format("app.menu.quit", mainMenu.items[0].title),
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
            quitItem.target = NSApp
            appMenu.addItem(quitItem)
        }

        // The SwiftUI-declared Services submenu renders as a plain NSMenu that
        // nothing has claimed. Claiming it is what makes the system fill it in,
        // and a menu rebuild hands us a NEW unclaimed one — so re-wire on every
        // pass, not just once.
        if let servicesItem = appMenu.items.first(where: {
            $0.submenu != nil && $0.title == L10n.text("app.menu.services")
        }), let submenu = servicesItem.submenu, NSApp.servicesMenu !== submenu {
            NSApp.servicesMenu = submenu
        }

        repairAppMenuStandardItemsIfNeeded(appMenu: appMenu, appName: mainMenu.items[0].title)

        // Only the menus this app never declares are candidates: our own
        // command menus can legitimately be empty for a while (the User menu is
        // built empty and hidden until connected), and dropping one would take
        // it away for good.
        let ownMenuTitles: Set<String> = [
            L10n.text("savedServers.menu.title"),
            L10n.text("user.menu.title"),
            L10n.text("shortcuts.menu.title"),
        ]
        for item in mainMenu.items.dropFirst() where item.submenu?.items.isEmpty == true {
            guard ownMenuTitles.contains(item.title) == false else { continue }
            mainMenu.removeItem(item)
        }

        // Last, so an empty Edit menu left behind by SwiftUI is dropped by the
        // sweep above before this puts a working one in its place.
        installEditMenuIfNeeded(mainMenu: mainMenu)
    }

    /// The rest of what macOS 12 leaves out of the app menu: Services, Hide,
    /// Hide Others, Show All. Same cause as the missing Quit — an app whose
    /// only Scene is `Settings` gets a stub app menu there — and the same
    /// no-op on macOS 13+, where AppKit fills them in itself.
    private func repairAppMenuStandardItemsIfNeeded(appMenu: NSMenu, appName: String) {
        let hideSelector = #selector(NSApplication.hide(_:))
        guard appMenu.items.contains(where: { $0.action == hideSelector }) == false else { return }
        AudioLogger.log("app menu: no Hide item — adding the standard block")

        // Before the separator that precedes Quit, which is where AppKit puts
        // this block; appended if Quit somehow isn't there to anchor them.
        var insertion = appMenu.items.count
        if let quitIndex = appMenu.items.firstIndex(where: {
            $0.action == #selector(NSApplication.terminate(_:))
                || ($0.keyEquivalent == "q" && $0.keyEquivalentModifierMask == .command)
        }) {
            insertion = quitIndex
            if insertion > 0, appMenu.items[insertion - 1].isSeparatorItem {
                insertion -= 1
            }
        }

        let servicesItem = NSMenuItem(title: L10n.text("app.menu.services"), action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: L10n.text("app.menu.services"))
        servicesItem.submenu = servicesMenu
        // Handing it to NSApp is what makes the system populate it; an
        // unclaimed submenu would stay empty forever.
        NSApp.servicesMenu = servicesMenu

        let hideItem = NSMenuItem(title: L10n.format("app.menu.hide", appName),
                                  action: hideSelector, keyEquivalent: "h")
        hideItem.target = NSApp

        let hideOthersItem = NSMenuItem(title: L10n.text("app.menu.hideOthers"),
                                        action: #selector(NSApplication.hideOtherApplications(_:)),
                                        keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        hideOthersItem.target = NSApp

        let showAllItem = NSMenuItem(title: L10n.text("app.menu.showAll"),
                                     action: #selector(NSApplication.unhideAllApplications(_:)),
                                     keyEquivalent: "")
        showAllItem.target = NSApp

        for item in [NSMenuItem.separator(), servicesItem, NSMenuItem.separator(),
                     hideItem, hideOthersItem, showAllItem] {
            appMenu.insertItem(item, at: insertion)
            insertion += 1
        }
    }

    /// Builds the Edit menu when the system didn't. macOS 12 costs this app the
    /// whole menu, and with it every editing key equivalent: Command-V does
    /// nothing in a text field unless a menu item claims that shortcut and
    /// forwards it down the responder chain. A tester on a Mac mini could not
    /// paste a stream address into the URL prompt at all.
    ///
    /// Every action is left targetless on purpose — that is what sends it to
    /// whatever is editing, rather than to a fixed object.
    private func installEditMenuIfNeeded(mainMenu: NSMenu) {
        let pasteSelector = #selector(NSText.paste(_:))
        let alreadyThere = mainMenu.items.contains { item in
            item.submenu?.items.contains { $0.action == pasteSelector } == true
        }
        guard alreadyThere == false else { return }
        AudioLogger.log("main menu: no Edit menu — building one")

        let editMenu = NSMenu(title: L10n.text("edit.menu.title"))
        // Undo and Redo take a sender, so they have no @objc counterpart to
        // point #selector at — unlike the five below, which NSText declares.
        editMenu.addItem(withTitle: L10n.text("edit.menu.undo"),
                         action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: L10n.text("edit.menu.redo"),
                                        action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.text("edit.menu.cut"),
                         action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.text("edit.menu.copy"),
                         action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.text("edit.menu.paste"),
                         action: pasteSelector, keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.text("edit.menu.delete"),
                         action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.text("edit.menu.selectAll"),
                         action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let editItem = NSMenuItem(title: L10n.text("edit.menu.title"), action: nil, keyEquivalent: "")
        editItem.submenu = editMenu
        // Right after the app menu, the place every Mac user reaches for it.
        mainMenu.insertItem(editItem, at: min(1, mainMenu.items.count))
    }

    private func applyUserMenuVisibility() {
        let title = L10n.text("user.menu.title")
        guard let item = NSApp.mainMenu?.items.first(where: {
            $0.submenu?.title == title || $0.title == title
        }) else { return }
        item.isHidden = menuState.mode != .connectedServer
        applyMuteMenuShortcut(with: preferencesStore.preferences)
    }

    /// Keeps the User ▸ Microphone item's key equivalent equal to the global
    /// mute binding, so one chord toggles the mic whether or not ttaccessible is
    /// focused — the menu answers it here, the tap answers it everywhere else.
    /// Declared in SwiftUI as ⌘⇧A, which is the right default and stays put
    /// while the hotkey is app-local; a global binding overrides it.
    ///
    /// A chord with no key-equivalent form (a pure-modifier chord) leaves the
    /// item without a shortcut rather than stranding ⌘⇧A on it — the tap then
    /// owns that binding in every focus state, which is the same one-chord
    /// contract by a different route.
    ///
    /// A binding that types (a bare or ⇧-only printable key) is withheld the same
    /// way: an item carrying it would answer the key before a focused chat field
    /// did, toggling the mic mid-sentence. The tap declines it while a field is
    /// focused and answers it otherwise, so the chord still works everywhere it
    /// isn't being typed.
    ///
    /// Takes the preferences rather than reading the store: this also runs from
    /// the `$preferences` sink, where `@Published` fires in willSet and the
    /// stored property still holds the OLD value.
    private func applyMuteMenuShortcut(with preferences: AppPreferences) {
        let title = L10n.text("shortcuts.microphone")
        guard let item = findMainMenuItem(titled: title) else { return }
        guard preferences.muteHotkeyGlobal else {
            item.keyEquivalent = Self.defaultMuteMenuKeyEquivalent.characters
            item.keyEquivalentModifierMask = Self.defaultMuteMenuKeyEquivalent.modifiers
            return
        }
        let binding = preferences.muteHotkeyBinding ?? HotkeyBinding.defaultMuteHotkey()
        if let equivalent = binding.safeMenuKeyEquivalent {
            item.keyEquivalent = equivalent.characters
            item.keyEquivalentModifierMask = equivalent.modifiers
        } else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
        }
    }

    /// ⌘⇧ + whatever key types "a" on the current layout, matching what the
    /// SwiftUI declaration means (key codes are positional; the character is not).
    static var defaultMuteMenuKeyEquivalent: (characters: String, modifiers: NSEvent.ModifierFlags) {
        HotkeyBinding.defaultMuteHotkey().menuKeyEquivalent ?? ("a", [.command, .shift])
    }

    private func findMainMenuItem(titled title: String) -> NSMenuItem? {
        func search(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == title { return item }
                if let submenu = item.submenu, let found = search(submenu) { return found }
            }
            return nil
        }
        guard let mainMenu = NSApp.mainMenu else { return nil }
        return search(mainMenu)
    }

    private func syncNicknamePreference() {
        nicknameCancellable = preferencesStore.$preferences
            .map(\.defaultNickname)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] nickname in
                self?.connectionController.changeNickname(to: nickname) { _ in }
            }
    }

    /// The subset of preferences that affect hotkey monitor configuration, so we
    /// only reconfigure the monitors when one of these actually changes.
    private struct HotkeyPrefsKey: Equatable {
        let mode: AppPreferences.MicrophoneMode
        let key: HotkeyBinding?
        let pushToTalkGlobal: Bool
        let muteHotkeyGlobal: Bool
        let muteHotkeyBinding: HotkeyBinding?

        init(preferences: AppPreferences) {
            mode = preferences.microphoneMode
            key = preferences.pushToTalkKey
            pushToTalkGlobal = preferences.pushToTalkGlobal
            muteHotkeyGlobal = preferences.muteHotkeyGlobal
            muteHotkeyBinding = preferences.muteHotkeyBinding
        }
    }

    private func configurePushToTalkObservers() {
        // Lets the audio insert path treat PTT as inactive when no key is
        // configured — otherwise pushToTalkPressed never flips and the mic
        // stays muted forever in push-to-talk mode.
        pushToTalkMonitor.onPress = { [weak self] in self?.handlePushToTalkPress() }
        pushToTalkMonitor.onRelease = { [weak self] in self?.handlePushToTalkRelease() }
        // A configured hotkey that can't run leaves nothing to see — Preferences
        // says which one, and why.
        pushToTalkMonitor.onUnavailabilityChange = { reason in
            HotkeyStatusStore.shared.setPushToTalk(reason)
        }
        muteHotkeyMonitor.onUnavailabilityChange = { reason in
            HotkeyStatusStore.shared.setMuteHotkey(reason)
        }
        // Mirrors the menu action without restoring/focusing our window, which
        // would steal focus. The tap defers to the menu for a chord the menu
        // carries (⌘⇧A by default), and answers any other binding itself,
        // focused or not. Requires a channel for the same reason the menu item
        // is disabled without one: transmission has no meaning outside a
        // channel, and the SDK path would fail with "not in a channel" and pop
        // an alert over whatever app the user is actually in.
        muteHotkeyMonitor.onPress = { [weak self] in
            guard let self,
                  self.menuState.mode == .connectedServer,
                  self.menuState.isInChannel else { return }
            self.connectedServerViewController?.performToggleMicrophoneShortcut(announceStatus: true)
        }

        // Installs the monitors AND reconfigures them whenever the mode, key, or
        // scope changes: `@Published` replays the current value synchronously on
        // subscription, so this covers the initial setup too. Calling
        // configureHotkeyMonitors() here as well would register the hotkey twice
        // at launch (unregistering and re-registering it in the process).
        // NOTE: @Published fires in willSet, so the sink must use the value the
        // publisher delivers — reading preferencesStore.preferences here would
        // return the OLD value and reconfigure with stale settings.
        hotkeyPrefsCancellable = preferencesStore.$preferences
            .removeDuplicates { HotkeyPrefsKey(preferences: $0) == HotkeyPrefsKey(preferences: $1) }
            .sink { [weak self] prefs in
                self?.configureHotkeyMonitors(with: prefs)
            }

        // Same willSet caveat: act on the delivered value. The controller rebuilds
        // the tree so every name changes on the spot, without a reconnect; the
        // replay at subscription is a no-op (the controller seeded the same value).
        userNameDisplayStyleCancellable = preferencesStore.$preferences
            .map(\.userNameDisplayStyle)
            .removeDuplicates()
            .sink { [weak self] style in
                self?.connectionController.updateUserNameDisplayStyle(style)
            }
        channelSortModeCancellable = preferencesStore.$preferences
            .map(\.channelSortMode)
            .removeDuplicates()
            .sink { [weak self] mode in
                self?.connectionController.updateChannelSortMode(mode)
            }
    }

    /// Installs/updates the PTT and mute hotkey monitors from current prefs.
    /// The PTT monitor is only active in push-to-talk / both modes, so it never
    /// captures the key in always-transmit mode. Global scope uses a listen-only
    /// CGEventTap (Input Monitoring) which observes without stealing the key.
    private func configureHotkeyMonitors(with prefs: AppPreferences) {
        AudioLogger.log("[Hotkey] configure mode=%@ key=%@ pttGlobal=%d muteGlobal=%d",
                        String(describing: prefs.microphoneMode),
                        prefs.pushToTalkKey?.displayString ?? "nil",
                        prefs.pushToTalkGlobal ? 1 : 0,
                        prefs.muteHotkeyGlobal ? 1 : 0)

        // Push the queue-side caches + normalize transmit state on mode
        // changes (the controller must never read the @Published prefs from
        // its own queue).
        connectionController.applyMicrophoneHotkeySettings(
            mode: prefs.microphoneMode,
            pushToTalkKeyConfigured: prefs.pushToTalkKey?.isValid ?? false
        )

        // The focused case is the menu's, so it has to track the same binding.
        applyMuteMenuShortcut(with: prefs)

        let pttActive = prefs.microphoneMode == .pushToTalk || prefs.microphoneMode == .both
        if pttActive, let key = prefs.pushToTalkKey, key.isValid {
            pushToTalkMonitor.configure(
                binding: key,
                scope: prefs.pushToTalkGlobal ? .global : .local
            )
        } else {
            pushToTalkMonitor.stop()
        }

        if prefs.muteHotkeyGlobal {
            // User-configurable global mic-toggle binding; the default is
            // ⌘⇧ + whatever key TYPES "a" on the current layout (key codes
            // are positional — hardcoding 0 made ⌘⇧Q toggle the mic on
            // AZERTY). A global chord is taken before the app in front sees
            // it, so one that another app uses stops working there — the
            // user picks a different binding, we keep no per-app ignore list.
            muteHotkeyMonitor.configure(
                binding: prefs.muteHotkeyBinding ?? HotkeyBinding.defaultMuteHotkey(),
                scope: .global,
                wantsReleaseEvents: false
            )
        } else {
            muteHotkeyMonitor.stop()
        }
    }

    private func handlePushToTalkPress() {
        connectionController.pressPushToTalk { [weak self] allowed in
            guard let self else { return }
            if allowed {
                self.playPushToTalkBeep()
            } else {
                // The key is a global hotkey, often pressed from another app, where
                // VoiceOver doesn't speak our announcements: there it goes the way
                // the user chose for events in the background.
                self.announceInForegroundOrBackground(L10n.text("connectedServer.audio.voiceNotAllowedInChannel"))
            }
        }
    }

    private func handlePushToTalkRelease() {
        connectionController.releasePushToTalk { [weak self] pressed in
            if pressed {
                self?.playPushToTalkBeep()
            }
        }
    }

    private func playPushToTalkBeep() {
        guard preferencesStore.preferences.pushToTalkBeepEnabled else { return }
        SoundPlayer.shared.play(.hotkey)
    }

    private func syncSparkleAutoCheckPreference() {
        updaterController.updater.automaticallyChecksForUpdates = preferencesStore.preferences.autoCheckForUpdates
        updaterAutoCheckCancellable = preferencesStore.$preferences
            .map(\.autoCheckForUpdates)
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.updaterController.updater.automaticallyChecksForUpdates = enabled
            }
    }

    /// Sparkle's own scheduler checks at most once every 24 h, which would leave a
    /// beta tester behind when two builds ship the same day. Silent unless a new
    /// version is in the feed.
    private func checkForUpdatesAtLaunch() {
        guard preferencesStore.preferences.autoCheckForUpdates else { return }
        updaterController.updater.checkForUpdatesInBackground()
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func announceWithVoiceOver(_ message: String) {
        let element: Any = NSApp.accessibilityWindow() ?? savedServersWindowController?.window as Any
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [
                NSAccessibility.NotificationUserInfoKey.announcement: message,
                NSAccessibility.NotificationUserInfoKey.priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    /// VoiceOver when the app is in front; otherwise the background announcement mode
    /// chosen for events, as a background history entry would be.
    private func announceInForegroundOrBackground(_ message: String) {
        guard NSApp.isActive == false else {
            announceWithVoiceOver(message)
            return
        }
        let type: BackgroundMessageAnnouncementType = .sessionHistory
        switch preferencesStore.preferences.backgroundAnnouncementMode(for: type) {
        case .nativeVoiceOver, .systemNotification:
            sendNotification(
                title: L10n.text(type.systemNotificationTitleLocalizationKey),
                body: message,
                identifier: "bg-ptt-\(Date().timeIntervalSince1970)"
            )
        case .macOSTextToSpeech:
            macOSTextToSpeechAnnouncementService.announce(
                message,
                voiceIdentifier: preferencesStore.preferences.macOSTTSVoiceIdentifier,
                speechRate: preferencesStore.preferences.macOSTTSSpeechRate,
                volume: preferencesStore.preferences.macOSTTSVolume
            )
        case .voiceOverAppleScript:
            voiceOverAppleScriptAnnouncementService.announce(message)
        }
    }

    private func handleBackgroundIncomingTextMessage(_ event: IncomingTextMessageEvent) {
        guard NSApp.isActive == false else {
            return
        }

        let type: BackgroundMessageAnnouncementType
        switch event.kind {
        case .privateMessage:
            type = .privateMessages
        case .channelMessage:
            type = .channelMessages
        case .broadcastMessage:
            type = .broadcastMessages
        }

        let message = L10n.format(type.nativeAnnouncementLocalizationKey, event.senderName, event.content)
        let mode = preferencesStore.preferences.backgroundAnnouncementMode(for: type)
        switch mode {
        case .nativeVoiceOver, .systemNotification:
            // Native VoiceOver announcements remain foreground-only.
            sendNotification(
                title: L10n.format(type.systemNotificationTitleLocalizationKey, event.senderName),
                body: event.content,
                identifier: "bgmsg-\(type.id)-\(Date().timeIntervalSince1970)"
            )
        case .macOSTextToSpeech:
            macOSTextToSpeechAnnouncementService.announce(
                message,
                voiceIdentifier: preferencesStore.preferences.macOSTTSVoiceIdentifier,
                speechRate: preferencesStore.preferences.macOSTTSSpeechRate,
                volume: preferencesStore.preferences.macOSTTSVolume
            )
        case .voiceOverAppleScript:
            voiceOverAppleScriptAnnouncementService.announce(message)
        }
    }

    private func handleBackgroundSessionHistory(previousEntries: [SessionHistoryEntry], session: ConnectedServerSession) {
        guard NSApp.isActive == false else {
            return
        }

        let disabledKinds = preferencesStore.preferences.voiceOverAnnouncements.disabledSessionHistoryKinds

        guard let latestEntry = SessionHistoryAnnouncementHelper.latestAppendedEntry(
            previous: previousEntries,
            current: session.sessionHistory,
            filter: { entry in
                SessionHistoryAnnouncementHelper.shouldAnnounceBackgroundHistoryEntry(entry, disabledKinds: disabledKinds)
            }
        ) else {
            return
        }

        let type: BackgroundMessageAnnouncementType = .sessionHistory
        let mode = preferencesStore.preferences.backgroundAnnouncementMode(for: type)
        switch mode {
        case .nativeVoiceOver, .systemNotification:
            sendNotification(
                title: L10n.text(type.systemNotificationTitleLocalizationKey),
                body: latestEntry.message,
                identifier: "bg-history-\(Date().timeIntervalSince1970)"
            )
        case .macOSTextToSpeech:
            macOSTextToSpeechAnnouncementService.announce(
                latestEntry.message,
                voiceIdentifier: preferencesStore.preferences.macOSTTSVoiceIdentifier,
                speechRate: preferencesStore.preferences.macOSTTSSpeechRate,
                volume: preferencesStore.preferences.macOSTTSVolume
            )
        case .voiceOverAppleScript:
            voiceOverAppleScriptAnnouncementService.announce(latestEntry.message)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ProfileInstanceLock.release(for: ProfileContext.current)
        connectionController.disconnectSynchronously()
        // The TeamTalk SDK's internal reactor thread sometimes outlives
        // TT_CloseTeamTalk and crashes when exit()'s static destructors race
        // with it. A short sleep lets the SDK threads finish unwinding before
        // we return and the C++ statics tear down. See the 2026-05-19 crash
        // report in libTeamTalk5.dylib::ACE_Reactor::run_reactor_event_loop.
        Thread.sleep(forTimeInterval: 0.3)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard confirmSavePendingUnsavedServerIfNeeded() else {
            return .terminateCancel
        }

        connectionController.disconnectSynchronously()
        return .terminateNow
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let ttLinks = urls.filter { $0.scheme?.lowercased() == "tt" }
        let ttFiles = urls.filter { $0.scheme?.lowercased() != "tt" }

        if let link = ttLinks.first {
            handleTTLink(link)
        }
        if ttFiles.isEmpty == false {
            enqueueTTFileURLs(ttFiles, source: "openURLs")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag == false {
            restoreMainWindow()
        }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if NSApp.windows.contains(where: { $0.isVisible }) == false {
            restoreMainWindow()
        }
        // If a global monitor was waiting on Input Monitoring permission, the
        // user may have just granted it in System Settings — retry now.
        if pushToTalkMonitor.isAwaitingGlobalPermission || muteHotkeyMonitor.isAwaitingGlobalPermission {
            configureHotkeyMonitors(with: preferencesStore.preferences)
        }
    }

    private func showSavedServersWindow() {
        let shouldActivateWindow = savedServersWindowController == nil
            || savedServersWindowController?.window?.contentViewController is SavedServersViewController == false
            || savedServersWindowController?.window?.isVisible == false

        if savedServersWindowController == nil {
            let windowController = SavedServersWindowController(contentViewController: makeSavedServersViewController())
            windowController.window?.delegate = self
            savedServersWindowController = windowController
        }

        if let window = savedServersWindowController?.window,
           window.contentViewController is SavedServersViewController == false {
            let viewController = makeSavedServersViewController()
            window.contentViewController = viewController
            window.title = ProfileContext.current.decorateWindowTitle(L10n.text("savedServers.window.title"))
        }

        menuState.setMode(.savedServers)
        menuState.setConnectedState(hasSelectedChannel: false, isInChannel: false)
        menuState.resetConnectedTransientState()
        closePrivateMessagesWindow()
        closeChannelFilesWindow()
        if shouldActivateWindow {
            savedServersWindowController?.showWindow(nil)
            savedServersWindowController?.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeSavedServersViewController() -> SavedServersViewController {
        let viewController = SavedServersViewController(
            store: store,
            passwordStore: passwordStore,
            preferencesStore: preferencesStore,
            menuState: menuState,
            connectionController: connectionController
        )
        savedServersViewController = viewController
        connectedServerViewController = nil
        return viewController
    }

    private func showConnectedServerWindow(session: ConnectedServerSession) {
        let shouldActivateWindow = savedServersWindowController == nil
            || savedServersWindowController?.window?.contentViewController is ConnectedServerViewController == false
            || savedServersWindowController?.window?.isVisible == false

        if savedServersWindowController == nil {
            // Assign the placeholder's view directly: a bare NSViewController
            // has no nib, and before macOS 14 its default loadView throws.
            let placeholder = NSViewController()
            placeholder.view = NSView()
            let windowController = SavedServersWindowController(contentViewController: placeholder)
            savedServersWindowController = windowController
        }

        let viewController: ConnectedServerViewController
        if let existing = connectedServerViewController {
            existing.update(session: session)
            viewController = existing
        } else {
            viewController = ConnectedServerViewController(
                session: session,
                preferencesStore: preferencesStore,
                connectionController: connectionController,
                menuState: menuState,
                appDelegate: self
            )
            connectedServerViewController = viewController
            savedServersViewController = nil
        }

        savedServersWindowController?.window?.contentViewController = viewController
        savedServersWindowController?.window?.title = ProfileContext.current.decorateWindowTitle(
            L10n.format("connectedServer.window.title", session.displayName)
        )
        menuState.setMode(.connectedServer)
        menuState.setHasSelection(false)
        if shouldActivateWindow {
            savedServersWindowController?.showWindow(nil)
            savedServersWindowController?.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func restoreMainWindow() {
        if let session = connectionController.sessionSnapshot {
            showConnectedServerWindow(session: session)
        } else {
            showSavedServersWindow()
        }

        savedServersWindowController?.showWindow(nil)
        savedServersWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    private func showPrivateMessagesWindow(session: ConnectedServerSession, select userID: Int32?, activate: Bool) {
        let shouldShowWindow = privateMessagesWindowController == nil
            || privateMessagesWindowController?.window?.isVisible == false
        let shouldSelectConversation = privateMessagesViewController == nil || userID != nil

        let viewController: PrivateMessagesViewController
        if let existing = privateMessagesViewController {
            existing.preferencesStore = preferencesStore
            existing.update(session: session, markRead: activate)
            viewController = existing
        } else {
            viewController = PrivateMessagesViewController(
                session: session,
                connectionController: connectionController,
                preferencesStore: preferencesStore
            )
            viewController.preferencesStore = preferencesStore
            privateMessagesViewController = viewController
        }

        if privateMessagesWindowController == nil {
            let wc = PrivateMessagesWindowController(contentViewController: viewController)
            wc.onUserClose = { [weak self] in
                self?.connectionController.updatePrivateMessagesConsultation(isWindowVisible: false, selectedUserID: nil)
                self?.privateMessagesWindowController = nil
                self?.privateMessagesViewController = nil
            }
            privateMessagesWindowController = wc
        } else {
            privateMessagesWindowController?.window?.contentViewController = viewController
        }

        privateMessagesWindowController?.window?.title = L10n.text("privateMessages.window.title")
        if shouldSelectConversation {
            viewController.selectConversation(
                userID: userID,
                markRead: activate,
                focusInput: activate && userID != nil
            )
        }

        guard let window = privateMessagesWindowController?.window else {
            return
        }

        if shouldShowWindow {
            _ = window.contentViewController?.view
            window.orderFront(nil)
        }

        if activate {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func closePrivateMessagesWindow() {
        connectionController.updatePrivateMessagesConsultation(isWindowVisible: false, selectedUserID: nil)
        privateMessagesWindowController?.close()
        privateMessagesWindowController = nil
        privateMessagesViewController = nil
    }

    func openChannelFiles() {
        guard menuState.mode == .connectedServer,
              let session = connectionController.sessionSnapshot,
              session.currentChannelID > 0 else { return }
        showChannelFilesWindow(session: session, activate: true)
    }

    func uploadFile() {
        guard menuState.mode == .connectedServer,
              let session = connectionController.sessionSnapshot,
              session.currentChannelID > 0 else { return }
        showChannelFilesWindow(session: session, activate: true)
        channelFilesViewController?.performUpload()
    }

    private func showChannelFilesWindow(session: ConnectedServerSession, activate: Bool) {
        let viewController: ChannelFilesViewController
        if let existing = channelFilesViewController {
            existing.update(session: session)
            viewController = existing
        } else {
            viewController = ChannelFilesViewController(session: session, connectionController: connectionController)
            channelFilesViewController = viewController
        }

        if channelFilesWindowController == nil {
            let wc = ChannelFilesWindowController(contentViewController: viewController)
            wc.onUserClose = { [weak self] in
                self?.channelFilesWindowController = nil
                self?.channelFilesViewController = nil
            }
            channelFilesWindowController = wc
        } else {
            channelFilesWindowController?.window?.contentViewController = viewController
        }

        let base = L10n.text("files.window.title")
        channelFilesWindowController?.window?.title = session.currentChannelName.map { "\(base) — \($0)" } ?? base

        guard let window = channelFilesWindowController?.window else { return }
        _ = window.contentViewController?.view
        if activate {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            window.orderFront(nil)
        }
    }

    private func closeChannelFilesWindow() {
        channelFilesWindowController?.close()
        channelFilesWindowController = nil
        channelFilesViewController = nil
    }

    func openStats() {
        guard menuState.mode == .connectedServer else { return }
        if statsWindowController == nil {
            let vc = StatsViewController()
            vc.onRefreshNeeded = { [weak self] in
                self?.connectionController.queryServerStats()
            }
            vc.clientStatisticsProvider = { [weak self] in
                self?.connectionController.getClientStatistics()
            }
            let window = EscapeClosableWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 260),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.text("stats.window.title")
            window.isReleasedWhenClosed = false
            window.contentViewController = vc
            window.center()
            statsWindowController = NSWindowController(window: window)
            statsViewController = vc
        }
        statsWindowController?.showWindow(nil)
        statsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func announceAudioState() {
        guard menuState.mode == .connectedServer else { return }
        connectedServerViewController?.announceAudioStateAction(nil)
    }

    func exportChat() {
        guard menuState.mode == .connectedServer else { return }
        restoreMainWindow()
        connectedServerViewController?.exportChatHistory(nil)
    }

    func addSavedServer() {
        guard menuState.mode == .savedServers else {
            return
        }
        showSavedServersWindow()
        savedServersViewController?.addServer(nil)
    }

    func editSelectedSavedServer() {
        guard menuState.mode == .savedServers, menuState.hasSelection else {
            return
        }

        showSavedServersWindow()
        savedServersViewController?.editSelectedServer(nil)
    }

    func deleteSelectedSavedServer() {
        guard menuState.mode == .savedServers, menuState.hasSelection else {
            return
        }

        showSavedServersWindow()
        savedServersViewController?.deleteSelectedServer(nil)
    }

    func importTeamTalkServers() {
        guard menuState.mode == .savedServers else {
            return
        }

        showSavedServersWindow()

        switch promptTeamTalkImportSource() {
        case .configurationFile:
            savedServersViewController?.importTeamTalkConfiguration(nil)
        case .ttFile:
            savedServersViewController?.importTTFile(nil)
        case .ttLink:
            importPastedTTLink()
        case nil:
            return
        }
    }

    func exportServerList() {
        guard menuState.mode == .savedServers else {
            return
        }
        showSavedServersWindow()
        switch promptServerListExportMode() {
        case .singleFile:
            savedServersViewController?.exportAllServersToSingleFile(nil)
        case .filePerServer:
            savedServersViewController?.exportEachServerToFolder(nil)
        case .htmlLinks:
            savedServersViewController?.exportAllServersToHTML(nil)
        case nil:
            return
        }
    }

    private func promptInitialLanguageIfNeeded() {
        guard preferencesStore.preferences.hasChosenInitialLanguage == false else {
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("firstLaunch.language.title")
        alert.informativeText = L10n.text("firstLaunch.language.message")
        alert.addButton(withTitle: L10n.text("common.ok"))

        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        for languagePreference in AppLanguagePreference.allCases {
            popUp.addItem(withTitle: L10n.text(languagePreference.localizationKey))
            popUp.lastItem?.representedObject = languagePreference
        }
        popUp.selectItem(withTitle: L10n.text(AppLanguagePreference.system.localizationKey))
        popUp.setAccessibilityLabel(L10n.text("preferences.general.language.label"))
        alert.accessoryView = popUp
        alert.window.initialFirstResponder = popUp

        alert.runModal()
        let chosenLanguage = popUp.selectedItem?.representedObject as? AppLanguagePreference ?? .system
        preferencesStore.updateLanguagePreference(chosenLanguage)
        preferencesStore.markInitialLanguageChosen()
    }

    private func promptServerListExportMode() -> ServerListExportMode? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("serverExport.mode.title")
        alert.informativeText = L10n.text("serverExport.mode.message")
        alert.addButton(withTitle: L10n.text("serverExport.mode.singleFile"))
        alert.addButton(withTitle: L10n.text("serverExport.mode.filePerServer"))
        alert.addButton(withTitle: L10n.text("serverExport.mode.htmlLinks"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .singleFile
        case .alertSecondButtonReturn:
            return .filePerServer
        case .alertThirdButtonReturn:
            return .htmlLinks
        default:
            return nil
        }
    }

    private func promptTeamTalkImportSource() -> TeamTalkImportSource? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("teamTalkImport.source.title")
        alert.informativeText = L10n.text("teamTalkImport.source.message")
        alert.addButton(withTitle: L10n.text("teamTalkImport.source.configurationFile"))
        alert.addButton(withTitle: L10n.text("teamTalkImport.source.ttFile"))
        alert.addButton(withTitle: L10n.text("teamTalkImport.source.link"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .configurationFile
        case .alertSecondButtonReturn:
            return .ttFile
        case .alertThirdButtonReturn:
            return .ttLink
        default:
            return nil
        }
    }

    private func importPastedTTLink() {
        guard let rawLink = promptForTTLinkText() else {
            return
        }

        guard let parsedLink = parseTTLink(rawLink) else {
            presentErrorAlert(
                title: L10n.text("savedServers.alert.error.title"),
                message: L10n.text("teamTalkImport.link.invalid")
            )
            return
        }

        let draft = savedServerDraft(from: parsedLink)
        let editor = SavedServerEditorWindowController(
            mode: .add,
            draft: draft,
            parentWindow: savedServersWindowController?.window
        )

        guard let result = editor.runModal(),
              let record = result.makeRecord(id: UUID()) else {
            return
        }

        let existingRecord = store.load().first { $0.matchesEndpoint(of: record) }
        if let existingRecord,
           confirmImportReplacingExistingServer(
                existingRecord: existingRecord,
                importedRecord: record,
                sourceName: L10n.text("teamTalkImport.link.sourceName")
           ) == false {
            return
        }

        // A tt:// link carries no TLS material, so whatever the form holds came from
        // the user; when the form is empty, the server being replaced keeps its own.
        let savedRecord = existingRecord.map { record.replacing($0) } ?? record

        do {
            try passwordStore.setPassword(result.password, for: savedRecord.id)
            try passwordStore.setChannelPassword(result.initialChannelPassword, for: savedRecord.id)
            if result.clientPrivateKeyPEM.isEmpty == false {
                try passwordStore.setClientPrivateKey(result.clientPrivateKeyPEM, for: savedRecord.id)
            }
            if existingRecord == nil {
                store.add(savedRecord)
            } else {
                store.update(savedRecord)
            }
            store.setSelectedServer(id: savedRecord.id)
            store.flushPendingChanges()
            savedServersViewController?.refreshSavedServers(selecting: savedRecord.id)
        } catch {
            presentErrorAlert(
                title: L10n.text("savedServers.alert.error.title"),
                message: error.localizedDescription
            )
        }
    }

    private func confirmImportReplacingExistingServer(
        existingRecord: SavedServerRecord,
        importedRecord: SavedServerRecord,
        sourceName: String
    ) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("teamTalkImport.duplicate.title")
        alert.informativeText = L10n.format(
            "teamTalkImport.duplicate.message",
            existingRecord.name,
            existingRecord.host,
            existingRecord.tcpPort,
            importedRecord.name,
            sourceName
        )
        alert.addButton(withTitle: L10n.text("teamTalkImport.duplicate.replace"))
        alert.addButton(withTitle: L10n.text("teamTalkImport.duplicate.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func promptForTTLinkText() -> String? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("teamTalkImport.link.title")
        alert.informativeText = L10n.text("teamTalkImport.link.message")
        alert.addButton(withTitle: L10n.text("teamTalkImport.link.import"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        let pasteboardValue = NSPasteboard.general.string(forType: .string) ?? ""
        let suggestedValue = parseTTLink(pasteboardValue) == nil ? "" : pasteboardValue
        let textField = NSTextField(string: suggestedValue)
        textField.placeholderString = L10n.text("teamTalkImport.link.placeholder")
        textField.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        alert.accessoryView = textField

        guard alert.runModal() == .alertFirstButtonReturn else {
            return nil
        }

        return textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func connectSelectedSavedServer() {
        guard menuState.mode == .savedServers else {
            return
        }

        showSavedServersWindow()
        savedServersViewController?.connectSelectedServer()
    }

    /// On launch, automatically connect to the last used server when the
    /// `connectToLastServerOnLaunch` preference is enabled and a previously
    /// selected server still exists. The saved-servers window stays visible
    /// underneath, so a failed or cancelled connection falls back to the list.
    private func connectToLastServerOnLaunchIfEnabled() {
        // A profile clone launched with -noconnect starts disconnected so it can
        // be pointed at a different server (mirrors the Qt client). Passed via
        // argument or environment (NSWorkspace may drop arguments).
        let noConnect = ProfileContext.startsDisconnectedOnLaunch
            || CommandLine.arguments.contains("-noconnect")
            || ProcessInfo.processInfo.environment["TTACCESSIBLE_NOCONNECT"] == "1"
        guard noConnect == false else {
            return
        }
        guard preferencesStore.preferences.connectToLastServerOnLaunch else {
            return
        }
        guard let selectedID = store.selectedServerID(),
              store.load().contains(where: { $0.id == selectedID }) else {
            return
        }
        savedServersViewController?.connectSelectedServer()
    }

    func exportSelectedSavedServerTTFile() {
        exportServer()
    }

    func exportServer() {
        switch menuState.mode {
        case .savedServers:
            guard menuState.hasSelection else {
                return
            }
            showSavedServersWindow()
            guard let context = selectedSavedServerExportContext() else {
                return
            }
            promptAndExportServer(context)
        case .connectedServer:
            guard let context = connectedServerExportContext() else {
                return
            }
            restoreMainWindow()
            promptAndExportServer(context)
        }
    }

    private func selectedSavedServerExportContext() -> ServerExportContext? {
        guard menuState.mode == .savedServers, menuState.hasSelection else {
            return nil
        }

        guard let selectedID = store.selectedServerID(),
              let record = store.load().first(where: { $0.id == selectedID }) else {
            return nil
        }

        do {
            return ServerExportContext(
                record: record,
                password: try passwordStore.password(for: record.id) ?? "",
                channelPassword: try passwordStore.channelPassword(for: record.id) ?? record.initialChannelPassword,
                currentChannel: nil
            )
        } catch {
            presentErrorAlert(title: L10n.text("savedServers.alert.error.title"), message: error.localizedDescription)
            return nil
        }
    }

    private func connectedServerExportContext() -> ServerExportContext? {
        guard menuState.mode == .connectedServer,
              let session = connectionController.sessionSnapshot else {
            return nil
        }

        let record = session.savedServer
        let channelContext: ServerExportChannelContext?
        if session.currentChannelID > 0,
           let channel = session.findChannelByID(session.currentChannelID) {
            channelContext = ServerExportChannelContext(
                name: channel.name,
                path: "/" + channel.pathComponents.joined(separator: "/"),
                password: connectionController.knownChannelPassword(forChannelID: session.currentChannelID)
            )
        } else {
            channelContext = nil
        }

        return ServerExportContext(
            record: record,
            password: connectionController.reconnectPassword ?? "",
            channelPassword: record.initialChannelPassword,
            currentChannel: channelContext
        )
    }

    private func promptAndExportServer(_ context: ServerExportContext) {
        guard let (destination, includeCurrentChannel) = promptServerExportDestination(context) else {
            return
        }

        let channelPath: String?
        let channelPassword: String
        if includeCurrentChannel, let currentChannel = context.currentChannel {
            channelPath = currentChannel.path
            channelPassword = currentChannel.password
        } else {
            let savedPath = context.record.initialChannelPath.trimmingCharacters(in: .whitespacesAndNewlines)
            channelPath = savedPath.isEmpty ? nil : savedPath
            channelPassword = context.channelPassword
        }

        switch destination {
        case .ttFile:
            exportTTFile(
                record: context.record,
                password: context.password,
                channelPath: channelPath,
                channelPassword: channelPassword
            )
        case .ttLink:
            copyTTLink(
                record: context.record,
                password: context.password,
                channelPath: channelPath,
                channelPassword: channelPassword
            )
        }
    }

    private func promptServerExportDestination(_ context: ServerExportContext) -> (ServerExportDestination, Bool)? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("serverExport.title")
        alert.informativeText = L10n.format("serverExport.message", context.record.name)
        alert.addButton(withTitle: L10n.text("serverExport.ttFile"))
        alert.addButton(withTitle: L10n.text("serverExport.link"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        let includeCurrentChannelButton: NSButton?
        if let currentChannel = context.currentChannel {
            let checkbox = NSButton(
                checkboxWithTitle: L10n.format("serverExport.includeCurrentChannel", currentChannel.name),
                target: nil,
                action: nil
            )
            checkbox.state = .on
            checkbox.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
            alert.accessoryView = checkbox
            includeCurrentChannelButton = checkbox
        } else {
            includeCurrentChannelButton = nil
        }

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return (.ttFile, includeCurrentChannelButton?.state == .on)
        case .alertSecondButtonReturn:
            return (.ttLink, includeCurrentChannelButton?.state == .on)
        default:
            return nil
        }
    }

    private func exportTTFile(
        record: SavedServerRecord,
        password: String,
        channelPath: String?,
        channelPassword: String
    ) {
        let key: String
        do {
            if let pending = pendingUnsavedServerConfiguration, pending.record.id == record.id {
                key = pending.clientPrivateKeyPEM
            } else {
                key = try passwordStore.clientPrivateKey(for: record.id) ?? ""
            }
        } catch {
            presentErrorAlert(title: L10n.text("savedServers.alert.error.title"), message: error.localizedDescription)
            return
        }
        guard let includeKey = ClientKeyExport.includeKeys(ifPresent: record.encrypted && !key.isEmpty) else { return }
        guard let data = ttFileService.generateFileContents(
            record: record,
            password: password,
            clientPrivateKeyPEM: includeKey ? key : "",
            defaultJoinChannelPath: channelPath,
            defaultJoinPassword: channelPassword,
            defaultStatusMessage: preferencesStore.preferences.defaultStatusMessage,
            defaultGender: preferencesStore.preferences.defaultGender
        ) else {
            presentErrorAlert(
                title: L10n.text("savedServers.alert.error.title"),
                message: L10n.text("ttFile.export.error.unreadable")
            )
            return
        }

        let panel = NSSavePanel()
        panel.title = L10n.text("ttFile.export.panel.title")
        panel.nameFieldStringValue = sanitizedTTFileName(for: record.name)
        panel.allowedContentTypes = [.init(filenameExtension: "tt") ?? .data]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            presentErrorAlert(title: L10n.text("savedServers.alert.error.title"), message: error.localizedDescription)
        }
    }

    private func copyTTLink(
        record: SavedServerRecord,
        password: String,
        channelPath: String?,
        channelPassword: String
    ) {
        let link = record.generateLink(
            password: password,
            channelPath: channelPath,
            channelPassword: channelPassword.isEmpty ? nil : channelPassword
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)

        let message = L10n.text("connectedServer.serverLink.copied")
        if menuState.mode == .connectedServer {
            connectedServerViewController?.announce(message)
        } else {
            announceWithVoiceOver(message)
        }
    }

    private func sanitizedTTFileName(for value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmed.isEmpty ? "server" : trimmed
        return baseName.replacingOccurrences(of: "/", with: "-") + ".tt"
    }

    func focusPrimaryArea() {
        if privateMessagesWindowController?.window?.isKeyWindow == true {
            focusPrivateMessagesPrimaryArea()
            return
        }

        switch menuState.mode {
        case .savedServers:
            showSavedServersWindow()
            savedServersViewController?.focusTable()
        case .connectedServer:
            restoreMainWindow()
            connectedServerViewController?.focusChannels()
        }
    }

    func focusSecondaryArea() {
        if privateMessagesWindowController?.window?.isKeyWindow == true {
            focusPrivateMessagesSecondaryArea()
            return
        }

        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.focusChatHistory()
    }

    func focusMessageArea() {
        if privateMessagesWindowController?.window?.isKeyWindow == true {
            focusPrivateMessagesMessageArea()
            return
        }

        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.focusMessageInput()
    }

    func focusHistoryArea() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.focusHistory()
    }

    func focusChannelMixerArea() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.focusChannelMixer()
    }

    func joinSelectedChannel() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.performJoinShortcut()
    }

    func leaveCurrentChannel() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.performLeaveShortcut()
    }

    func openMessages() {
        guard menuState.mode == .connectedServer else {
            return
        }
        if let session = connectionController.sessionSnapshot {
            showPrivateMessagesWindow(session: session, select: session.selectedPrivateConversationUserID, activate: true)
        }
    }

    // Every route announces "Microphone enabled/muted", the toolbar button included. It used
    // to stay quiet on the assumption that VoiceOver re-reads the item's state-bearing label;
    // what actually spoke was the in-window button's audio-status value changing, and once
    // 432eeed gave that button back its plain title, pressing either control said nothing.
    func toggleMicrophone() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.performToggleMicrophoneShortcut(announceStatus: true)
    }

    func changeNickname() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.promptChangeNickname()
    }

    func changeStatus() {
        guard menuState.mode == .connectedServer else {
            return
        }
        restoreMainWindow()
        connectedServerViewController?.promptChangeStatus()
    }

    /// True when the Connected Users window is the key window — per-user keyboard
    /// shortcuts then act on its selection instead of the main outline view.
    private var connectedUsersWindowIsKey: Bool {
        connectedUsersViewController?.view.window?.isKeyWindow == true
    }

    /// Dispatches a per-user action to the Connected Users window when it is key,
    /// otherwise to the main outline view (bringing the main window forward).
    private func routeUserAction(
        connectedUsers: (ConnectedUsersViewController) -> Void,
        mainWindow: () -> Void
    ) {
        guard menuState.mode == .connectedServer else { return }
        if connectedUsersWindowIsKey, let vc = connectedUsersViewController {
            connectedUsers(vc)
            return
        }
        restoreMainWindow()
        mainWindow()
    }

    func toggleChannelOperator() {
        routeUserAction(
            connectedUsers: { $0.keyToggleOperatorSelectedUser() },
            mainWindow: { connectedServerViewController?.toggleChannelOperatorAction() }
        )
    }

    /// "Transmit Control" in the User menu. Acts on the channel tree only — the
    /// menu state disables it while the Connected Users window is in front.
    func setSelectedUserTransmission(_ stream: TransmitStream, allowed: Bool, forEveryone: Bool) {
        guard menuState.mode == .connectedServer else { return }
        connectedServerViewController?.setSelectionTransmission(stream, allowed: allowed, forEveryone: forEveryone)
    }

    func kickSelectedUser() {
        routeUserAction(
            connectedUsers: { $0.keyKickSelectedUser() },
            mainWindow: { connectedServerViewController?.kickUserAction() }
        )
    }

    func kickSelectedUserFromServer() {
        routeUserAction(
            connectedUsers: { $0.keyKickFromServerSelectedUser() },
            mainWindow: { connectedServerViewController?.kickUserFromServerAction() }
        )
    }

    func kickBanSelectedUser() {
        routeUserAction(
            connectedUsers: { $0.keyKickBanSelectedUser() },
            mainWindow: { connectedServerViewController?.kickBanUserAction() }
        )
    }

    func moveSelectedUser() {
        routeUserAction(
            connectedUsers: { $0.keyMoveSelectedUser() },
            mainWindow: { connectedServerViewController?.moveUserAction() }
        )
    }

    func toggleMuteSelectedUser() {
        routeUserAction(
            connectedUsers: { $0.keyMuteSelectedUser() },
            mainWindow: { connectedServerViewController?.toggleMuteUserAction() }
        )
    }

    func toggleMuteSelectedUserMediaFile() {
        routeUserAction(
            connectedUsers: { $0.keyMuteMediaFileSelectedUser() },
            mainWindow: { connectedServerViewController?.toggleMuteUserMediaFileAction() }
        )
    }

    func adjustSelectedUserVolume() {
        routeUserAction(
            connectedUsers: { $0.keyAdjustVolumeSelectedUser() },
            mainWindow: { connectedServerViewController?.adjustUserVolume() }
        )
    }

    /// While recording, ⌘⇧R has no menu item (only a single Stop item on ⌘R is shown), so
    /// catch ⌘⇧R here to stop as well. When idle, the "start (preferred)" menu item claims
    /// ⌘⇧R before it reaches this monitor, so this only ever fires while recording is active.
    private func installRecordingStopKeyMonitor() {
        recordingStopKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.menuState.isRecordingActive,
                  event.charactersIgnoringModifiers?.lowercased() == "r",
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .shift] else {
                return event
            }
            self.toggleRecording()
            return nil
        }
    }

    /// ⌘⇧A toggles the microphone here, before the menu sees it. A key equivalent that fires
    /// a menu item makes AppKit post AXMenuItemSelected with the item's title, and VoiceOver
    /// speaks it, so every press said "Toggle microphone" before "Microphone enabled/muted".
    /// Measured with an AX observer: ⌥⌘A posted exactly that for "Stream Audio from This
    /// Mac…", and a ⌘⇧A press posted it for Toggle microphone. A local monitor does run
    /// before the menu (measured in the test host: monitor first, then the item). The item
    /// keeps its shortcut and still works when chosen from the menu. The global mute hotkey
    /// (Carbon) is untouched: registered on the same chord, it takes the key first.
    private func installMicrophoneMenuKeyMonitor() {
        microphoneMenuKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            // Same conditions as the menu item: connected, in a channel, no modal run — and
            // never while a hotkey recorder in Preferences is capturing the next chord, which
            // is the recorder's to take (before this monitor it was the only one).
            guard let self,
                  event.modifierFlags.contains(.command),
                  KeyCaptureSession.anyRecording == false,
                  NSApp.modalWindow == nil,
                  self.menuState.mode == .connectedServer,
                  self.menuState.isInChannel,
                  Self.isMicrophoneToggleChord(
                      event, menuItem: self.findMainMenuItem(titled: L10n.text("shortcuts.microphone"))
                  ) else {
                return event
            }
            AudioLogger.log("[Hotkey] menu chord toggled the microphone before the menu")
            self.toggleMicrophone()
            return nil
        }
    }

    /// The chords that fire the Toggle microphone item: the one SwiftUI declares (⌘⇧A on a
    /// US layout), and whatever the AppKit item carries at the moment. The two can differ —
    /// applyMuteMenuShortcut re-binds the item to the global hotkey's chord, and in the test
    /// host it carried ⌥⌘M while ⌘⇧A still fired the item in the live app — so matching only
    /// the item's chord missed ⌘⇧A and the menu spoke its title after all.
    static func isMicrophoneToggleChord(_ event: NSEvent, menuItem: NSMenuItem?) -> Bool {
        let declared = defaultMuteMenuKeyEquivalent
        if Self.event(event, matchesKeyEquivalent: declared.characters, modifiers: declared.modifiers) {
            return true
        }
        guard let menuItem else { return false }
        return Self.event(event, matchesKeyEquivalentOf: menuItem)
    }

    static func event(_ event: NSEvent, matchesKeyEquivalentOf item: NSMenuItem) -> Bool {
        Self.event(event, matchesKeyEquivalent: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
    }

    /// Whether a key event is a key-equivalent chord, compared the way AppKit does: the
    /// character (Shift applied, other modifiers not) against the equivalent, an uppercase
    /// equivalent implying Shift, and the modifiers exactly — Caps Lock, the numeric pad and
    /// Fn aside.
    static func event(_ event: NSEvent, matchesKeyEquivalent equivalent: String,
                      modifiers: NSEvent.ModifierFlags) -> Bool {
        guard equivalent.isEmpty == false,
              let characters = event.charactersIgnoringModifiers else { return false }
        var expected = modifiers.intersection(.deviceIndependentFlagsMask)
        if equivalent != equivalent.lowercased() { expected.insert(.shift) }
        let pressed = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        return characters.lowercased() == equivalent.lowercased() && pressed == expected
    }

    /// Toggle recording. When starting, `mode` selects the recording layout as a bitmask
    /// (1 = single muxed file, 2 = separate files, 3 = both). Pass `nil` to use the mode
    /// configured in preferences (⌘⇧R and the toolbar button); ⌘R passes `1` to force a
    /// single file regardless of the preference.
    func toggleRecording(mode: Int? = nil) {
        guard menuState.mode == .connectedServer else { return }
        if menuState.isRecordingActive {
            stopAllRecording()
            return
        }
        // Honour the channel's recording policy: a CHANNEL_NO_RECORDING channel forbids
        // recording unless our account holds USERRIGHT_RECORD_VOICE. (We patch the SDK to
        // keep *playing* audio in such channels, but must not record there.)
        guard connectionController.isRecordingAllowedInCurrentChannel() else {
            announceWithVoiceOver(L10n.text("recording.announced.notAllowedHere"))
            return
        }
        let resolvedMode = mode ?? preferencesStore.preferences.recordingMode
        guard let folderURL = preferencesStore.resolveRecordingFolderURL() else {
            promptRecordingFolder(mode: resolvedMode)
            return
        }
        startRecordingToFolder(folderURL, mode: resolvedMode)
    }

    private func stopAllRecording() {
        preferencesStore.updateLastRecordingWasActive(false)
        let mode = activeRecordingMode
        var pending = 0
        let announce = { [weak self] in
            pending -= 1
            if pending <= 0 {
                self?.releaseRecordingFolderAccess()
                self?.announceWithVoiceOver(L10n.text("recording.announced.stopped"))
            }
        }
        if mode & 1 != 0 {
            pending += 1
            connectionController.stopMuxedRecording { announce() }
        }
        if mode & 2 != 0 {
            pending += 1
            connectionController.stopSeparateRecording { announce() }
        }
        if pending == 0 {
            connectionController.stopMuxedRecording { [weak self] in
                self?.connectionController.stopSeparateRecording { [weak self] in
                    self?.releaseRecordingFolderAccess()
                    self?.announceWithVoiceOver(L10n.text("recording.announced.stopped"))
                }
            }
        }
    }

    private func promptRecordingFolder(mode: Int) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L10n.text("recording.panel.choose")
        panel.message = L10n.text("recording.panel.message")
        guard let parentWindow = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first else { return }
        panel.beginSheetModal(for: parentWindow) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            if let bookmark = try? url.bookmarkData(options: .withSecurityScope) {
                self.preferencesStore.updateRecordingFolderBookmark(bookmark)
            }
            self.startRecordingToFolder(url, mode: mode)
        }
    }

    private func startRecordingToFolder(_ folder: URL, mode: Int) {
        guard folder.startAccessingSecurityScopedResource() else {
            preferencesStore.updateRecordingFolderBookmark(nil)
            promptRecordingFolder(mode: mode)
            return
        }
        recordingAccessedFolder = folder
        let format = AudioFileFormat(rawValue: UInt32(preferencesStore.preferences.recordingAudioFileFormat))
        activeRecordingMode = mode
        preferencesStore.updateLastRecordingWasActive(true)
        // Persist the *actual* mode so auto-restart restores what was really in use
        // (e.g. a single-file ⌘R recording) rather than the clamped preference mode.
        preferencesStore.updateLastActiveRecordingMode(mode)

        let recordsStems = mode & 2 != 0
        if mode & 1 != 0 {
            connectionController.startMuxedRecording(folder: folder, format: format) { [weak self] result in
                switch result {
                case .success(let fileName):
                    // "Both" (single + stems) gets its own announcement so ⌘⇧R is
                    // distinct from ⌘R's plain single-file recording.
                    let key = recordsStems ? "recording.announced.startedBoth" : "recording.announced.started"
                    self?.announceWithVoiceOver(L10n.format(key, fileName))
                case .failure:
                    self?.announceWithVoiceOver(L10n.text("recording.announced.error"))
                    self?.releaseRecordingFolderAccess()
                }
            }
        }
        if recordsStems {
            connectionController.startSeparateRecording(folder: folder, format: format) { [weak self] result in
                if case .failure = result {
                    self?.announceWithVoiceOver(L10n.text("recording.announced.error"))
                    self?.releaseRecordingFolderAccess()
                } else if mode & 1 == 0 {
                    self?.announceWithVoiceOver(L10n.text("recording.announced.startedSeparate"))
                }
            }
        }
    }

    private func releaseRecordingFolderAccess() {
        guard let folder = recordingAccessedFolder else { return }
        recordingAccessedFolder = nil
        folder.stopAccessingSecurityScopedResource()
    }

    func toggleHearMyself() {
        guard menuState.mode == .connectedServer else { return }
        connectionController.toggleHearMyself { [weak self] enabled in
            self?.menuState.setHearMyselfEnabled(enabled)
            let key = enabled ? "shortcuts.hearMyself.announced.on" : "shortcuts.hearMyself.announced.off"
            self?.announceWithVoiceOver(L10n.text(key))
        }
    }

    func startStreamingMediaFromFile() {
        guard menuState.mode == .connectedServer, !menuState.isMediaStreamingActive else { return }
        promptMediaStreamFile()
    }

    func startStreamingMediaFromURL() {
        guard menuState.mode == .connectedServer, !menuState.isMediaStreamingActive else { return }
        promptMediaStreamURL()
    }

    func startStreamingMediaFromDevice() {
        guard menuState.mode == .connectedServer, !menuState.isMediaStreamingActive else { return }
        promptMediaStreamDevice()
    }

    func stopMediaStreaming() {
        guard menuState.mode == .connectedServer, menuState.isMediaStreamingActive else { return }
        connectionController.stopStreamingMediaFile()
        announceWithVoiceOver(L10n.text("mediaStream.announced.finished"))
    }

    /// Silence the broadcast without ending it. The new state is spoken by the
    /// player controls when the progress update comes back, so nothing is
    /// announced here — it would double up.
    func toggleMediaStreamingPause() {
        guard menuState.mode == .connectedServer, menuState.isMediaStreamingActive else { return }
        connectionController.toggleMediaStreamingPaused()
    }

    private func promptMediaStreamFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.title = L10n.text("mediaStream.panel.title")
        panel.message = L10n.text("mediaStream.panel.message")
        panel.prompt = L10n.text("mediaStream.panel.choose")
        panel.allowedContentTypes = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .movie, .mpeg4Movie, .video, .avi, .quickTimeMovie]
        guard let parentWindow = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first else { return }
        panel.beginSheetModal(for: parentWindow) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.connectionController.startStreamingMediaFile(at: url) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        break
                    case .failure(let error):
                        self?.announceWithVoiceOver(L10n.text("mediaStream.announced.error"))
                        let alert = NSAlert(error: error)
                        alert.runModal()
                    }
                }
            }
        }
    }

    private func promptMediaStreamURL() {
        let alert = NSAlert()
        alert.messageText = L10n.text("mediaStream.url.prompt.title")
        alert.informativeText = L10n.text("mediaStream.url.prompt.message")
        alert.addButton(withTitle: L10n.text("mediaStream.url.prompt.start"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        // A combo box rather than a plain field: the addresses already used are
        // on the list, so returning to a web radio is one Down arrow instead of
        // retyping it — which is what it costs with VoiceOver. Typed input works
        // exactly as before, and the list is empty until something has streamed.
        let recentURLs = preferencesStore.preferences.mediaStreamRecentURLs
        let urlField = NSComboBox(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        urlField.usesDataSource = false
        urlField.completes = true
        urlField.numberOfVisibleItems = AppPreferences.maxRecentMediaStreamURLs
        urlField.placeholderString = L10n.text("mediaStream.url.prompt.placeholder")
        urlField.setAccessibilityLabel(L10n.text("mediaStream.url.prompt.accessibilityLabel"))
        urlField.addItems(withObjectValues: recentURLs)
        // Prefilled with the last one and fully selected: Return alone restarts
        // the previous stream, and typing replaces it without a deletion first.
        if let mostRecent = recentURLs.first {
            urlField.stringValue = mostRecent
        }
        alert.accessoryView = urlField
        alert.window.initialFirstResponder = urlField

        // Nothing to stream while the field is empty, so Start stays dimmed —
        // the same contract the source sheet already honours (Stream is dimmed
        // until a source is ticked). Emptiness is the only thing gated here:
        // dimming a half-typed address would leave the button silently unusable
        // with no way to hear why, whereas confirming a malformed one says so.
        let startButton = alert.buttons.first
        let syncStartButton = { [weak urlField, weak startButton] in
            let typed = urlField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            startButton?.isEnabled = !typed.isEmpty
        }
        let urlFieldWatcher = MediaStreamURLFieldWatcher(onChange: syncStartButton)
        urlField.delegate = urlFieldWatcher
        syncStartButton()

        guard let parentWindow = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first else { return }
        // After the sheet is on screen: the field editor doesn't exist until the
        // combo box is first responder, so selecting any earlier is a no-op.
        DispatchQueue.main.async { urlField.selectText(nil) }
        alert.beginSheetModal(for: parentWindow) { [weak self] response in
            // Holds the watcher for the sheet's lifetime — a combo box's
            // delegate is weak, so nothing else keeps it alive.
            withExtendedLifetime(urlFieldWatcher) {}
            guard response == .alertFirstButtonReturn, let self else { return }
            let raw = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: raw),
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https", "rtmp", "rtmps", "rtsp", "mms"].contains(scheme),
                  url.host?.isEmpty == false else {
                self.announceWithVoiceOver(L10n.text("mediaStream.url.error.invalid"))
                let errorAlert = NSAlert()
                errorAlert.messageText = L10n.text("mediaStream.url.error.invalid.title")
                errorAlert.informativeText = L10n.text("mediaStream.url.error.invalid")
                errorAlert.runModal()
                return
            }
            // Asked first: a channel that won't have our stream says so at once, not after
            // the seconds a page's lookup takes.
            self.connectionController.checkMediaStreamingAllowed { [weak self] result in
                switch result {
                case .success:
                    self?.startStreamingAddress(url, typedAs: raw)
                case .failure(let error):
                    self?.reportMediaStreamFailure(error)
                }
            }
        }
    }

    private func startStreamingAddress(_ url: URL, typedAs raw: String) {
        // A web page (YouTube, or any site yt-dlp knows) becomes its media first; a direct
        // stream address goes through untouched, as it always did.
        resolveStreamAddress(url) { [weak self] streamURL, title in
            self?.connectionController.startStreamingMediaURL(streamURL, displayName: title) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        // Only once it has actually started: an address that the
                        // SDK refuses is not one to offer back next time. Stored
                        // as typed, not as URL.absoluteString, which would show
                        // back a percent-encoded version of what was entered —
                        // and for a web page, the page, not the media link behind
                        // it, which expires within hours.
                        self?.preferencesStore.rememberMediaStreamURL(raw)
                    case .failure(let error):
                        self?.reportMediaStreamFailure(error)
                    }
                }
            }
        }
    }

    private func reportMediaStreamFailure(_ error: Error) {
        announceWithVoiceOver(L10n.text("mediaStream.announced.error"))
        NSAlert(error: error).runModal()
    }

    /// Turns what was typed into what the media streamer opens. A web page — YouTube, or any
    /// of the sites yt-dlp knows — is looked up through the embedded Python (EmbeddedPython)
    /// and streams under the page's title. A direct stream address, or a page yt-dlp can't
    /// read, goes through as typed, exactly as before.
    private func resolveStreamAddress(_ url: URL, completion: @escaping @MainActor (URL, String?) -> Void) {
        guard Self.looksLikeWebPage(url) else {
            completion(url, nil)
            return
        }
        // Said only if the lookup takes a while: a web radio without an extension in its
        // address is looked up too, answers within a second, and should start as quietly
        // as it always did. A YouTube page takes several seconds and gets it.
        let resolving = L10n.format("mediaStream.url.resolving", url.host ?? url.absoluteString)
        let announcement = DispatchWorkItem { [weak self] in self?.announceWithVoiceOver(resolving) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.resolvingAnnouncementDelay, execute: announcement)
        Task {
            defer { announcement.cancel() }
            do {
                let media = try await EmbeddedPython.shared.resolveUpdatingIfNeeded(url)
                if Self.isPlainStream(media, typed: url) {
                    // yt-dlp found nothing but the address itself: a stream, named as before.
                    AudioLogger.log("stream url: %@ is a plain stream", url.host ?? "?")
                    completion(url, nil)
                    return
                }
                if let streamURL = URL(string: media.url) {
                    AudioLogger.log("stream url: %@ resolved by yt-dlp (%@): %@",
                                    url.host ?? "?", media.extractor, media.title)
                    completion(streamURL, media.title.isEmpty ? nil : media.title)
                    return
                }
            } catch {
                AudioLogger.log("stream url: %@ not resolved (%@) — streaming it as typed",
                                url.absoluteString, String(describing: error))
            }
            completion(url, nil)
        }
    }

    static let resolvingAnnouncementDelay: TimeInterval = 1

    /// yt-dlp's Generic extractor handing back the very address that was typed: not a page
    /// with media behind it, just a stream (an Icecast mount without an extension). Its
    /// "title" is only the last path segment, so the stream keeps the name it always had.
    static func isPlainStream(_ media: EmbeddedPython.ResolvedMedia, typed url: URL) -> Bool {
        guard media.extractor.caseInsensitiveCompare("Generic") == .orderedSame,
              let resolved = URL(string: media.url) else { return false }
        return resolved.absoluteString == url.absoluteString
    }

    /// Whether an address might be a page to look up. One that is already a stream — by its
    /// scheme (rtmp, rtsp, mms) or by an audio, video or playlist file extension — never is,
    /// so such a radio starts exactly as fast as it always did. A radio whose address has no
    /// extension is looked up: about a second, and it keeps its name (`isPlainStream`).
    static func looksLikeWebPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        let streamExtensions: Set<String> = ["mp3", "aac", "m4a", "ogg", "oga", "opus", "flac", "wav",
                                             "m3u", "m3u8", "pls", "mp4", "webm", "mka", "mkv"]
        return streamExtensions.contains(url.pathExtension.lowercased()) == false
    }

    private func promptMediaStreamDevice() {
        // Source discovery off the main thread: SCK's shareable-content fetch
        // (macOS 13.0–14.1) blocks up to a few seconds on first permission.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let devices = InputAudioDeviceResolver.availableInputDevices()
            var applicationSources: [DeviceStreamCaptureSpec] = []
            var voiceOverAvailable = false
            if #available(macOS 14.2, *) {
                applicationSources = ProcessTapCaptureBackend.runningAudioApplications()
                    .map { DeviceStreamCaptureSpec.application(bundleID: $0.bundleID, displayName: $0.name) }
                voiceOverAvailable = true
            } else if #available(macOS 13.0, *) {
                let apps = SCKAudioCaptureBackend.capturableApplications()
                applicationSources = apps
                    .map { DeviceStreamCaptureSpec.application(bundleID: $0.bundleID, displayName: $0.name) }
                voiceOverAvailable = apps.contains { app in
                    DeviceStreamCaptureSpec.voiceOverBundlePrefixes.contains { app.bundleID.hasPrefix($0) }
                }
            }
            // macOS 12: no public per-app audio capture API — devices only.
            DispatchQueue.main.async {
                self?.presentMediaStreamSourceDialog(
                    devices: devices,
                    applicationSources: applicationSources,
                    voiceOverAvailable: voiceOverAvailable
                )
            }
        }
    }

    private func presentMediaStreamSourceDialog(
        devices: [InputAudioDeviceInfo],
        applicationSources: [DeviceStreamCaptureSpec],
        voiceOverAvailable: Bool
    ) {
        // Capturing everything the Mac plays needs one of the two process
        // backends, so macOS 13 or later — same floor as VoiceOver capture.
        let allowsSystemAudio: Bool
        if #available(macOS 13.0, *) { allowsSystemAudio = true } else { allowsSystemAudio = false }

        guard devices.isEmpty == false || applicationSources.isEmpty == false
                || voiceOverAvailable || allowsSystemAudio else {
            announceWithVoiceOver(L10n.text("mediaStream.device.error.noDevices"))
            let errorAlert = NSAlert()
            errorAlert.messageText = L10n.text("mediaStream.device.prompt.title")
            errorAlert.informativeText = L10n.text("mediaStream.device.error.noDevices")
            errorAlert.runModal()
            return
        }
        guard let host = savedServersWindowController?.window?.contentViewController else { return }
        // Source discovery is asynchronous, so the "already streaming" guard in
        // startStreamingMediaFromDevice was checked at keystroke time, not here:
        // two quick ⌘⌥A presses each finished discovery and each presented a
        // sheet, stacking them.
        guard host.presentedViewControllers?.contains(where: { $0 is MediaStreamSourceViewController }) != true,
              menuState.isMediaStreamingActive == false else { return }

        // The browse-for-any-app entry needs the tap backend's wait-and-attach
        // behavior (14.2+); the SCK tier can only capture running apps.
        let allowsApplicationBrowsing: Bool
        if #available(macOS 14.2, *) { allowsApplicationBrowsing = true } else { allowsApplicationBrowsing = false }

        let controller = MediaStreamSourceViewController(
            devices: devices,
            applicationSources: applicationSources,
            voiceOverAvailable: voiceOverAvailable,
            allowsApplicationBrowsing: allowsApplicationBrowsing,
            allowsSystemAudio: allowsSystemAudio,
            recentTokens: preferencesStore.preferences.recentDeviceStreamSources,
            preselectedToken: preferencesStore.preferences.deviceStreamLastSource
                ?? preferencesStore.preferences.deviceStreamLastDeviceUID.map { "device:\($0)" }
        )
        controller.onStream = { [weak self] spec, monitorEnabled, muteSourceOutput in
            guard let self else { return }
            self.connectionController.startStreamingCaptureSource(
                spec: spec,
                monitorEnabled: monitorEnabled,
                muteSourceOutput: muteSourceOutput
            ) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        // Remembered once it streams, like a stream URL: a source that failed
                        // to start never joins Recently used.
                        self?.preferencesStore.mutateDeviceStreamLastSource(spec)
                    case .failure(let error):
                        self?.announceWithVoiceOver(L10n.text("mediaStream.announced.error"))
                        NSAlert(error: error).runModal()
                    }
                }
            }
        }
        host.presentAsSheet(controller)
    }

    func toggleMasterMute() {
        guard menuState.mode == .connectedServer else { return }
        connectionController.toggleMasterMute { [weak self] muted in
            self?.menuState.setMasterMuted(muted)
            let key = muted
                ? "shortcuts.masterMute.announced.muted"
                : "shortcuts.masterMute.announced.unmuted"
            self?.announceWithVoiceOver(L10n.text(key))
        }
    }

    func openSelectedUserInfo() {
        guard menuState.mode == .connectedServer else { return }
        if connectedUsersWindowIsKey {
            connectedUsersViewController?.keyShowInfoSelectedUser()
            return
        }
        guard let user = connectedServerViewController?.selectedUserForInfo() else { return }
        openUserInfo(for: user)
    }

    func openUserInfo(for user: ConnectedServerUser) {
        guard menuState.mode == .connectedServer else { return }

        let viewController: UserInfoViewController
        if let existing = userInfoViewController {
            viewController = existing
        } else {
            viewController = UserInfoViewController()
            viewController.userStatisticsProvider = { [weak self] userID in
                self?.connectionController.getUserStatistics(userID: userID)
            }
            userInfoViewController = viewController
        }

        if userInfoWindowController == nil {
            userInfoWindowController = UserInfoWindowController(contentViewController: viewController)
        } else {
            userInfoWindowController?.window?.contentViewController = viewController
        }

        userInfoUserID = user.id
        viewController.update(user: user)
        userInfoWindowController?.window?.title = L10n.format("userInfo.window.title.withName", user.displayName)
        userInfoWindowController?.showWindow(nil)
        userInfoWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openPreferences() {
        if preferencesWindowController == nil {
            preferencesWindowController = PreferencesWindowController(
                preferencesStore: preferencesStore,
                connectionController: connectionController,
                advancedMicrophoneSettingsStore: advancedMicrophoneSettingsStore
            )
        }
        preferencesWindowController?.showPreferences()
    }

    func openFeedback() {
        if feedbackWindowController == nil {
            feedbackWindowController = FeedbackWindowController(preferencesStore: preferencesStore)
        }
        feedbackWindowController?.show()
    }


    // MARK: - Updates

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

    private func preloadPreferencesWindow() {
        if preferencesWindowController == nil {
            preferencesWindowController = PreferencesWindowController(
                preferencesStore: preferencesStore,
                connectionController: connectionController,
                advancedMicrophoneSettingsStore: advancedMicrophoneSettingsStore
            )
        }
        preferencesWindowController?.preloadPreferencesIfNeeded()
    }

    func createChannel() {
        guard menuState.mode == .connectedServer else { return }
        restoreMainWindow()
        connectedServerViewController?.promptCreateChannel()
    }

    func broadcastMessage() {
        guard menuState.mode == .connectedServer else { return }
        restoreMainWindow()
        connectedServerViewController?.promptBroadcastMessage()
    }

    func copyServerLink() {
        guard menuState.mode == .connectedServer,
              let session = connectionController.sessionSnapshot else { return }
        let record = session.savedServer
        var channelPath = ""
        if session.currentChannelID > 0,
           let channel = session.findChannelByID(session.currentChannelID) {
            channelPath = "/" + channel.pathComponents.joined(separator: "/")
        }

        let draft = SavedServerDraft(
            record: record,
            password: connectionController.reconnectPassword ?? "",
            initialChannelPassword: nil
        )
        var editableDraft = draft
        editableDraft.initialChannelPath = channelPath

        let editor = SavedServerEditorWindowController(
            mode: .copyLink,
            draft: editableDraft,
            parentWindow: connectedServerViewController?.view.window
        )
        guard let result = editor.runModal() else { return }
        guard let resultRecord = result.makeRecord(id: UUID()) else { return }

        let link = resultRecord.generateLink(
            password: result.password,
            channelPath: result.sanitizedInitialChannelPath.isEmpty ? nil : result.sanitizedInitialChannelPath,
            channelPassword: result.initialChannelPassword.isEmpty ? nil : result.initialChannelPassword
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        connectedServerViewController?.announce(L10n.text("connectedServer.serverLink.copied"))
    }

    func setSelectedUsersSubscription(_ option: UserSubscriptionOption, enabled: Bool) {
        routeUserAction(
            connectedUsers: { $0.keySetSubscription(option, enabled: enabled) },
            mainWindow: { connectedServerViewController?.setSelectedUsersSubscription(option, enabled: enabled) }
        )
    }

    func updateChannel() {
        guard menuState.mode == .connectedServer else { return }
        restoreMainWindow()
        connectedServerViewController?.promptUpdateChannel()
    }

    func deleteChannel() {
        guard menuState.mode == .connectedServer else { return }
        restoreMainWindow()
        connectedServerViewController?.promptDeleteChannel()
    }

    func disconnectServer() {
        guard menuState.mode == .connectedServer else {
            return
        }

        guard confirmSavePendingUnsavedServerIfNeeded() else {
            return
        }

        connectionController.disconnect()
    }

    func openPrivateConversation(userID: Int32, displayName: String) {
        connectionController.openPrivateConversation(withUserID: userID, displayName: displayName, activate: true)
    }

    func focusPrivateMessagesPrimaryArea() {
        privateMessagesViewController?.focusConversations()
    }

    func focusPrivateMessagesSecondaryArea() {
        privateMessagesViewController?.focusHistory()
    }

    func focusPrivateMessagesMessageArea() {
        privateMessagesViewController?.focusMessageInput()
    }

    func openServerProperties() {
        guard menuState.mode == .connectedServer, menuState.isAdministrator else { return }
        restoreMainWindow()
        connectedServerViewController?.promptServerProperties()
    }

    func saveServerConfig() {
        guard menuState.mode == .connectedServer, menuState.isAdministrator else { return }
        connectionController.saveServerConfig { result in
            switch result {
            case .success:
                SoundPlayer.shared.play(.fileTxComplete)
            case .failure:
                break
            }
        }
    }

    func openUserAccounts() {
        guard menuState.mode == .connectedServer, menuState.isAdministrator else { return }
        if userAccountsWindowController == nil {
            let vc = UserAccountsViewController(connectionController: connectionController)
            userAccountsViewController = vc
            userAccountsWindowController = UserAccountsWindowController(contentViewController: vc)
        }
        userAccountsWindowController?.showWindow(nil)
        userAccountsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        connectionController.listUserAccounts()
    }

    private func closeUserAccountsWindow() {
        userAccountsWindowController?.close()
        userAccountsWindowController = nil
        userAccountsViewController = nil
    }

    func openConnectedUsers() {
        guard menuState.mode == .connectedServer else { return }
        let vc: ConnectedUsersViewController
        if let existing = connectedUsersViewController {
            vc = existing
        } else {
            vc = ConnectedUsersViewController(serverViewController: connectedServerViewController, appDelegate: self)
            connectedUsersViewController = vc
        }
        if connectedUsersWindowController == nil {
            connectedUsersWindowController = ConnectedUsersWindowController(contentViewController: vc)
        }
        if let session = connectedServerViewController?.session {
            vc.update(users: allConnectedUsers(in: session))
        }
        connectedUsersWindowController?.showWindow(nil)
        connectedUsersWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeConnectedUsersWindow() {
        connectedUsersWindowController?.close()
        connectedUsersWindowController = nil
        connectedUsersViewController = nil
        // The window no longer owns the per-user menu state; let the main outline reclaim it.
        connectedServerViewController?.updateMenuState()
    }

    func openBannedUsers() {
        // USERRIGHT_BAN_USERS, not an admin account — the server lists bans for
        // anyone holding the right (ServerNode::ListUserBans).
        guard menuState.mode == .connectedServer, menuState.canBanUsers else { return }
        if bannedUsersWindowController == nil {
            let vc = BannedUsersViewController(connectionController: connectionController)
            bannedUsersViewController = vc
            bannedUsersWindowController = BannedUsersWindowController(contentViewController: vc)
        }
        bannedUsersWindowController?.showWindow(nil)
        bannedUsersWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        connectionController.listBans()
    }

    private func closeBannedUsersWindow() {
        bannedUsersWindowController?.close()
        bannedUsersWindowController = nil
        bannedUsersViewController = nil
    }

    private func closeUserInfoWindow() {
        userInfoWindowController?.close()
        userInfoWindowController = nil
        userInfoViewController = nil
        userInfoUserID = nil
    }

    private func presentDisconnectedAlert(message: String) {
        guard let window = savedServersWindowController?.window else {
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("connectedServer.disconnect.alert.title")
        alert.informativeText = message
        alert.beginSheetModal(for: window)
    }

    private func handleLaunchTTFilesIfNeeded() {
        let urls = CommandLine.arguments.dropFirst().compactMap { argument -> URL? in
            guard argument.lowercased().hasSuffix(".tt") else {
                return nil
            }
            return URL(fileURLWithPath: NSString(string: argument).expandingTildeInPath)
        }
        enqueueTTFileURLs(Array(urls), source: "launchArgs")
    }

    private func handleTTLink(_ url: URL) {
        guard let parsedLink = parseTTLink(url) else {
            return
        }

        let record = savedServerRecord(from: parsedLink, id: UUID())

        if connectionController.sessionSnapshot != nil {
            let alert = NSAlert()
            alert.messageText = L10n.text("ttFile.alert.connected.title")
            alert.informativeText = L10n.format("ttFile.alert.connected.message", record.host)
            alert.addButton(withTitle: L10n.text("ttFile.alert.connected.confirm"))
            alert.addButton(withTitle: L10n.text("ttFile.alert.connected.cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard confirmSavePendingUnsavedServerIfNeeded() else { return }
            connectionController.disconnectSynchronously()
        }

        let options = TeamTalkConnectOptions(
            nicknameOverride: nil,
            statusMessage: nil,
            genderOverride: nil,
            initialChannelPath: parsedLink.channel.isEmpty ? nil : parsedLink.channel,
            initialChannelPassword: parsedLink.channelPassword,
            preferJoinLastChannelFromServer: false
        )
        connectionController.connect(to: record, password: parsedLink.password, options: options) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success:
                self.pendingUnsavedServerConfiguration = PendingUnsavedServerConfiguration(
                    record: record,
                    password: parsedLink.password,
                    initialChannelPassword: parsedLink.channelPassword
                )
            case .failure(let error):
                self.presentErrorAlert(
                    title: L10n.text("ttFile.alert.connectionError.title"),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func parseTTLink(_ rawValue: String) -> ParsedTTLink? {
        let normalizedValue = normalizedTTLinkString(rawValue)
        guard let url = URL(string: normalizedValue) else {
            return nil
        }
        return parseTTLink(url)
    }

    private func normalizedTTLinkString(_ rawValue: String) -> String {
        let wrapperCharacters = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "<>\"'"))
        var value = rawValue.trimmingCharacters(in: wrapperCharacters)
        if let schemeRange = value.range(of: "tt://", options: [.caseInsensitive]) {
            value = String(value[schemeRange.lowerBound...])
        }
        if let endIndex = value.firstIndex(where: { $0.isWhitespace }) {
            value = String(value[..<endIndex])
        }
        return value.trimmingCharacters(in: wrapperCharacters)
    }

    private func parseTTLink(_ url: URL) -> ParsedTTLink? {
        guard url.scheme?.lowercased() == "tt",
              let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              host.isEmpty == false else {
            return nil
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = components?.queryItems ?? []

        func param(_ name: String) -> String {
            params.first(where: { item in
                item.name.caseInsensitiveCompare(name) == .orderedSame
            })?.value ?? ""
        }

        let tcpPort = parsedPort(param("tcpport")) ?? 10333
        let udpPort = parsedPort(param("udpport")) ?? tcpPort
        let channelPassword = param("chanpasswd").isEmpty ? param("chanpassword") : param("chanpasswd")

        return ParsedTTLink(
            host: host,
            tcpPort: tcpPort,
            udpPort: udpPort,
            encrypted: truthyQueryValue(param("encrypted")),
            username: param("username"),
            password: param("password"),
            channel: param("channel"),
            channelPassword: channelPassword
        )
    }

    private func savedServerDraft(from link: ParsedTTLink) -> SavedServerDraft {
        SavedServerDraft(
            name: link.host,
            host: link.host,
            tcpPort: String(link.tcpPort),
            udpPort: String(link.udpPort),
            encrypted: link.encrypted,
            nickname: preferencesStore.preferences.defaultNickname,
            username: link.username,
            password: link.password,
            useWebLogin: BearWareWebLogin.isWebLogin(link.username),
            initialChannelPath: link.channel,
            initialChannelPassword: link.channelPassword
        )
    }

    private func savedServerRecord(from link: ParsedTTLink, id: UUID) -> SavedServerRecord {
        SavedServerRecord(
            id: id,
            name: link.host,
            host: link.host,
            tcpPort: link.tcpPort,
            udpPort: link.udpPort,
            encrypted: link.encrypted,
            nickname: preferencesStore.preferences.defaultNickname,
            username: link.username,
            useWebLogin: BearWareWebLogin.isWebLogin(link.username),
            initialChannelPath: link.channel,
            initialChannelPassword: link.channelPassword
        )
    }

    private func parsedPort(_ value: String) -> Int? {
        guard let port = Int(value), (1...65535).contains(port) else {
            return nil
        }
        return port
    }

    private func truthyQueryValue(_ value: String) -> Bool {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        default:
            return false
        }
    }

    private func enqueueTTFileURLs(_ urls: [URL], source: String) {
        let normalizedURLs = urls
            .filter { $0.pathExtension.caseInsensitiveCompare("tt") == .orderedSame }
            .map { $0.standardizedFileURL }

        guard normalizedURLs.isEmpty == false else {
            return
        }

        for url in normalizedURLs where pendingTTFileURLs.contains(url) == false {
            pendingTTFileURLs.append(url)
        }

        processPendingTTFileURLsIfPossible()
    }

    private func processPendingTTFileURLsIfPossible() {
        guard pendingTTFileURLs.isEmpty == false else {
            return
        }

        guard hasFinishedLaunching else {
            return
        }

        let urls = pendingTTFileURLs
        pendingTTFileURLs.removeAll()
        handleIncomingTTFiles(urls)
    }

    private func handleIncomingTTFiles(_ urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "tt" }) else {
            return
        }

        do {
            let payload = try ttFileService.load(from: url)
            let proceed = {
                self.openTTFilePayload(payload)
            }

            if connectionController.sessionSnapshot != nil {
                guard confirmOpenTTFileWhileConnected(payload: payload) else {
                    return
                }
                guard confirmSavePendingUnsavedServerIfNeeded() else {
                    return
                }
                connectionController.disconnectSynchronously()
                proceed()
                return
            }

            proceed()
        } catch {
            presentErrorAlert(
                title: L10n.text("ttFile.alert.openError.title"),
                message: L10n.format("ttFile.alert.openError.message", url.lastPathComponent, error.localizedDescription)
            )
        }
    }

    private func openTTFilePayload(_ payload: TTFilePayload) {
        var nickname = payload.auth.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if nickname.isEmpty {
            nickname = preferencesStore.preferences.defaultNickname
        }

        let record = SavedServerRecord(
            id: UUID(),
            name: payload.name,
            host: payload.host,
            tcpPort: payload.tcpPort,
            udpPort: payload.udpPort,
            encrypted: payload.encrypted,
            nickname: nickname,
            username: payload.auth.username,
            useWebLogin: BearWareWebLogin.isWebLogin(payload.auth.username),
            initialChannelPath: payload.join?.channelPath ?? "",
            initialChannelPassword: payload.join?.password ?? "",
            encryption: payload.encryption
        )

        if let clientSetup = payload.clientSetup, clientSetup.hasAnySettings {
            applyClientSetupIfConfirmed(clientSetup, fileName: payload.fileURL.lastPathComponent)
        }

        let options = TeamTalkConnectOptions(
            nicknameOverride: nickname,
            statusMessage: payload.auth.statusMessage,
            genderOverride: payload.clientSetup?.gender,
            initialChannelPath: payload.join?.channelPath,
            initialChannelPassword: payload.join?.password ?? "",
            preferJoinLastChannelFromServer: payload.join?.joinLastChannel ?? false,
            // This record is never saved, so its key has no keychain entry to
            // come from — it has to ride along with the connection.
            clientPrivateKeyOverride: payload.clientPrivateKeyPEM.isEmpty ? nil : payload.clientPrivateKeyPEM
        )

        connectionController.connect(to: record, password: payload.auth.password, options: options) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success:
                self.pendingUnsavedServerConfiguration = PendingUnsavedServerConfiguration(
                    record: record,
                    password: payload.auth.password,
                    initialChannelPassword: payload.join?.password ?? "",
                    clientPrivateKeyPEM: payload.clientPrivateKeyPEM
                )
            case .failure(let error):
                self.presentErrorAlert(
                    title: L10n.text("ttFile.alert.connectionError.title"),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func applyClientSetupIfConfirmed(_ setup: TTFilePayload.ClientSetup, fileName: String) {
        guard confirmApplyClientSetup(setup, fileName: fileName) else {
            return
        }

        let nickname = setup.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if nickname.isEmpty == false {
            preferencesStore.updateDefaultNickname(nickname)
        }
        if let gender = setup.gender {
            preferencesStore.updateDefaultGender(gender)
        }
    }

    private func confirmOpenTTFileWhileConnected(payload: TTFilePayload) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("ttFile.alert.connected.title")
        alert.informativeText = L10n.format("ttFile.alert.connected.message", payload.name)
        alert.addButton(withTitle: L10n.text("ttFile.alert.connected.confirm"))
        alert.addButton(withTitle: L10n.text("ttFile.alert.connected.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmApplyClientSetup(_ setup: TTFilePayload.ClientSetup, fileName: String) -> Bool {
        let supportedParts = [
            setup.nickname.isEmpty == false ? L10n.text("ttFile.clientSetup.nickname") : nil,
            setup.gender != nil ? L10n.text("ttFile.clientSetup.gender") : nil,
            setup.voiceActivated != nil ? L10n.text("ttFile.clientSetup.voiceActivatedIgnored") : nil
        ].compactMap { $0 }
        let unsupportedPart = setup.unsupportedFields.isEmpty
            ? nil
            : L10n.format("ttFile.clientSetup.unsupportedFields", setup.unsupportedFields.joined(separator: ", "))
        let details = (supportedParts + [unsupportedPart].compactMap { $0 }).joined(separator: "\n")

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("ttFile.alert.clientSetup.title")
        alert.informativeText = L10n.format("ttFile.alert.clientSetup.message", fileName, details)
        alert.addButton(withTitle: L10n.text("ttFile.alert.clientSetup.confirm"))
        alert.addButton(withTitle: L10n.text("ttFile.alert.clientSetup.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmSavePendingUnsavedServerIfNeeded() -> Bool {
        guard let configuration = pendingUnsavedServerConfiguration else {
            return true
        }

        guard let session = connectionController.sessionSnapshot,
              session.savedServer.id == configuration.record.id else {
            pendingUnsavedServerConfiguration = nil
            return true
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("ttFile.savePrompt.title")
        alert.informativeText = L10n.format("ttFile.savePrompt.message", configuration.record.name)
        alert.addButton(withTitle: L10n.text("ttFile.savePrompt.save"))
        alert.addButton(withTitle: L10n.text("ttFile.savePrompt.dontSave"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return promptForServerNameAndSave(configuration)
        case .alertSecondButtonReturn:
            pendingUnsavedServerConfiguration = nil
            return true
        default:
            return false
        }
    }

    private func promptForServerNameAndSave(_ configuration: PendingUnsavedServerConfiguration) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("ttFile.saveName.title")
        alert.informativeText = L10n.text("ttFile.saveName.message")
        alert.addButton(withTitle: L10n.text("ttFile.saveName.save"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        let textField = NSTextField(string: configuration.record.name)
        textField.placeholderString = L10n.text("ttFile.saveName.placeholder")
        textField.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = textField

        guard alert.runModal() == .alertFirstButtonReturn else {
            return false
        }

        let name = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.isEmpty == false else {
            presentErrorAlert(
                title: L10n.text("savedServers.alert.error.title"),
                message: L10n.text("ttFile.saveName.emptyName")
            )
            return false
        }

        do {
            var record = configuration.record
            record.name = name
            try passwordStore.setPassword(configuration.password, for: record.id)
            try passwordStore.setChannelPassword(configuration.initialChannelPassword, for: record.id)
            if record.encrypted && !configuration.clientPrivateKeyPEM.isEmpty {
                try passwordStore.setClientPrivateKey(configuration.clientPrivateKeyPEM, for: record.id)
            }
            store.add(record)
            store.setSelectedServer(id: record.id)
            store.flushPendingChanges()
            pendingUnsavedServerConfiguration = nil
            return true
        } catch {
            presentErrorAlert(
                title: L10n.text("savedServers.alert.error.title"),
                message: error.localizedDescription
            )
            return false
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

extension AppDelegate: TeamTalkConnectionControllerDelegate {
    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didUpdateSession session: ConnectedServerSession) {
        let previousHistory = session.sessionHistory.count < lastObservedSessionHistory.count
            ? []
            : lastObservedSessionHistory
        handleBackgroundSessionHistory(previousEntries: previousHistory, session: session)
        lastObservedSessionHistory = session.sessionHistory
        menuState.setAdministrator(session.isAdministrator)
        menuState.setCanSendBroadcast(session.canSendBroadcast)
        menuState.setCanBanUsers(session.canBanUsers)
        menuState.setCanKickUsers(session.canKickUsers)
        menuState.setNicknameLocked(session.isNicknameLocked)
        menuState.setStatusLocked(session.isStatusLocked)
        showConnectedServerWindow(session: session)

        // Auto-restart recording when joining a new channel
        let previousChannelID = lastObservedChannelID
        lastObservedChannelID = session.currentChannelID
        if session.currentChannelID > 0,
           session.currentChannelID != previousChannelID,
           !session.recordingActive,
           preferencesStore.preferences.autoRestartRecording,
           preferencesStore.preferences.lastRecordingWasActive,
           // Don't auto-restart into a channel that forbids recording.
           connectionController.isRecordingAllowedInCurrentChannel(),
           let folderURL = preferencesStore.resolveRecordingFolderURL() {
            // Restore the mode that was actually in use (single-file, separate, or both);
            // fall back to the preference only if we somehow have no recorded mode.
            let savedMode = preferencesStore.preferences.lastActiveRecordingMode
            let restartMode = savedMode != 0 ? savedMode : preferencesStore.preferences.recordingMode
            startRecordingToFolder(folderURL, mode: restartMode)
        }

        if privateMessagesWindowController != nil {
            showPrivateMessagesWindow(session: session, select: nil, activate: false)
        }
        if channelFilesWindowController != nil {
            if session.currentChannelID > 0 {
                showChannelFilesWindow(session: session, activate: false)
            } else {
                closeChannelFilesWindow()
            }
        }
        if connectedUsersWindowController?.window?.isVisible == true {
            connectedUsersViewController?.update(users: allConnectedUsers(in: session))
        }
        if let userInfoUserID, userInfoWindowController != nil {
            let user = allConnectedUsers(in: session).first(where: { $0.id == userInfoUserID })
            userInfoViewController?.update(user: user)
            userInfoWindowController?.window?.title = user.map {
                L10n.format("userInfo.window.title.withName", $0.displayName)
            } ?? L10n.text("userInfo.window.title")
        }
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didUpdateAudioRuntime update: ConnectedServerAudioRuntimeUpdate) {
        connectedServerViewController?.applyAudioRuntimeUpdate(update)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didUpdateActiveTransfers transfers: [FileTransferProgress], currentChannelID: Int32) {
        channelFilesViewController?.updateActiveTransfers(transfers, currentChannelID: currentChannelID)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didDisconnectWithMessage message: String?) {
        releaseRecordingFolderAccess()
        activeRecordingMode = 0
        lastObservedChannelID = 0
        lastObservedSessionHistory = []
        let shouldShowAlert = message
        closeUserAccountsWindow()
        closeBannedUsersWindow()
        closeUserInfoWindow()
        closeConnectedUsersWindow()
        showSavedServersWindow()

        if let shouldShowAlert {
            presentDisconnectedAlert(message: shouldShowAlert)
        }
    }

    func teamTalkConnectionControllerDidStartReconnecting(_ controller: TeamTalkConnectionController) {
        connectedServerViewController?.showReconnecting()
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didFinishFileTransfer fileName: String, isDownload: Bool, success: Bool) {
        if let vc = channelFilesViewController, channelFilesWindowController?.window?.isVisible == true {
            vc.announceTransferResult(fileName: fileName, isDownload: isDownload, success: success)
        } else {
            // Announce in main window
            let key: String
            if success {
                key = isDownload ? "files.transfer.downloaded" : "files.transfer.uploaded"
            } else {
                key = isDownload ? "files.transfer.downloadFailed" : "files.transfer.uploadFailed"
            }
            let message = L10n.format(key, fileName)
            let element: Any = NSApp.accessibilityWindow() ?? savedServersWindowController?.window as Any
            NSAccessibility.post(
                element: element,
                notification: .announcementRequested,
                userInfo: [
                    NSAccessibility.NotificationUserInfoKey.announcement: message,
                    NSAccessibility.NotificationUserInfoKey.priority: NSAccessibilityPriorityLevel.high.rawValue
                ]
            )
        }
    }

    func teamTalkConnectionController(
        _ controller: TeamTalkConnectionController,
        didRequestPrivateMessagesWindowFor userID: Int32?,
        reason: PrivateMessagesPresentationReason
    ) {
        guard let session = controller.sessionSnapshot else {
            return
        }
        let isWindowVisible = privateMessagesWindowController?.window?.isVisible == true

        switch reason {
        case .userInitiated:
            showPrivateMessagesWindow(session: session, select: userID, activate: true)
        case .incomingMessage:
            if isWindowVisible {
                showPrivateMessagesWindow(session: session, select: nil, activate: false)
            } else {
                showPrivateMessagesWindow(session: session, select: userID, activate: false)
            }
        }
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didReceiveIncomingTextMessage event: IncomingTextMessageEvent) {
        handleBackgroundIncomingTextMessage(event)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didReceiveServerStatistics stats: ServerStatistics) {
        statsViewController?.update(stats: stats)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didReceiveUserAccounts accounts: [UserAccountProperties]) {
        userAccountsViewController?.update(accounts: accounts)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didReceiveBannedUsers bans: [BannedUserProperties]) {
        bannedUsersViewController?.update(bans: bans)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didUpdateMediaStreamingProgress progress: MediaStreamingProgress) {
        menuState.setMediaStreamingActive(progress.isActive)
        if progress.isActive {
            menuState.setMediaStreamingLive(progress.sourceKind.pauseMutesSource)
            menuState.setMediaStreamingPaused(progress.isPaused)
        }
        connectedServerViewController?.applyMediaStreamingProgress(progress)
    }

    func teamTalkConnectionController(_ controller: TeamTalkConnectionController, didUpdateVideoDisplay state: VideoDisplayState) {
        connectedServerViewController?.applyVideoDisplay(state)
    }
}

extension AppDelegate: SPUUpdaterDelegate {
    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let includeBeta = MainActor.assumeIsolated {
            preferencesStore.preferences.includeBetaUpdates
        }
        return includeBeta ? ["beta"] : []
    }

    /// Sparkle relaunches the app without preserving `-profile <slug>`. Stash a
    /// one-shot token so the relaunched process can rebind to this profile
    /// instead of falling back to Default. No-op for the default profile.
    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        // Sparkle calls its delegate on the main thread.
        MainActor.assumeIsolated {
            ProfileContext.recordPendingHandoff(slug: ProfileContext.current.slug, suppressAutoConnect: false)
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    // Allow notifications to display even when the app is in the foreground
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard menuState.mode == .connectedServer else { return true }
        disconnectServer()
        return false
    }
}

/// Watches the media-stream URL field so the prompt's Start button can follow
/// what it holds. A combo box needs both callbacks: typing (and pasting, and
/// the inline completion) arrives as a text change, while picking a recent
/// address off the list only arrives as a selection change.
private final class MediaStreamURLFieldWatcher: NSObject, NSComboBoxDelegate {
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init()
    }

    func controlTextDidChange(_ obj: Notification) {
        onChange()
    }

    /// Sent BEFORE the combo box adopts the picked value, so the check is
    /// deferred by one runloop pass — reading stringValue here still returns
    /// the text the field had a moment ago.
    func comboBoxSelectionDidChange(_ notification: Notification) {
        DispatchQueue.main.async { [onChange] in onChange() }
    }
}

private extension AppDelegate {
    func flattenedUsers(in channels: [ConnectedServerChannel]) -> [ConnectedServerUser] {
        channels.flatMap { $0.users + flattenedUsers(in: $0.children) }
    }

    /// Every user connected to the server, including those not in any channel
    /// (which have no node in the channel tree). Feeds the Connected Users window.
    func allConnectedUsers(in session: ConnectedServerSession) -> [ConnectedServerUser] {
        flattenedUsers(in: session.rootChannels) + session.usersWithoutChannel
    }
}
/// Selection model for the media-stream source picker. A plain button that
/// pops a standalone NSMenu (devices, VoiceOver, an Application submenu) —
/// the pattern VoiceOver navigates natively, mirroring Mixer's source menus.
/// (An NSPopUpButton with submenus is NOT VoiceOver-navigable: VO announces a
/// "pop up button group" and the submenu items can't be chosen.) Retained by
/// the sheet-completion closure (menu-item targets are weak).

