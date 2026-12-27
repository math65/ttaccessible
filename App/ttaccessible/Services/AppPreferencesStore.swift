//
//  AppPreferencesStore.swift
//  ttaccessible
//
//  Created by Mathieu Martin on 17/03/2026.
//

import AppKit
import Combine
import Foundation

final class AppPreferencesStore: ObservableObject {
    private enum Keys {
        static let preferences = "appPreferences.value"
        static let audioDeviceCatalog = "audioDeviceCatalog.cache"
    }

    @Published private(set) var preferences: AppPreferences

    private let userDefaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var pendingPersistWorkItem: DispatchWorkItem?

    init(userDefaults: UserDefaults = ProfileContext.current.userDefaults) {
        self.userDefaults = userDefaults

        if let data = userDefaults.data(forKey: Keys.preferences),
           let decoded = try? decoder.decode(AppPreferences.self, from: data) {
            preferences = decoded
        } else {
            preferences = AppPreferences()
        }
        L10n.configure(languagePreference: preferences.languagePreference)
        // One-time upgrade of device prefs persisted with the old unstable SDK
        // identifier ("legacy:<nDeviceID>") to the stable CoreAudio UID, so the
        // picker, the binding layer, and the saved preference all agree and the
        // selected device survives restarts / hot-plug. Runs before the
        // SoundPlayer setup below so it picks up the upgraded output ID.
        migrateAudioDevicePreferencesToStableUIDs()
        // One-time import of the push-to-talk key the removed KeyboardShortcuts
        // library stored: without it a configured PTT silently degrades to
        // always-on transmission after the update.
        migrateLegacyPushToTalkKeyIfNeeded()
        SoundPlayer.shared.isEnabled = preferences.soundNotificationsEnabled
        SoundPlayer.shared.setGains(effectsDB: preferences.soundEffectsGainDB, masterDB: preferences.outputGainDB)
        SoundPlayer.shared.loadPack(preferences.soundPack)
        SoundPlayer.shared.disabledSounds = preferences.disabledSoundEvents
        SoundPlayer.shared.updateOutputDevice(
            persistentID: preferences.preferredOutputDevice.persistentID,
            displayName: preferences.preferredOutputDevice.displayName
        )
    }

    /// Upgrade any device preference still keyed by the legacy unstable SDK
    /// identifier ("legacy:<nDeviceID>", or any value that is not a current
    /// CoreAudio UID) to the stable `kAudioDevicePropertyDeviceUID`, matched by
    /// the saved display name. A device that isn't currently present is left
    /// untouched — the resolver's name fallback still binds it, and it upgrades
    /// on a future launch when it's plugged in. Idempotent.
    private func migrateAudioDevicePreferencesToStableUIDs() {
        let inputs = InputAudioDeviceResolver.availableInputDevices().map { (uid: $0.uid, name: $0.name) }
        let outputs = InputAudioDeviceResolver.availableOutputDevices().map { (uid: $0.uid, name: $0.name) }

        func upgraded(_ preference: AudioDevicePreference, in devices: [(uid: String, name: String)]) -> AudioDevicePreference? {
            // Only real device selections — skip system-default and the no-output sentinel.
            guard preference.usesSystemDefault == false,
                  preference.usesNoOutput == false,
                  let persistentID = preference.persistentID else {
                return nil
            }
            // Already a valid current UID → nothing to do (idempotent).
            if devices.contains(where: { $0.uid == persistentID }) {
                return nil
            }
            // Resolve by the saved display name; leave untouched if the device
            // isn't present right now.
            guard let displayName = preference.displayName,
                  let match = devices.first(where: { $0.name.localizedCaseInsensitiveCompare(displayName) == .orderedSame }) else {
                return nil
            }
            return AudioDevicePreference(persistentID: match.uid, displayName: match.name)
        }

        var updated = preferences
        var changed = false

        if let newInput = upgraded(preferences.preferredInputDevice, in: inputs),
           let newID = newInput.persistentID {
            let oldID = preferences.preferredInputDevice.persistentID
            updated.preferredInputDevice = newInput
            // Carry any per-device advanced-input profile over to the new UID key.
            if let oldID, oldID != newID,
               let profile = updated.advancedInputAudioProfiles.profilesByDeviceID.removeValue(forKey: oldID) {
                updated.advancedInputAudioProfiles.profilesByDeviceID[newID] = profile
            }
            changed = true
        }
        if let newOutput = upgraded(preferences.preferredOutputDevice, in: outputs) {
            updated.preferredOutputDevice = newOutput
            changed = true
        }

        guard changed else { return }
        preferences = updated
        persist(updated)
        AudioLogger.log("migrateAudioDevicePreferences: upgraded legacy device ID(s) to CoreAudio UID(s)")
    }

    /// Last device catalog persisted from a successful scan. Used to populate the
    /// Audio preferences pickers instantly on launch while a fresh CoreAudio scan
    /// runs in the background — the picker no longer shows a bare "System
    /// Default" while the scan completes.
    func cachedAudioDeviceCatalog() -> AudioDeviceCatalog? {
        guard let data = userDefaults.data(forKey: Keys.audioDeviceCatalog) else { return nil }
        return try? decoder.decode(AudioDeviceCatalog.self, from: data)
    }

    func storeCachedAudioDeviceCatalog(_ catalog: AudioDeviceCatalog) {
        guard catalog != .empty, let data = try? encoder.encode(catalog) else { return }
        userDefaults.set(data, forKey: Keys.audioDeviceCatalog)
    }

