//
//  PreferencesAudioView.swift
//  ttaccessible

import AppKit
import SwiftUI

struct PreferencesAudioView: View {
    private let defaultDeviceTag = "__system_default__"
    private let noOutputDeviceTag = AudioDevicePreference.noOutputSentinelID

    @ObservedObject var store: AudioPreferencesStore
    /// Whether the configured hotkeys are actually running — a binding can be
    /// valid and still be refused, and the refusal has to be visible somewhere.
    @ObservedObject private var hotkeyStatus = HotkeyStatusStore.shared

    @State private var selectedInputID = "__system_default__"
    @State private var selectedOutputID = "__system_default__"

    var body: some View {
        PreferencesPaneScrollView(accessibilityLabel: L10n.text("preferences.audio.title")) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("preferences.audio.outputDevice"))
                        .accessibilityHidden(true)
                    Picker("", selection: $selectedOutputID) {
                        Text(L10n.text("preferences.audio.systemDefault")).tag(defaultDeviceTag)
                        Text(L10n.text("preferences.audio.noOutput")).tag(noOutputDeviceTag)
                        ForEach(store.state.catalog.outputDevices) { device in
                            Text(device.displayName).tag(device.persistentID)
                        }
                        if let missing = store.missingOutputDevice {
                            Text(missing.name).tag(missing.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.text("preferences.audio.outputDevice"))
                    .onChangeCompat(of: selectedOutputID) { _ in
                        persistAndApply()
                    }
                }

                // Only devices with more than one stereo pair get a routing
                // picker — on a plain stereo output there is nothing to choose.
                if store.offersOutputChannelSelection {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.text("preferences.audio.outputChannels"))
                            .accessibilityHidden(true)
                        Picker(
                            "",
                            selection: Binding(
                                get: { store.outputChannelSelection },
                                set: { store.updateOutputChannelSelection($0) }
                            )
                        ) {
                            ForEach(store.outputChannelOptions) { option in
                                Text(option.title).tag(option.selection)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel(L10n.text("preferences.audio.outputChannels"))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("preferences.audio.inputDevice"))
                        .accessibilityHidden(true)
                    Picker("", selection: $selectedInputID) {
                        Text(L10n.text("preferences.audio.systemDefault")).tag(defaultDeviceTag)
                        ForEach(store.state.catalog.inputDevices) { device in
                            Text(device.displayName).tag(device.persistentID)
                        }
                        if let missing = store.missingInputDevice {
                            Text(missing.name).tag(missing.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.text("preferences.audio.inputDevice"))
                    .onChangeCompat(of: selectedInputID) { _ in
                        persistAndApply()
                    }
                }

                // Same rule as the output side: shown only when the device has
                // more inputs than a single stereo pair to choose between.
                if store.offersInputChannelSelection {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.text("preferences.audio.advanced.preset.label"))
                            .accessibilityHidden(true)
                        Picker(
                            "",
                            selection: Binding(
                                get: { store.advancedPreferences.preset },
                                set: { store.updatePreset($0) }
                            )
                        ) {
                            ForEach(store.presetOptions) { option in
                                Text(option.title).tag(option.preset)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel(L10n.text("preferences.audio.advanced.preset.label"))
                    }
                }

                Button(L10n.text("preferences.audio.refreshDevices")) {
                    store.restartSoundSystem()
                }
                .disabled(store.state.isCatalogLoading)

                // Microphone settings (processing mode, preview). The input
                // channel picker lives with the input device picker above.
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.text("preferences.audio.advanced.title"))
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.text("preferences.audio.advanced.processing"))
                            .accessibilityHidden(true)
                        Picker(
                            "",
                            selection: Binding(
                                get: { store.advancedPreferences.processingMode },
                                set: { store.updateProcessingMode($0) }
                            )
                        ) {
                            Text(L10n.text("preferences.audio.advanced.processing.none"))
                                .tag(MicrophoneProcessingMode.none)
                            Text(L10n.text("preferences.audio.advanced.processing.noiseSuppression"))
                                .tag(MicrophoneProcessingMode.noiseSuppression)
                            Text(L10n.text("preferences.audio.advanced.processing.echoAndNoise"))
                                .tag(MicrophoneProcessingMode.echoAndNoise)
                        }
                        .labelsHidden()
                        .accessibilityLabel(L10n.text("preferences.audio.advanced.processing"))
                    }