    func updateDefaultNickname(_ nickname: String) {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return
        }
        mutate { $0.defaultNickname = trimmed }
    }

    func updateDefaultStatusMessage(_ message: String) {
        mutate { $0.defaultStatusMessage = message.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func updateDefaultGender(_ gender: TeamTalkGender) {
        mutate { $0.defaultGender = gender }
    }

    func updateAutoAwayTimeoutMinutes(_ minutes: Int) {
        mutate { $0.autoAwayTimeoutMinutes = AppPreferences.clampAutoAwayTimeoutMinutes(minutes) }
    }

    func updateAutoAwayStatusMessage(_ message: String) {
        mutate { $0.autoAwayStatusMessage = message.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func updatePrefersAutomaticTeamTalkConfigDetection(_ enabled: Bool) {
        mutate { $0.prefersAutomaticTeamTalkConfigDetection = enabled }
    }

    func updateUseRelativeTimestamps(_ enabled: Bool) {
        mutate { $0.useRelativeTimestamps = enabled }
    }

    func updateVideoPanelExpanded(_ expanded: Bool) {
        mutate { $0.videoPanelExpanded = expanded }
    }

    func updateAutoCheckForUpdates(_ enabled: Bool) {
        mutate { $0.autoCheckForUpdates = enabled }
    }

    func updateIncludeBetaUpdates(_ enabled: Bool) {
        mutate { $0.includeBetaUpdates = enabled }
    }

    func updateLanguagePreference(_ languagePreference: AppLanguagePreference) {
        L10n.configure(languagePreference: languagePreference)
        mutate { $0.languagePreference = languagePreference }
    }

    /// Nickname, username, or both — applied live by the AppDelegate sink that
    /// forwards it to the connection controller.
    func updateUserNameDisplayStyle(_ style: AppPreferences.UserNameDisplayStyle) {
        mutate { $0.userNameDisplayStyle = style }
    }

    func markInitialLanguageChosen() {
        mutate { $0.hasChosenInitialLanguage = true }
    }

    func updateLastRecordingWasActive(_ active: Bool) {
        mutate { $0.lastRecordingWasActive = active }
    }

    func updateLastActiveRecordingMode(_ mode: Int) {
        mutate { $0.lastActiveRecordingMode = mode }
    }

    func updateAutoRestartRecording(_ enabled: Bool) {
        mutate { $0.autoRestartRecording = enabled }
    }

    func updatePreferredInputDevice(_ preference: AudioDevicePreference) {
        mutate { $0.preferredInputDevice = preference }
    }

    func updatePreferredOutputDevice(_ preference: AudioDevicePreference) {
        mutate { $0.preferredOutputDevice = preference }
        // Keep notification sounds on the same output device as TeamTalk audio.
        SoundPlayer.shared.updateOutputDevice(
            persistentID: preference.persistentID,
            displayName: preference.displayName
        )
    }

    func advancedInputAudio(for deviceID: String?) -> AdvancedInputAudioPreferences {
        guard let deviceID, deviceID.isEmpty == false else {
            return preferences.advancedInputAudioProfiles.fallbackProfile ?? AdvancedInputAudioPreferences()
        }
        return preferences.advancedInputAudioProfiles.profilesByDeviceID[deviceID]
            ?? preferences.advancedInputAudioProfiles.fallbackProfile
            ?? AdvancedInputAudioPreferences()
    }

    func updateAdvancedInputAudio(_ preferences: AdvancedInputAudioPreferences, for deviceID: String?) {
        mutate {
            guard let deviceID, deviceID.isEmpty == false else {
                $0.advancedInputAudioProfiles.fallbackProfile = preferences
                return
            }
            $0.advancedInputAudioProfiles.profilesByDeviceID[deviceID] = preferences
        }
    }

    func clearAdvancedInputAudioFallbackProfile() {
        mutate { $0.advancedInputAudioProfiles.fallbackProfile = nil }
    }

    /// Which physical output channels the mix plays on for a given output device
    /// (keyed by its stable CoreAudio UID). Unknown device → `.auto` (1/2).
    func outputChannelSelection(for deviceUID: String?) -> OutputChannelSelection {
        guard let deviceUID, deviceUID.isEmpty == false else { return .auto }
        return preferences.outputChannelSelections[deviceUID] ?? .auto
    }

    func updateOutputChannelSelection(_ selection: OutputChannelSelection, for deviceUID: String?) {
        guard let deviceUID, deviceUID.isEmpty == false else { return }
        mutate { $0.outputChannelSelections[deviceUID] = selection }
    }

    func updateVoiceOverChannelMessagesEnabled(_ enabled: Bool) {
        mutate { $0.voiceOverAnnouncements.channelMessagesEnabled = enabled }
    }

    func updateVoiceOverPrivateMessagesEnabled(_ enabled: Bool) {
        mutate { $0.voiceOverAnnouncements.privateMessagesEnabled = enabled }
    }

    func updateVoiceOverBroadcastMessagesEnabled(_ enabled: Bool) {
        mutate { $0.voiceOverAnnouncements.broadcastMessagesEnabled = enabled }
    }

    func updateVoiceOverSessionHistoryEnabled(_ enabled: Bool) {
        mutate { $0.voiceOverAnnouncements.sessionHistoryEnabled = enabled }
    }

    func updateDisabledSessionHistoryKinds(_ kinds: Set<SessionHistoryEntry.Kind>) {
        mutate { $0.voiceOverAnnouncements.disabledSessionHistoryKinds = kinds }
    }

    func updateSessionHistoryKindEnabled(_ kind: SessionHistoryEntry.Kind, _ enabled: Bool) {
        mutate {
            if enabled {
                $0.voiceOverAnnouncements.disabledSessionHistoryKinds.remove(kind)
            } else {
                $0.voiceOverAnnouncements.disabledSessionHistoryKinds.insert(kind)
            }
        }
    }

    func mutateMicrophoneLimiterEnabled(_ enabled: Bool) {
        mutate { $0.microphoneLimiterEnabled = enabled }
    }

    func updateInputGainDB(_ value: Double) {
        mutate { $0.inputGainDB = AppPreferences.clampGainDB(value) }
    }

    func updateOutputGainDB(_ value: Double) {
        let clamped = AppPreferences.clampGainDB(value)
        mutate { $0.outputGainDB = clamped }
        // Master volume also scales the app sound effects.
        SoundPlayer.shared.setMasterGainDB(clamped)
    }

    func updateMediaGainDB(_ value: Double) {
        mutate { $0.mediaGainDB = AppPreferences.clampGainDB(value) }
    }

    func updateSoundEffectsGainDB(_ value: Double) {
        let clamped = AppPreferences.clampGainDB(value)
        mutate { $0.soundEffectsGainDB = clamped }
        SoundPlayer.shared.setEffectsGainDB(clamped)
    }

    func updateSavedServersSortField(_ field: AppPreferences.SavedServersSortField) {
        mutate { $0.savedServersSort.field = field }
    }

    func updateSavedServersSortAscending(_ ascending: Bool) {
        mutate { $0.savedServersSort.ascending = ascending }
    }

    func updateAutoJoinRootChannel(_ enabled: Bool) {
        mutate { $0.autoJoinRootChannel = enabled }
    }

    func updateAutoReconnect(_ enabled: Bool) {
        mutate { $0.autoReconnect = enabled }
    }

    func updateRejoinLastChannelOnReconnect(_ enabled: Bool) {
        mutate { $0.rejoinLastChannelOnReconnect = enabled }
    }

    func updateConnectToLastServerOnLaunch(_ enabled: Bool) {
        mutate { $0.connectToLastServerOnLaunch = enabled }
    }

    func updateSubscribeBroadcastMessages(_ enabled: Bool) {
        mutate { $0.subscribeBroadcastMessages = enabled }
    }

    func updateSubscriptionEnabledByDefault(_ enabled: Bool, for option: UserSubscriptionOption) {
        mutate { $0.setSubscriptionEnabledByDefault(enabled, for: option) }
    }

    func updateSoundNotificationsEnabled(_ enabled: Bool) {
        mutate { $0.soundNotificationsEnabled = enabled }
        SoundPlayer.shared.isEnabled = enabled
    }

    func updateLastVoiceTransmissionEnabled(_ enabled: Bool) {
        mutate { $0.lastVoiceTransmissionEnabled = enabled }
    }

    func updateBackgroundAnnouncementMode(_ mode: BackgroundMessageAnnouncementMode, for type: BackgroundMessageAnnouncementType) {
        mutate { $0.setBackgroundAnnouncementMode(mode, for: type) }
    }

    func updateUseGlobalAnnouncementMode(_ value: Bool) {
        mutate { $0.useGlobalAnnouncementMode = value }
    }

    func updateGlobalAnnouncementMode(_ mode: BackgroundMessageAnnouncementMode) {
        mutate { $0.globalAnnouncementMode = mode.normalizedForBackground }
    }

    func updateMacOSTTSVoiceIdentifier(_ identifier: String?) {
        mutate { $0.setMacOSTTSVoiceIdentifier(identifier) }
    }

    func updateMacOSTTSSpeechRate(_ value: Double) {
        mutate { $0.setMacOSTTSSpeechRate(value) }
    }

    func updateMacOSTTSVolume(_ value: Double) {
        mutate { $0.setMacOSTTSVolume(value) }
    }

    func updateRecordingFolderBookmark(_ bookmark: Data?) {
        mutate { $0.recordingFolderBookmark = bookmark }
    }

    func updateRecordingAudioFileFormat(_ format: Int) {
        mutate { $0.recordingAudioFileFormat = format }
    }

    func updateRecordingMode(_ mode: Int) {
        mutate { $0.recordingMode = mode }
    }

    func updateSoundPack(_ pack: String) {
        mutate { $0.soundPack = pack }
        SoundPlayer.shared.loadPack(pack)
    }

    func mutateSkipKickConfirmation(_ enabled: Bool) {
        mutate { $0.skipKickConfirmation = enabled }
    }

    func mutateAdaptiveJitterBuffer(_ enabled: Bool) {
        mutate { $0.adaptiveJitterBuffer = enabled }
    }

    func mutateChannelSortMode(_ mode: AppPreferences.ChannelSortMode) {
        mutate { $0.channelSortMode = mode }
    }

    func mutateStartWithMicrophoneMuted(_ enabled: Bool) {
        mutate { $0.startWithMicrophoneMuted = enabled }
    }

    func mutateMicrophoneMode(_ mode: AppPreferences.MicrophoneMode) {
        mutate { $0.microphoneMode = mode }
    }

    func mutatePushToTalkBeepEnabled(_ enabled: Bool) {
        mutate { $0.pushToTalkBeepEnabled = enabled }
    }

    func mutatePushToTalkKey(_ binding: HotkeyBinding?) {
        mutate { $0.pushToTalkKey = binding }
    }

    func mutatePushToTalkGlobal(_ global: Bool) {
        mutate { $0.pushToTalkGlobal = global }
    }

    func mutateMuteHotkeyGlobal(_ global: Bool) {
        mutate { $0.muteHotkeyGlobal = global }
    }

    func mutateMuteHotkeyBinding(_ binding: HotkeyBinding?) {
        mutate { $0.muteHotkeyBinding = binding }
    }

    /// One-time import of the KeyboardShortcuts library's stored push-to-talk
    /// key ("KeyboardShortcuts_pushToTalk", a JSON blob of carbon key code +
    /// carbon modifiers). Runs once ever — the marker is set even when there
    /// is nothing to import, so a user who later clears their PTT key isn't
    /// re-migrated on every launch.
    private func migrateLegacyPushToTalkKeyIfNeeded() {
        guard preferences.didMigrateLegacyPushToTalkKey == false else { return }
        preferences.didMigrateLegacyPushToTalkKey = true
        defer { persist(preferences) }

        guard preferences.pushToTalkKey == nil else { return }
        let legacyKey = "KeyboardShortcuts_pushToTalk"
        let json: Data?
        if let data = userDefaults.data(forKey: legacyKey) {
            json = data
        } else if let string = userDefaults.string(forKey: legacyKey) {
            json = string.data(using: .utf8)
        } else {
            json = nil
        }
        guard let json,
              let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let carbonKeyCode = object["carbonKeyCode"] as? Int else {
            return
        }
        let carbonModifiers = object["carbonModifiers"] as? Int ?? 0
        var modifiers: NSEvent.ModifierFlags = []
        if carbonModifiers & 0x0100 != 0 { modifiers.insert(.command) }   // cmdKey
        if carbonModifiers & 0x0200 != 0 { modifiers.insert(.shift) }     // shiftKey
        if carbonModifiers & 0x0800 != 0 { modifiers.insert(.option) }    // optionKey
        if carbonModifiers & 0x1000 != 0 { modifiers.insert(.control) }   // controlKey
        preferences.pushToTalkKey = HotkeyBinding(
            keyCode: carbonKeyCode,
            modifiers: modifiers,
            keyLabel: KeyCodeResolver.label(forKeyCode: carbonKeyCode)
        )
        AudioLogger.log("[Hotkey] migrated legacy push-to-talk key: %@",
                        preferences.pushToTalkKey?.displayString ?? "?")
    }

    func mutateUserVolumeMemoryMode(_ mode: AppPreferences.UserVolumeMemoryMode) {
        mutate { $0.userVolumeMemoryMode = mode }
    }

    func mutateDeviceStreamLastDeviceUID(_ uid: String?) {
        mutate { $0.deviceStreamLastDeviceUID = uid }
    }

    /// Remember the last streamed capture source and put it at the top of the recently used
    /// ones; devices also keep the legacy UID key in sync so older builds retain their
    /// preselection.
    func mutateDeviceStreamLastSource(_ spec: DeviceStreamCaptureSpec) {
        mutate { preferences in
            // Read before the last source is overwritten: it seeds the list the first time.
            preferences.deviceStreamRecentSources = StreamSourceCatalog.recentTokens(
                preferences.recentDeviceStreamSources, afterStreaming: spec.persistenceToken)
            preferences.deviceStreamLastSource = spec.persistenceToken
            if case .inputDevice(let device) = spec {
                preferences.deviceStreamLastDeviceUID = device.uid
            }
        }
    }

    /// Promote a stream URL to the top of the recent list. Called only once the
    /// address has been accepted, so a typo never joins the list.
    func rememberMediaStreamURL(_ url: String) {
        mutate { preferences in
            preferences.mediaStreamRecentURLs = AppPreferences.clampRecentMediaStreamURLs(
                [url] + preferences.mediaStreamRecentURLs
            )
        }
    }

    func clearMediaStreamRecentURLs() {
        mutate { $0.mediaStreamRecentURLs = [] }
    }

    func updateDisabledSoundEvents(_ disabled: Set<NotificationSound>) {
        mutate { $0.disabledSoundEvents = disabled }
        SoundPlayer.shared.disabledSounds = disabled
    }

    func resolveRecordingFolderURL() -> URL? {
        guard let bookmark = preferences.recordingFolderBookmark else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            if let fresh = try? url.bookmarkData(options: .withSecurityScope) {
                updateRecordingFolderBookmark(fresh)
            }
        }
        return url
    }

    func makeConnectionStore(onSubscriptionPreferencesChanged: ((UserSubscriptionOption) -> Void)? = nil) -> ConnectionPreferencesStore {
        ConnectionPreferencesStore(rootStore: self, onSubscriptionPreferencesChanged: onSubscriptionPreferencesChanged)
    }

    func makeAudioStore(
        connectionController: TeamTalkConnectionController,
        advancedSettingsStore: AdvancedMicrophoneSettingsStore
    ) -> AudioPreferencesStore {
        AudioPreferencesStore(
            rootStore: self,
            connectionController: connectionController,
            advancedSettingsStore: advancedSettingsStore
        )
    }

    func makeNotificationsStore() -> NotificationsPreferencesStore {
        NotificationsPreferencesStore(rootStore: self)
    }

    func makeAccessibilityStore() -> AccessibilityPreferencesStore {
        AccessibilityPreferencesStore(rootStore: self)
    }

    func makeRecordingStore() -> RecordingPreferencesStore {
        RecordingPreferencesStore(rootStore: self)
    }

    private func mutate(_ mutation: (inout AppPreferences) -> Void) {
        var updated = preferences
        mutation(&updated)
        guard updated != preferences else {
            return
        }
        preferences = updated
        persist(updated)
    }

    private func persist(_ preferences: AppPreferences) {
        pendingPersistWorkItem?.cancel()
        let snapshot = preferences
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let data = try? self.encoder.encode(snapshot) else {
                return
            }
            self.userDefaults.set(data, forKey: Keys.preferences)
        }
        pendingPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: workItem)
    }

    /// Cancel any pending debounced write and persist the current preferences
    /// immediately. Used before duplicating the current profile so the copy
    /// captures the very latest edits instead of a value up to ~150 ms stale.
    func flushPendingChanges() {
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
        guard let data = try? encoder.encode(preferences) else { return }
        userDefaults.set(data, forKey: Keys.preferences)
    }
}

@MainActor
final class ConnectionPreferencesStore: ObservableObject {
    struct State: Equatable {
        var defaultNickname: String
        var defaultStatusMessage: String
        var defaultGender: TeamTalkGender
        var autoAwayTimeoutMinutes: Int
        var autoAwayStatusMessage: String
        var autoJoinRootChannel: Bool
        var autoReconnect: Bool
        var rejoinLastChannelOnReconnect: Bool
        var connectToLastServerOnLaunch: Bool
        var subscriptions: [UserSubscriptionOption: Bool]
        var skipKickConfirmation: Bool
        var adaptiveJitterBuffer: Bool
        var channelSortMode: AppPreferences.ChannelSortMode
        var startWithMicrophoneMuted: Bool
        var userNameDisplayStyle: AppPreferences.UserNameDisplayStyle
    }

    @Published private(set) var state: State

    private let rootStore: AppPreferencesStore
    private let onSubscriptionPreferencesChanged: ((UserSubscriptionOption) -> Void)?
    private var cancellables = Set<AnyCancellable>()

    init(rootStore: AppPreferencesStore, onSubscriptionPreferencesChanged: ((UserSubscriptionOption) -> Void)? = nil) {
        self.rootStore = rootStore
        self.onSubscriptionPreferencesChanged = onSubscriptionPreferencesChanged
        self.state = Self.makeState(from: rootStore.preferences)

        rootStore.$preferences
            .map(Self.makeState)
            .removeDuplicates()
            .sink { [weak self] state in
                self?.state = state
            }
            .store(in: &cancellables)
    }