                    Text(L10n.text("preferences.audio.advanced.processing.help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle(isOn: Binding(
                        get: { store.state.microphoneLimiterEnabled },
                        set: { store.updateMicrophoneLimiterEnabled($0) }
                    )) {
                        Text(L10n.text("preferences.audio.advanced.limiter"))
                            .accessibilityHidden(true)
                    }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel(L10n.text("preferences.audio.advanced.limiter"))

                    Text(L10n.text("preferences.audio.advanced.limiter.help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button(
                        store.isPreviewRunning
                        ? L10n.text("preferences.audio.advanced.preview.stop")
                        : L10n.text("preferences.audio.advanced.preview.start")
                    ) {
                        store.togglePreview()
                    }
                    .disabled(store.state.catalog.inputDevices.isEmpty && store.advancedDeviceInfo == nil)
                }

                pushToTalkSection

                volumeMemorySection

                if let feedbackMessage = store.state.advancedFeedbackMessage, feedbackMessage.isEmpty == false {
                    Text(feedbackMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let lastErrorMessage = store.state.lastErrorMessage, lastErrorMessage.isEmpty == false {
                    Text(lastErrorMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let advancedErrorMessage = store.state.advancedErrorMessage, advancedErrorMessage.isEmpty == false {
                    Text(advancedErrorMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if store.state.isCatalogLoading && store.state.catalog == .empty {
                    Text(L10n.text("preferences.audio.refresh"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.text("preferences.audio.help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            store.prepareIfNeeded()
            syncSelectionFromStore()
        }
        .onChangeCompat(of: store.state.preferredInputDevice) { _ in
            syncSelectionFromStore()
        }
        .onChangeCompat(of: store.state.preferredOutputDevice) { _ in
            syncSelectionFromStore()
        }
        .onChangeCompat(of: store.state.catalog) { _ in
            syncSelectionFromStore()
        }
        .onDisappear {
            store.stopPreview()
            store.suspendWhenHidden()
        }
    }

    private func persistAndApply() {
        store.updateSelectedDevices(inputID: selectedInputID, outputID: selectedOutputID)
    }

    @ViewBuilder
    private var volumeMemorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("preferences.audio.volumeMemory.section"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("preferences.audio.volumeMemory.label"))
                    .accessibilityHidden(true)
                Picker(
                    "",
                    selection: Binding(
                        get: { store.userVolumeMemoryMode },
                        set: { store.updateUserVolumeMemoryMode($0) }
                    )
                ) {
                    Text(L10n.text("preferences.audio.volumeMemory.off"))
                        .tag(AppPreferences.UserVolumeMemoryMode.off)
                    Text(L10n.text("preferences.audio.volumeMemory.session"))
                        .tag(AppPreferences.UserVolumeMemoryMode.session)
                    Text(L10n.text("preferences.audio.volumeMemory.persistent"))
                        .tag(AppPreferences.UserVolumeMemoryMode.persistent)
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .accessibilityLabel(L10n.text("preferences.audio.volumeMemory.label"))
            }

            Text(L10n.text("preferences.audio.volumeMemory.help"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var usesPushToTalkKey: Bool {
        store.state.microphoneMode == .pushToTalk || store.state.microphoneMode == .both
    }

    private var pushToTalkKeyConfigured: Bool {
        store.state.pushToTalkKey?.isValid ?? false
    }

    /// Shown when a configured hotkey isn't running. Nothing else in the window
    /// would say so, and a shortcut that silently does nothing reads as a broken
    /// app rather than as a binding to change.
    private func unavailableHotkeyWarning(_ reason: HotkeyMonitor.Unavailability) -> some View {
        let (key, binding): (String, HotkeyBinding) = {
            switch reason {
            case .collidesWithOurOtherHotkey(let binding):
                return ("preferences.audio.hotkey.unavailable.collision", binding)
            case .wouldBlockTyping(let binding):
                return ("preferences.audio.hotkey.unavailable.typing", binding)
            }
        }()
        return Text(L10n.format(key, binding.displayString))
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var pushToTalkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("preferences.audio.pushToTalk.section"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("preferences.audio.microphoneMode.label"))
                    .accessibilityHidden(true)
                Picker(
                    "",
                    selection: Binding(
                        get: { store.state.microphoneMode },
                        set: { store.updateMicrophoneMode($0) }
                    )
                ) {
                    Text(L10n.text("preferences.audio.microphoneMode.alwaysOn"))
                        .tag(AppPreferences.MicrophoneMode.alwaysOn)
                    Text(L10n.text("preferences.audio.microphoneMode.pushToTalk"))
                        .tag(AppPreferences.MicrophoneMode.pushToTalk)
                    Text(L10n.text("preferences.audio.microphoneMode.both"))
                        .tag(AppPreferences.MicrophoneMode.both)
                }
                .labelsHidden()
                .accessibilityLabel(L10n.text("preferences.audio.microphoneMode.label"))
            }

            if store.state.microphoneMode == .both {
                Text(L10n.text("preferences.audio.microphoneMode.both.help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if usesPushToTalkKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("preferences.audio.pushToTalk.key.label"))
                        .accessibilityHidden(true)
                    PushToTalkKeyRecorder(store: store)
                }

                if pushToTalkKeyConfigured == false {
                    Text(L10n.text("preferences.audio.pushToTalk.warning.noShortcut"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let reason = hotkeyStatus.pushToTalk {
                    unavailableHotkeyWarning(reason)
                }

                Toggle(isOn: Binding(
                    get: { store.state.pushToTalkGlobal },
                    set: { store.updatePushToTalkGlobal($0) }
                )) {
                    Text(L10n.text("preferences.audio.pushToTalk.global.label"))
                        .accessibilityHidden(true)
                }
                .toggleStyle(.switch)
                .accessibilityLabel(L10n.text("preferences.audio.pushToTalk.global.label"))

                Toggle(isOn: Binding(
                    get: { store.state.pushToTalkBeepEnabled },
                    set: { store.updatePushToTalkBeepEnabled($0) }
                )) {
                    Text(L10n.text("preferences.audio.pushToTalk.beep.label"))
                        .accessibilityHidden(true)
                }
                .toggleStyle(.switch)
                .accessibilityLabel(L10n.text("preferences.audio.pushToTalk.beep.label"))
            }

            Divider()

            Toggle(isOn: Binding(
                get: { store.state.muteHotkeyGlobal },
                set: { store.updateMuteHotkeyGlobal($0) }
            )) {
                Text(L10n.text("preferences.audio.muteHotkey.global.label"))
                    .accessibilityHidden(true)
            }
            .toggleStyle(.switch)
            .accessibilityLabel(L10n.text("preferences.audio.muteHotkey.global.label"))

            if store.state.muteHotkeyGlobal {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("preferences.audio.muteHotkey.key.label"))
                        .accessibilityHidden(true)
                    HotkeyRecorderButton(
                        value: store.state.muteHotkeyBinding,
                        accessibilityLabelKey: "preferences.audio.muteHotkey.key.label",
                        emptyValueText: HotkeyBinding.defaultMuteHotkey().displayString
                    ) { binding in
                        store.updateMuteHotkeyBinding(binding)
                    }
                }

                if let reason = hotkeyStatus.muteHotkey {
                    unavailableHotkeyWarning(reason)
                }
            }

            if store.state.pushToTalkGlobal || store.state.muteHotkeyGlobal {
                Text(L10n.text("preferences.audio.hotkey.global.help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func syncSelectionFromStore() {
        selectedOutputID = store.selectionID(
            for: store.state.preferredOutputDevice,
            devices: store.state.catalog.outputDevices
        )
        selectedInputID = store.selectionID(
            for: store.state.preferredInputDevice,
            devices: store.state.catalog.inputDevices
        )
    }
}