    func updateDefaultNickname(_ nickname: String) {
        rootStore.updateDefaultNickname(nickname)
    }

    func updateDefaultStatusMessage(_ message: String) {
        rootStore.updateDefaultStatusMessage(message)
    }

    func updateDefaultGender(_ gender: TeamTalkGender) {
        rootStore.updateDefaultGender(gender)
    }

    func updateAutoAwayTimeoutMinutes(_ minutes: Int) {
        rootStore.updateAutoAwayTimeoutMinutes(minutes)
    }

    func updateAutoAwayStatusMessage(_ message: String) {
        rootStore.updateAutoAwayStatusMessage(message)
    }

    func updateAutoJoinRootChannel(_ enabled: Bool) {
        rootStore.updateAutoJoinRootChannel(enabled)
    }

    func updateAutoReconnect(_ enabled: Bool) {
        rootStore.updateAutoReconnect(enabled)
    }

    func updateRejoinLastChannelOnReconnect(_ enabled: Bool) {
        rootStore.updateRejoinLastChannelOnReconnect(enabled)
    }

    func updateConnectToLastServerOnLaunch(_ enabled: Bool) {
        rootStore.updateConnectToLastServerOnLaunch(enabled)
    }

    func updateSkipKickConfirmation(_ enabled: Bool) {
        rootStore.mutateSkipKickConfirmation(enabled)
    }

    func updateAdaptiveJitterBuffer(_ enabled: Bool) {
        rootStore.mutateAdaptiveJitterBuffer(enabled)
    }

    func updateChannelSortMode(_ mode: AppPreferences.ChannelSortMode) {
        rootStore.mutateChannelSortMode(mode)
    }

    func updateStartWithMicrophoneMuted(_ enabled: Bool) {
        rootStore.mutateStartWithMicrophoneMuted(enabled)
    }

    func updateUserNameDisplayStyle(_ style: AppPreferences.UserNameDisplayStyle) {
        rootStore.updateUserNameDisplayStyle(style)
    }

    func isSubscriptionEnabledByDefault(_ option: UserSubscriptionOption) -> Bool {
        state.subscriptions[option] ?? false
    }

    func updateSubscriptionEnabledByDefault(_ enabled: Bool, for option: UserSubscriptionOption) {
        rootStore.updateSubscriptionEnabledByDefault(enabled, for: option)
        onSubscriptionPreferencesChanged?(option)
    }

    private static func makeState(from preferences: AppPreferences) -> State {
        State(
            defaultNickname: preferences.defaultNickname,
            defaultStatusMessage: preferences.defaultStatusMessage,
            defaultGender: preferences.defaultGender,
            autoAwayTimeoutMinutes: preferences.autoAwayTimeoutMinutes,
            autoAwayStatusMessage: preferences.autoAwayStatusMessage,
            autoJoinRootChannel: preferences.autoJoinRootChannel,
            autoReconnect: preferences.autoReconnect,
            rejoinLastChannelOnReconnect: preferences.rejoinLastChannelOnReconnect,
            connectToLastServerOnLaunch: preferences.connectToLastServerOnLaunch,
            subscriptions: Dictionary(
                uniqueKeysWithValues: UserSubscriptionOption.allCases.map { option in
                    (option, preferences.isSubscriptionEnabledByDefault(option))
                }
            ),
            skipKickConfirmation: preferences.skipKickConfirmation,
            adaptiveJitterBuffer: preferences.adaptiveJitterBuffer,
            channelSortMode: preferences.channelSortMode,
            startWithMicrophoneMuted: preferences.startWithMicrophoneMuted,
            userNameDisplayStyle: preferences.userNameDisplayStyle
        )
    }
}

@MainActor
final class AudioPreferencesStore: ObservableObject {
    struct State: Equatable {
        var preferredInputDevice: AudioDevicePreference
        var preferredOutputDevice: AudioDevicePreference
        var catalog: AudioDeviceCatalog
        var isCatalogLoading: Bool
        var lastErrorMessage: String?
        var advancedFeedbackMessage: String?
        var advancedErrorMessage: String?
        var microphoneMode: AppPreferences.MicrophoneMode
        var microphoneLimiterEnabled: Bool
        var pushToTalkBeepEnabled: Bool
        var pushToTalkKey: HotkeyBinding?
        var pushToTalkGlobal: Bool
        var muteHotkeyGlobal: Bool
        var muteHotkeyBinding: HotkeyBinding?
    }

    @Published private(set) var state: State

    private let rootStore: AppPreferencesStore
    private let connectionController: TeamTalkConnectionController
    private let advancedSettingsStore: AdvancedMicrophoneSettingsStore
    private var cancellables = Set<AnyCancellable>()
    private var hasPrepared = false
    private var isVisible = false
    private var applyWorkItem: DispatchWorkItem?
    // nil means "the applied audio state is unknown" — set after a failed apply
    // so the dedup guard in scheduleApplyAudioPreferencesIfNeeded never skips a
    // recovery re-selection (including re-picking the previously-applied device).
    private var lastAppliedInputPreference: AudioDevicePreference?
    private var lastAppliedOutputPreference: AudioDevicePreference?

    var advancedPreferences: AdvancedInputAudioPreferences {
        advancedSettingsStore.advancedPreferences
    }

    var presetOptions: [InputChannelPresetOption] {
        advancedSettingsStore.presetOptions
    }

    var isPreviewRunning: Bool {
        advancedSettingsStore.isPreviewRunning
    }

    var advancedDeviceInfo: InputAudioDeviceInfo? {
        advancedSettingsStore.deviceInfo
    }

    /// The CoreAudio output device the render engine will actually bind to, and
    /// the channel routing offered for it. Only devices with more than a single
    /// stereo pair get a routing picker — everything else has nothing to choose.
    @Published private(set) var outputDeviceInfo: InputAudioDeviceResolver.OutputAudioDeviceInfo?
    @Published private(set) var outputChannelOptions: [OutputChannelSelectionOption] = []
    /// Published rather than computed from the root store: the root store's
    /// preference changes don't drive this object's objectWillChange, so a
    /// computed value would leave the picker showing the previous routing.
    @Published private(set) var outputChannelSelection: OutputChannelSelection = .auto

    var offersOutputChannelSelection: Bool {
        (outputDeviceInfo?.outputChannels ?? 0) > 2
    }

    /// Deliberately `>= 2`, not `> 2` like the output side: this picker already
    /// existed (in the microphone block) and a plain stereo device has real
    /// choices on it — "Input 1 mono" for an XLR plugged into the left channel
    /// only, or the mono sum. Moving the control must not delete those.
    var offersInputChannelSelection: Bool {
        (advancedDeviceInfo?.inputChannels ?? 0) >= 2
    }

    func updateOutputChannelSelection(_ selection: OutputChannelSelection) {
        guard let uid = outputDeviceInfo?.uid else { return }
        outputChannelSelection = selection
        rootStore.updateOutputChannelSelection(selection, for: uid)
        // Applies live: the render engine remaps planes without reopening the
        // device, so a routing change is heard on the next buffer.
        connectionController.applyAudioPreferences(rootStore.preferences) { _ in }
    }

    /// The CoreAudio half: which output device the render engine will actually
    /// bind to for a given preference. Cheap enumeration, same as the input side
    /// does in AdvancedMicrophoneSettingsStore.refreshState.
    private func resolveOutputDevice(
        for preference: AudioDevicePreference
    ) -> InputAudioDeviceResolver.OutputAudioDeviceInfo? {
        if preference.usesNoOutput {
            return nil
        }
        if preference.usesSystemDefault {
            let devices = InputAudioDeviceResolver.availableOutputDevices()
            let defaultUID = InputAudioDeviceResolver.defaultOutputDeviceUID()
            return devices.first(where: { $0.uid == defaultUID }) ?? devices.first
        }
        return InputAudioDeviceResolver.resolveOutputDevice(
            persistentID: preference.persistentID,
            displayName: preference.displayName
        )
    }

    /// Re-resolve the bound output device (its UID keys the stored routing, its
    /// channel count sizes the option list), then ask
    /// `InputAudioDeviceResolver.outputChannelPickerState` what the picker should
    /// show for it. That second half is pure and unit-tested; this one is just
    /// the CoreAudio lookup and the assignment.
    ///
    /// ⚠️ `preferences` must be passed explicitly when called from the
    /// `rootStore.$preferences` sink. That publisher fires on *willSet*, so
    /// `rootStore.preferences` still holds the PREVIOUS value inside the sink —
    /// reading it there resolved the device the user just switched AWAY from,
    /// which is why the picker stayed hidden after selecting a 24-channel
    /// interface. (The input picker sidesteps this because updateSelectedDevices
    /// pokes AdvancedMicrophoneSettingsStore directly, after the write lands.)
    private func refreshOutputChannelState(preferences: AppPreferences? = nil) {
        let preferences = preferences ?? rootStore.preferences
        let resolved = resolveOutputDevice(for: preferences.preferredOutputDevice)

        outputDeviceInfo = resolved
        let state = InputAudioDeviceResolver.outputChannelPickerState(
            storedSelections: preferences.outputChannelSelections,
            deviceUID: resolved?.uid,
            channelCount: resolved?.outputChannels ?? 0
        )
        outputChannelOptions = state.options
        outputChannelSelection = state.selection
    }

    init(
        rootStore: AppPreferencesStore,
        connectionController: TeamTalkConnectionController,
        advancedSettingsStore: AdvancedMicrophoneSettingsStore
    ) {
        self.rootStore = rootStore
        self.connectionController = connectionController
        self.advancedSettingsStore = advancedSettingsStore
        self.lastAppliedInputPreference = rootStore.preferences.preferredInputDevice
        self.lastAppliedOutputPreference = rootStore.preferences.preferredOutputDevice
        self.state = State(
            preferredInputDevice: rootStore.preferences.preferredInputDevice,
            preferredOutputDevice: rootStore.preferences.preferredOutputDevice,
            // Seed from the last persisted scan so the pickers populate instantly;
            // a fresh background scan (see loadCatalogIfNeeded) replaces it.
            catalog: rootStore.cachedAudioDeviceCatalog() ?? .empty,
            isCatalogLoading: false,
            lastErrorMessage: nil,
            advancedFeedbackMessage: advancedSettingsStore.feedbackMessage,
            advancedErrorMessage: advancedSettingsStore.lastErrorMessage,
            microphoneMode: rootStore.preferences.microphoneMode,
            microphoneLimiterEnabled: rootStore.preferences.microphoneLimiterEnabled,
            pushToTalkBeepEnabled: rootStore.preferences.pushToTalkBeepEnabled,
            pushToTalkKey: rootStore.preferences.pushToTalkKey,
            pushToTalkGlobal: rootStore.preferences.pushToTalkGlobal,
            muteHotkeyGlobal: rootStore.preferences.muteHotkeyGlobal,
            muteHotkeyBinding: rootStore.preferences.muteHotkeyBinding
        )

        rootStore.$preferences
            .sink { [weak self] preferences in
                guard let self else { return }
                let input = preferences.preferredInputDevice
                let output = preferences.preferredOutputDevice
                let mode = preferences.microphoneMode
                let limiter = preferences.microphoneLimiterEnabled
                let beep = preferences.pushToTalkBeepEnabled
                let pttKey = preferences.pushToTalkKey
                let pttGlobal = preferences.pushToTalkGlobal
                let muteGlobal = preferences.muteHotkeyGlobal
                let muteBinding = preferences.muteHotkeyBinding
                if self.state.preferredInputDevice != input { self.state.preferredInputDevice = input }
                if self.state.preferredOutputDevice != output {
                    self.state.preferredOutputDevice = output
                    // A different output device has its own channel count and its
                    // own stored routing. Fed the sink's OWN value — see the
                    // willSet warning on refreshOutputChannelState.
                    self.refreshOutputChannelState(preferences: preferences)
                }
                if self.state.microphoneMode != mode { self.state.microphoneMode = mode }
                if self.state.microphoneLimiterEnabled != limiter { self.state.microphoneLimiterEnabled = limiter }
                if self.state.pushToTalkBeepEnabled != beep { self.state.pushToTalkBeepEnabled = beep }
                if self.state.pushToTalkKey != pttKey { self.state.pushToTalkKey = pttKey }
                if self.state.pushToTalkGlobal != pttGlobal { self.state.pushToTalkGlobal = pttGlobal }
                if self.state.muteHotkeyGlobal != muteGlobal { self.state.muteHotkeyGlobal = muteGlobal }
                if self.state.muteHotkeyBinding != muteBinding { self.state.muteHotkeyBinding = muteBinding }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            advancedSettingsStore.$feedbackMessage.removeDuplicates(),
            advancedSettingsStore.$lastErrorMessage.removeDuplicates()
        )
        .sink { [weak self] feedbackMessage, lastErrorMessage in
            guard let self else { return }
            self.state.advancedFeedbackMessage = feedbackMessage
            self.state.advancedErrorMessage = lastErrorMessage
        }
        .store(in: &cancellables)

        // Forward objectWillChange from advancedSettingsStore so SwiftUI picks up
        // changes to advancedPreferences, presetOptions, isPreviewRunning.
        advancedSettingsStore.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: AudioDeviceChangeMonitor.audioDevicesDidChange)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.handleAudioDeviceChange()
            }
            .store(in: &cancellables)
    }

    func prepareIfNeeded() {
        isVisible = true
        if catalogStale {
            catalogStale = false
            loadCatalogIfNeeded(forceRefresh: true)
            advancedSettingsStore.refresh()
            refreshOutputChannelState()
            hasPrepared = true
            return
        }
        guard hasPrepared == false else {
            return
        }
        hasPrepared = true
        loadCatalogIfNeeded(forceRefresh: false)
        advancedSettingsStore.refresh()
        refreshOutputChannelState()
    }

    func refreshIfVisible() {
        guard isVisible else {
            return
        }
        loadCatalogIfNeeded(forceRefresh: true)
        advancedSettingsStore.refresh()
        refreshOutputChannelState()
    }

    private var catalogStale = false
    private var deviceChangeRefreshWorkItem: DispatchWorkItem?

    private func handleAudioDeviceChange() {
        guard isVisible else {
            catalogStale = true
            return
        }
        // Debounced hardware handler refreshes the TeamTalk device cache; match that timing.
        deviceChangeRefreshWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.loadCatalogIfNeeded(forceRefresh: true)
            self?.advancedSettingsStore.refresh()
            self?.refreshOutputChannelState()
        }
        deviceChangeRefreshWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(600), execute: workItem)
    }

    func suspendWhenHidden() {
        isVisible = false
    }

    func warmup() {
        loadCatalogIfNeeded(forceRefresh: false)
    }

    func refreshDevices() {
        loadCatalogIfNeeded(forceRefresh: true)
        advancedSettingsStore.refresh()
    }

    func restartSoundSystem() {
        state.isCatalogLoading = true
        connectionController.restartSoundSystem { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.connectionController.refreshAvailableAudioDevices { [weak self] catalog in
                    guard let self else { return }
                    self.state.catalog = catalog
                    self.state.isCatalogLoading = false
                    self.state.lastErrorMessage = nil
                    self.hasLoadedFreshCatalog = true
                    self.rootStore.storeCachedAudioDeviceCatalog(catalog)
                    self.advancedSettingsStore.refresh()
                }
            case .failure(let error):
                self.state.isCatalogLoading = false
                self.state.lastErrorMessage = error.localizedDescription
            }
        }
    }

    func updateProcessingMode(_ mode: MicrophoneProcessingMode) {
        advancedSettingsStore.updateProcessingMode(mode)
    }

    func updateMicrophoneLimiterEnabled(_ enabled: Bool) {
        rootStore.mutateMicrophoneLimiterEnabled(enabled)
        // Heard at once, on the live microphone and in the preview.
        connectionController.applyMicrophoneLimiter(enabled)
        advancedSettingsStore.applyMicrophoneLimiterToPreview(enabled)
    }

    func updateMicrophoneMode(_ mode: AppPreferences.MicrophoneMode) {
        rootStore.mutateMicrophoneMode(mode)
    }

    var userVolumeMemoryMode: AppPreferences.UserVolumeMemoryMode {
        rootStore.preferences.userVolumeMemoryMode
    }

    func updateUserVolumeMemoryMode(_ mode: AppPreferences.UserVolumeMemoryMode) {
        rootStore.mutateUserVolumeMemoryMode(mode)
        // Apply live so a change takes effect without a reconnect.
        connectionController.updateUserVolumeMemoryMode(mode)
    }

    func updatePushToTalkBeepEnabled(_ enabled: Bool) {
        rootStore.mutatePushToTalkBeepEnabled(enabled)
    }

    func updatePushToTalkKey(_ binding: HotkeyBinding?) {
        rootStore.mutatePushToTalkKey(binding)
    }

    func updatePushToTalkGlobal(_ global: Bool) {
        rootStore.mutatePushToTalkGlobal(global)
    }

    func updateMuteHotkeyGlobal(_ global: Bool) {
        rootStore.mutateMuteHotkeyGlobal(global)
    }

    func updateMuteHotkeyBinding(_ binding: HotkeyBinding?) {
        rootStore.mutateMuteHotkeyBinding(binding)
    }

    func updatePreset(_ preset: InputChannelPreset) {
        advancedSettingsStore.updatePreset(preset)
    }

    func togglePreview() {
        advancedSettingsStore.togglePreview()
    }

    func stopPreview() {
        advancedSettingsStore.stopPreview()
    }

    func updateSelectedDevices(inputID: String, outputID: String) {
        let inputPreference = Self.preference(
            forPickerID: inputID, saved: state.preferredInputDevice, devices: state.catalog.inputDevices
        )
        let outputPreference = Self.preference(
            forPickerID: outputID, saved: state.preferredOutputDevice, devices: state.catalog.outputDevices
        )

        guard inputPreference != state.preferredInputDevice || outputPreference != state.preferredOutputDevice else {
            return
        }

        rootStore.updatePreferredOutputDevice(outputPreference)
        rootStore.updatePreferredInputDevice(inputPreference)
        advancedSettingsStore.handleInputDevicePreferenceChange()
        // Same direct poke as the input side above: both stores must re-resolve
        // against the values that have now actually landed in the root store.
        refreshOutputChannelState()
        scheduleApplyAudioPreferencesIfNeeded(
            inputPreference: inputPreference,
            outputPreference: outputPreference
        )
    }

    /// What a device picker's value means for the saved preference. A picker showing
    /// exactly what the saved preference maps to today changes nothing, which keeps a
    /// change on one picker from rewriting the other.
    static func preference(
        forPickerID pickerID: String,
        saved: AudioDevicePreference,
        devices: [AudioDeviceOption]
    ) -> AudioDevicePreference {
        if pickerID == selectionID(for: saved, devices: devices) {
            return saved
        }
        return preference(for: pickerID, devices: devices)
    }

    func selectionID(for preference: AudioDevicePreference, devices: [AudioDeviceOption]) -> String {
        Self.selectionID(for: preference, devices: devices)
    }

    /// The picker value for a saved preference. A chosen device that is unplugged keeps its
    /// own value, shown on a row of its own (missingDevice): mapping it to System Default,
    /// as before, saved System Default over the choice when the pane was open (unplugging
    /// the Audient left the app on the Mac's speakers after it came back), and made System
    /// Default impossible to pick on purpose, since the picker already showed it.
    static func selectionID(for preference: AudioDevicePreference, devices: [AudioDeviceOption]) -> String {
        if preference.usesNoOutput {
            return Self.noOutputDeviceTag
        }
        guard let persistentID = preference.persistentID, persistentID.isEmpty == false else {
            return Self.defaultDeviceTag
        }
        return persistentID
    }

    /// The saved device when it isn't plugged in: its picker value and the name its row
    /// shows. Nil for System Default, No output, or a device that is there.
    static func missingDevice(for preference: AudioDevicePreference,
                              devices: [AudioDeviceOption]) -> (id: String, name: String)? {
        guard preference.usesNoOutput == false,
              let persistentID = preference.persistentID, persistentID.isEmpty == false,
              devices.contains(where: { $0.persistentID == persistentID }) == false else { return nil }
        let name = preference.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? persistentID
        return (persistentID, L10n.format("preferences.audio.device.notConnected", name))
    }

    var missingOutputDevice: (id: String, name: String)? {
        Self.missingDevice(for: state.preferredOutputDevice, devices: state.catalog.outputDevices)
    }

    var missingInputDevice: (id: String, name: String)? {
        Self.missingDevice(for: state.preferredInputDevice, devices: state.catalog.inputDevices)
    }

    private var hasLoadedFreshCatalog = false

    private func loadCatalogIfNeeded(forceRefresh: Bool) {
        // Gate on whether a real scan has happened this session, not on catalog
        // emptiness — the catalog is seeded non-empty from the persisted cache, so
        // an emptiness check would never trigger the background refresh.
        if forceRefresh == false, hasLoadedFreshCatalog || state.isCatalogLoading {
            return
        }

        state.isCatalogLoading = true
        // Enumerate devices off the main thread (the connection controller hops to
        // its serial queue and delivers back on main). A blocking `queue.sync` here
        // froze the main runloop at launch when Preferences is preloaded. Our catalog
        // now comes from CoreAudio directly, so the work delivered here is light.
        let apply: @MainActor (AudioDeviceCatalog) -> Void = { [weak self] catalog in
            guard let self else { return }
            self.state.catalog = catalog
            self.state.isCatalogLoading = false
            self.hasLoadedFreshCatalog = true
            self.rootStore.storeCachedAudioDeviceCatalog(catalog)
        }
        if forceRefresh {
            connectionController.refreshAvailableAudioDevices(completion: apply)
        } else {
            connectionController.availableAudioDevices(completion: apply)
        }
    }

    private func scheduleApplyAudioPreferencesIfNeeded(
        inputPreference: AudioDevicePreference,
        outputPreference: AudioDevicePreference
    ) {
        applyWorkItem?.cancel()

        guard inputPreference != lastAppliedInputPreference || outputPreference != lastAppliedOutputPreference else {
            state.lastErrorMessage = nil
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.connectionController.applyAudioPreferences(self.rootStore.preferences) { result in
                switch result {
                case .success:
                    self.lastAppliedInputPreference = inputPreference
                    self.lastAppliedOutputPreference = outputPreference
                    self.state.lastErrorMessage = nil
                case .failure(let error):
                    // The apply failed, so the audio system is in neither the
                    // requested nor the previously-applied state. Forget the
                    // applied prefs so the dedup guard above won't skip a
                    // recovery re-selection — otherwise re-picking the prior
                    // device is silently ignored and audio never comes back.
                    self.lastAppliedInputPreference = nil
                    self.lastAppliedOutputPreference = nil
                    self.state.lastErrorMessage = error.localizedDescription
                }
            }
        }
        applyWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: workItem)
    }

    private static func preference(for selectionID: String, devices: [AudioDeviceOption]) -> AudioDevicePreference {
        if selectionID == Self.noOutputDeviceTag {
            return .noOutput
        }
        guard selectionID != Self.defaultDeviceTag,
              let device = devices.first(where: { $0.id == selectionID }) else {
            return .systemDefault
        }
        return AudioDevicePreference(persistentID: device.persistentID, displayName: device.displayName)
    }

    private static let defaultDeviceTag = "__system_default__"
    // Mirrors AudioDevicePreference.noOutputSentinelID — duplicated to keep
    // this `static let` usable from `private func preference(...)` without
    // poking through to the model namespace at every call site.
    fileprivate static let noOutputDeviceTag = AudioDevicePreference.noOutputSentinelID
}

@MainActor
final class NotificationsPreferencesStore: ObservableObject {
    struct State: Equatable {
        var soundNotificationsEnabled: Bool
        var soundPack: String
        var disabledSoundEvents: Set<NotificationSound>
        var modes: [BackgroundMessageAnnouncementType: BackgroundMessageAnnouncementMode]
        var useGlobalAnnouncementMode: Bool
        var globalAnnouncementMode: BackgroundMessageAnnouncementMode
        var macOSTTSVoiceIdentifier: String?
        var macOSTTSSpeechRate: Double
        var macOSTTSVolume: Double
        var voiceOptions: [MacOSTextToSpeechVoiceOption]
        var isVoiceOptionsLoading: Bool
    }

    @Published private(set) var state: State

    private let rootStore: AppPreferencesStore
    private var cancellables = Set<AnyCancellable>()
    private var hasPrepared = false

    init(rootStore: AppPreferencesStore) {
        self.rootStore = rootStore
        self.state = Self.makeState(from: rootStore.preferences)

        rootStore.$preferences
            .sink { [weak self] preferences in
                guard let self else { return }
                let nextState = Self.makeState(from: preferences)
                guard self.state.soundNotificationsEnabled != nextState.soundNotificationsEnabled
                    || self.state.soundPack != nextState.soundPack
                    || self.state.disabledSoundEvents != nextState.disabledSoundEvents
                    || self.state.modes != nextState.modes
                    || self.state.useGlobalAnnouncementMode != nextState.useGlobalAnnouncementMode
                    || self.state.globalAnnouncementMode != nextState.globalAnnouncementMode
                    || self.state.macOSTTSVoiceIdentifier != nextState.macOSTTSVoiceIdentifier
                    || self.state.macOSTTSSpeechRate != nextState.macOSTTSSpeechRate
                    || self.state.macOSTTSVolume != nextState.macOSTTSVolume else {
                    return
                }
                self.state.soundNotificationsEnabled = nextState.soundNotificationsEnabled
                self.state.soundPack = nextState.soundPack
                self.state.disabledSoundEvents = nextState.disabledSoundEvents
                self.state.modes = nextState.modes
                self.state.useGlobalAnnouncementMode = nextState.useGlobalAnnouncementMode
                self.state.globalAnnouncementMode = nextState.globalAnnouncementMode
                self.state.macOSTTSVoiceIdentifier = nextState.macOSTTSVoiceIdentifier
                self.state.macOSTTSSpeechRate = nextState.macOSTTSSpeechRate
                self.state.macOSTTSVolume = nextState.macOSTTSVolume
            }
            .store(in: &cancellables)
    }

    func prepareIfNeeded() {
        guard hasPrepared == false else {
            return
        }
        hasPrepared = true
        state.isVoiceOptionsLoading = true
        Task { @MainActor [weak self] in
            let voices = MacOSTextToSpeechAnnouncementService.availableVoices()
            self?.state.voiceOptions = voices
            self?.state.isVoiceOptionsLoading = false
        }
    }

    func updateSoundNotificationsEnabled(_ enabled: Bool) {
        rootStore.updateSoundNotificationsEnabled(enabled)
    }

    func updateSoundPack(_ pack: String) {
        rootStore.updateSoundPack(pack)
    }

    func isSoundEventEnabled(_ sound: NotificationSound) -> Bool {
        !state.disabledSoundEvents.contains(sound)
    }

    func setSoundEventEnabled(_ sound: NotificationSound, enabled: Bool) {
        var disabled = state.disabledSoundEvents
        if enabled {
            disabled.remove(sound)
        } else {
            disabled.insert(sound)
        }
        rootStore.updateDisabledSoundEvents(disabled)
    }

    func backgroundAnnouncementMode(for type: BackgroundMessageAnnouncementType) -> BackgroundMessageAnnouncementMode {
        state.modes[type] ?? .systemNotification
    }

    func updateBackgroundAnnouncementMode(_ mode: BackgroundMessageAnnouncementMode, for type: BackgroundMessageAnnouncementType) {
        rootStore.updateBackgroundAnnouncementMode(mode, for: type)
    }

    func updateUseGlobalAnnouncementMode(_ value: Bool) {
        rootStore.updateUseGlobalAnnouncementMode(value)
    }

    func updateGlobalAnnouncementMode(_ mode: BackgroundMessageAnnouncementMode) {
        rootStore.updateGlobalAnnouncementMode(mode)
    }

    func updateMacOSTTSVoiceIdentifier(_ identifier: String?) {
        rootStore.updateMacOSTTSVoiceIdentifier(identifier)
    }

    func updateMacOSTTSSpeechRate(_ value: Double) {
        rootStore.updateMacOSTTSSpeechRate(value)
    }

    func updateMacOSTTSVolume(_ value: Double) {
        rootStore.updateMacOSTTSVolume(value)
    }

    private static func makeState(from preferences: AppPreferences) -> State {
        State(
            soundNotificationsEnabled: preferences.soundNotificationsEnabled,
            soundPack: preferences.soundPack,
            disabledSoundEvents: preferences.disabledSoundEvents,
            modes: Dictionary(
                uniqueKeysWithValues: BackgroundMessageAnnouncementType.allCases.map { type in
                    (type, preferences.perEventBackgroundAnnouncementMode(for: type))
                }
            ),
            useGlobalAnnouncementMode: preferences.useGlobalAnnouncementMode,
            globalAnnouncementMode: preferences.globalAnnouncementMode,
            macOSTTSVoiceIdentifier: preferences.macOSTTSVoiceIdentifier,
            macOSTTSSpeechRate: preferences.macOSTTSSpeechRate,
            macOSTTSVolume: preferences.macOSTTSVolume,
            voiceOptions: [],
            isVoiceOptionsLoading: false
        )
    }
}

@MainActor
final class AccessibilityPreferencesStore: ObservableObject {
    struct State: Equatable {
        var channelMessagesEnabled: Bool
        var privateMessagesEnabled: Bool
        var broadcastMessagesEnabled: Bool
        var sessionHistoryEnabled: Bool
        var disabledSessionHistoryKinds: Set<SessionHistoryEntry.Kind>
    }

    @Published private(set) var state: State

    private let rootStore: AppPreferencesStore
    private var cancellables = Set<AnyCancellable>()

    init(rootStore: AppPreferencesStore) {
        self.rootStore = rootStore
        self.state = Self.makeState(from: rootStore.preferences)

        rootStore.$preferences
            .map(Self.makeState)
            .removeDuplicates()
            .sink { [weak self] state in
                self?.state = state
            }
            .store(in: &cancellables)
    }

    func updateVoiceOverChannelMessagesEnabled(_ enabled: Bool) {
        rootStore.updateVoiceOverChannelMessagesEnabled(enabled)
    }

    func updateVoiceOverPrivateMessagesEnabled(_ enabled: Bool) {
        rootStore.updateVoiceOverPrivateMessagesEnabled(enabled)
    }

    func updateVoiceOverBroadcastMessagesEnabled(_ enabled: Bool) {
        rootStore.updateVoiceOverBroadcastMessagesEnabled(enabled)
    }

    func updateVoiceOverSessionHistoryEnabled(_ enabled: Bool) {
        rootStore.updateVoiceOverSessionHistoryEnabled(enabled)
    }

    func isSessionHistoryKindEnabled(_ kind: SessionHistoryEntry.Kind) -> Bool {
        !state.disabledSessionHistoryKinds.contains(kind)
    }

    func updateSessionHistoryKindEnabled(_ kind: SessionHistoryEntry.Kind, _ enabled: Bool) {
        rootStore.updateSessionHistoryKindEnabled(kind, enabled)
    }

    func enableAllSessionHistoryKinds() {
        rootStore.updateDisabledSessionHistoryKinds([])
    }

    func disableAllSessionHistoryKinds() {
        rootStore.updateDisabledSessionHistoryKinds(Set(SessionHistoryEntry.Kind.announceable))
    }

    private static func makeState(from preferences: AppPreferences) -> State {
        State(
            channelMessagesEnabled: preferences.voiceOverAnnouncements.channelMessagesEnabled,
            privateMessagesEnabled: preferences.voiceOverAnnouncements.privateMessagesEnabled,
            broadcastMessagesEnabled: preferences.voiceOverAnnouncements.broadcastMessagesEnabled,
            sessionHistoryEnabled: preferences.voiceOverAnnouncements.sessionHistoryEnabled,
            disabledSessionHistoryKinds: preferences.voiceOverAnnouncements.disabledSessionHistoryKinds
        )
    }
}

@MainActor
final class RecordingPreferencesStore: ObservableObject {
    struct FormatOption: Identifiable, Hashable {
        let id: Int
        let label: String
    }

    static let formatOptions: [FormatOption] = [
        FormatOption(id: 2, label: "WAV"),
        FormatOption(id: 1, label: "OGG (Opus)"),
    ]

    struct ModeOption: Identifiable, Hashable {
        let id: Int
        let label: String
    }

    // Single-file (muxed) recording is always available on ⌘R, so the preference — which
    // drives ⌘⇧R and the toolbar button — only offers separate or both.
    static let modeOptions: [ModeOption] = [
        ModeOption(id: 2, label: L10n.text("preferences.recording.mode.separate")),
        ModeOption(id: 3, label: L10n.text("preferences.recording.mode.both")),
    ]

    struct State: Equatable {
        var folderBookmark: Data?
        var audioFileFormat: Int
        var recordingMode: Int
        var folderDisplayPath: String?
        var autoRestartRecording: Bool
    }

    @Published private(set) var state: State

    private let rootStore: AppPreferencesStore
    private var cancellables = Set<AnyCancellable>()

    init(rootStore: AppPreferencesStore) {
        self.rootStore = rootStore
        self.state = Self.makeState(from: rootStore.preferences)

        rootStore.$preferences
            .sink { [weak self] newPreferences in
                guard let self else { return }
                let next = Self.makeState(from: newPreferences)
                if self.state != next { self.state = next }
            }
            .store(in: &cancellables)
    }

    func updateAudioFileFormat(_ format: Int) {
        rootStore.updateRecordingAudioFileFormat(format)
    }

    func updateRecordingMode(_ mode: Int) {
        rootStore.updateRecordingMode(mode)
    }

    func chooseFolder(from window: NSWindow) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L10n.text("recording.panel.choose")
        panel.message = L10n.text("recording.panel.message")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            if let bookmark = try? url.bookmarkData(options: .withSecurityScope) {
                self.rootStore.updateRecordingFolderBookmark(bookmark)
            }
        }
    }

    func clearFolder() {
        rootStore.updateRecordingFolderBookmark(nil)
    }

    func updateAutoRestartRecording(_ enabled: Bool) {
        rootStore.updateAutoRestartRecording(enabled)
    }

    private static func makeState(from preferences: AppPreferences) -> State {
        var folderURL: URL?
        if let bookmark = preferences.recordingFolderBookmark {
            var isStale = false
            folderURL = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
        }
        return State(
            folderBookmark: preferences.recordingFolderBookmark,
            audioFileFormat: preferences.recordingAudioFileFormat,
            recordingMode: preferences.recordingMode,
            folderDisplayPath: folderURL?.path,
            autoRestartRecording: preferences.autoRestartRecording
        )
    }
}
