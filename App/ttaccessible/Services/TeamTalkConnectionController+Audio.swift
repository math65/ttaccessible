//
//  TeamTalkConnectionController+Audio.swift
//  ttaccessible
//
//  Created by Mathieu Martin on 30/03/2026.
//

import AVFoundation
import CoreAudio
import Foundation

extension TeamTalkConnectionController {
    enum AudioDirection {
        case input
        case output
    }

    // Build the audio-device catalog on the connection queue and deliver it on
    // the main actor. The TeamTalk SDK's TT_GetSoundDevices can take many
    // seconds to probe a large CoreAudio setup (27 devices ≈ 15s on a Pro
    // Tools / aggregate-heavy rig), so this must never run through a main-thread
    // queue.sync — doing so froze the app for the entire probe during launch.
    func availableAudioDevices(completion: @escaping @MainActor (AudioDeviceCatalog) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                Task { @MainActor in completion(.empty) }
                return
            }
            if let cached = self.cachedAudioDeviceCatalog {
                Task { @MainActor in completion(cached) }
                return
            }
            let catalog = Self.buildCoreAudioCatalog()
            self.cachedAudioDeviceCatalog = catalog
            Task { @MainActor in completion(catalog) }
        }
    }

    func refreshAvailableAudioDevices(completion: @escaping @MainActor (AudioDeviceCatalog) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                Task { @MainActor in completion(.empty) }
                return
            }
            let catalog = Self.buildCoreAudioCatalog()
            self.cachedAudioDeviceCatalog = catalog
            Task { @MainActor in completion(catalog) }
        }
    }

    /// Build the device-picker catalog directly from CoreAudio, identifying every
    /// device by its stable `kAudioDevicePropertyDeviceUID`. This is the same
    /// identity the audio engines actually bind by (see InputAudioDeviceResolver /
    /// OutputAudioRenderEngine), so the picker, the persisted preference, and the
    /// binding layer all share ONE stable key. The SDK is bypassed (both
    /// directions open the TeamTalk virtual device), so its sound-device list —
    /// whose `nDeviceID` reshuffles across launches/hot-plug and whose
    /// `szDeviceID` is empty on macOS — is no longer consulted for device
    /// identity. CoreAudio enumeration is a few ms, so no off-queue probe needed.
    nonisolated static func buildCoreAudioCatalog() -> AudioDeviceCatalog {
        func option(uid: String, name: String) -> AudioDeviceOption {
            AudioDeviceOption(id: uid, persistentID: uid, displayName: name)
        }
        let inputDevices = InputAudioDeviceResolver.availableInputDevices()
            .filter { $0.name.hasPrefix("CADefaultDeviceAggregate") == false }
            .map { option(uid: $0.uid, name: $0.name) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let outputDevices = InputAudioDeviceResolver.availableOutputDevices()
            .filter { $0.name.hasPrefix("CADefaultDeviceAggregate") == false }
            .map { option(uid: $0.uid, name: $0.name) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let catalog = AudioDeviceCatalog(inputDevices: inputDevices, outputDevices: outputDevices)
        AudioLogger.log("buildCoreAudioCatalog: %d input, %d output", inputDevices.count, outputDevices.count)
        return catalog
    }

    func invalidateAudioDeviceCache() {
        queue.async { [weak self] in
            self?.cachedAudioDeviceCatalog = nil
        }
    }

    /// Presses push-to-talk unless the channel would drop the voice. `completion`
    /// gets whether the press went through, on the main thread: the check needs the
    /// SDK, so it runs on `queue` rather than making the key wait for it there.
    func pressPushToTalk(completion: @escaping (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let allowed = self.instance.map { self.canTransmitVoiceInCurrentChannelLocked(instance: $0) } ?? true
            self.pushToTalkPressBlocked = allowed == false
            if allowed {
                self.setPushToTalkPressedLocked(true)
            }
            DispatchQueue.main.async { completion(allowed) }
        }
    }

    /// Releases push-to-talk. `completion` gets whether there was a press to end:
    /// one that was refused transmitted nothing and has no release to sound.
    func releasePushToTalk(completion: @escaping (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let wasBlocked = self.pushToTalkPressBlocked
            self.pushToTalkPressBlocked = false
            if wasBlocked == false {
                self.setPushToTalkPressedLocked(false)
            }
            DispatchQueue.main.async { completion(wasBlocked == false) }
        }
    }

    private func setPushToTalkPressedLocked(_ pressed: Bool) {
        let wasPressed = pushToTalkPressed
        guard wasPressed != pressed else { return }
        pushToTalkPressed = pressed
        // Both mode: releasing PTT closes the always-on gate — the mic goes
        // silent (stays silent until ⌘⇧A reopens it or PTT is held again),
        // matching the "PTT takes over" behavior.
        if currentMicrophoneMode == .both, wasPressed, pressed == false, bothGateOpen {
            bothGateOpen = false
        }
        // Publish on EVERY press/release transition: the snapshot's own
        // isTalking tracks isEffectivelyTransmittingLocked, so VoiceOver's
        // talking state must refresh with the key, not only on gate closes.
        if let instance, let record = connectedRecord {
            publishSessionLocked(instance: instance, record: record)
        }
    }

    /// The active microphone mode, cached queue-side: the hot paths (every mic
    /// chunk) must not read the `@Published` preferences struct across threads
    /// (data race with main-thread mutation + a whole-struct copy per chunk).
    /// Updated via applyMicrophoneHotkeySettings from the preferences sink.
    var currentMicrophoneMode: AppPreferences.MicrophoneMode {
        cachedMicrophoneMode
    }

    /// The persistent, user-controlled transmit gate reflected by the mic mute
    /// button / menu. In "both" mode this is the always-on gate; otherwise it is
    /// the engine-armed flag (unchanged behavior for always-on / push-to-talk).
    var microphoneGateOpenLocked: Bool {
        currentMicrophoneMode == .both ? bothGateOpen : voiceTransmissionEnabled
    }

    /// Whether voice is actually flowing to the channel right now (momentary —
    /// tracks PTT). This is THE transmit gate: the chunk-insert path guards on
    /// it directly.
    var isEffectivelyTransmittingLocked: Bool {
        guard voiceTransmissionEnabled else { return false }
        switch currentMicrophoneMode {
        case .alwaysOn:
            return true
        case .pushToTalk:
            // PTT only gates transmission when a key is actually configured.
            // Without one, pushToTalkPressed could never become true and the
            // mic would be silently muted forever — fall back to always-on so
            // the user is at least heard.
            return cachedPushToTalkKeyConfigured == false || pushToTalkPressed
        case .both:
            return pushToTalkPressed || bothGateOpen
        }
    }

    /// Toggles the "both" mode gate (⌘⇧A). Ensures the engine is hot when
    /// opening, so this is instant and never tears the mic engine down.
    /// The success value is the AUTHORITATIVE gate state after the toggle
    /// (computed on the controller queue) — callers must announce/act on it,
    /// not on a main-thread session snapshot, which can be stale under quick
    /// repeated toggles.
    func toggleBothModeGate(completion: @escaping (Result<Bool, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let instance = self.instance, let record = self.connectedRecord else {
                self.healStaleSessionIfNeededLocked()
                self.finishOnMain(.failure(self.sessionUnavailableErrorLocked()), completion: completion)
                return
            }
            guard TT_GetMyChannelID(instance) > 0 else {
                self.finishOnMain(
                    .failure(TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.notInChannel"))),
                    completion: completion
                )
                return
            }

            // The user has taken the microphone in hand: a device plugged back in later
            // must not change it behind them.
            self.microphoneAwaitingInputDevice = nil
            let opening = self.bothGateOpen == false
            if opening {
                if self.voiceTransmissionEnabled == false {
                    do {
                        try self.ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
                        self.voiceTransmissionEnabled = true
                    } catch {
                        self.finishOnMain(.failure(error), completion: completion)
                        return
                    }
                }
                self.bothGateOpen = true
                SoundPlayer.shared.play(.voxMeEnable)
            } else {
                self.bothGateOpen = false
                SoundPlayer.shared.play(.voxMeDisable)
            }
            self.publishSessionLocked(instance: instance, record: record)
            // Same persisted intent the other modes write from
            // activate/deactivateVoiceTransmission — it is what restores the mic on
            // the next join. Without it "both" was the one mode whose gate no
            // reconnect could ever give back: the engine dies with the session, and
            // the rearm that follows is always gate-closed.
            let preferencesStore = self.preferencesStore
            DispatchQueue.main.async {
                preferencesStore.updateLastVoiceTransmissionEnabled(opening)
            }
            self.finishOnMain(.success(opening), completion: completion)
        }
    }

    /// Arms the mic engine hot (silent, gated) whenever "both" mode needs it and
    /// the app is on the current controller queue. Called on channel join and on
    /// a mode change to "both". Starts with the gate closed (muted).
    func armBothModeEngineIfNeededLocked(instance: UnsafeMutableRawPointer) {
        guard currentMicrophoneMode == .both else { return }
        guard voiceTransmissionEnabled == false else { return }
        guard TT_GetMyChannelID(instance) > 0 else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        do {
            try ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
            voiceTransmissionEnabled = true
            bothGateOpen = false
            // Deliberately silent: the mic is hot but not transmitting.
        } catch {
            AudioLogger.log("both-mode engine arm failed: %@", error.localizedDescription)
        }
    }

    /// Called when our own user joins a channel. In "both" mode the mic engine
    /// is armed hot (silent, gated) for instant PTT; in always-on / push-to-talk
    /// it restores the last transmit state, as before.
    func armMicrophoneEngineOnJoinLocked(instance: UnsafeMutableRawPointer) {
        lastVoiceRight = (TT_GetMyChannelID(instance), canTransmitVoiceInCurrentChannelLocked(instance: instance))
        voiceRightLossAnnouncedChannelID = nil
        refreshChannelInputGainLocked(instance: instance)
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        // An engine carried over from the channel we just left still holds that
        // channel's target format, and neither arming path below rebuilds a
        // running engine. This is the one place every self-join goes through —
        // including the ones the app didn't ask for (moved by an operator, or
        // drained inside waitForCommandCompletionLocked) — so the format is
        // reconciled here rather than at each join call site.
        if isAnyMicrophoneEngineRunning {
            refreshAdvancedMicrophoneTargetIfNeededLocked(instance: instance)
        }
        // A channel we can't speak in must not get the mic re-opened under us: the
        // server drops the voice, so restoring transmission here would announce an
        // open mic and play its sound while nothing goes out — the very symptom the
        // stall guard exists to prevent, self-inflicted. Say it instead, once, and
        // leave the mic closed. Announced (and switchable) like any other event.
        // Reuses `.transmissionBlocked`, which was declared, localized and given its
        // Preferences toggle long ago but never emitted by anything.
        let voiceAllowed = canTransmitVoiceInCurrentChannelLocked(instance: instance)
        if voiceAllowed == false {
            appendTransmissionBlockedHistoryLocked()
        } else {
            // New channel, new codec, clean slate: attempts spent failing against the
            // channel we just left must not count against this one.
            voiceCaptureRecoveryAttempts = 0
        }

        if currentMicrophoneMode == .both {
            // "both" keeps the engine hot behind a closed gate, so nothing is
            // transmitted until the user opens it — and opening it is refused
            // upstream. Arming stays correct here; only the announcement is owed.
            //
            // Whether the engine was ALREADY hot is what tells a plain channel
            // change from a fresh session: a channel change returns early from the
            // arm and keeps the gate as the user left it, while a reconnect comes
            // back engine-cold and is rearmed gate-closed.
            let engineWasHot = voiceTransmissionEnabled
            armBothModeEngineIfNeededLocked(instance: instance)
            // Give the user back the mic they had — the one a silent channel took,
            // or the one the session teardown did. `armBothModeEngineIfNeeded`
            // always rearms gate-closed, so this has to come after it.
            let restoresGate = Self.shouldRestoreBothModeGate(
                engineWasHot: engineWasHot,
                reopenAfterSilentChannel: reopenVoiceWhenChannelAllowsIt,
                lastVoiceTransmissionEnabled: preferencesStore.preferences.lastVoiceTransmissionEnabled,
                startWithMicrophoneMuted: preferencesStore.preferences.startWithMicrophoneMuted
            )
            if voiceAllowed, restoresGate, voiceTransmissionEnabled, bothGateOpen == false {
                reopenVoiceWhenChannelAllowsIt = false
                bothGateOpen = true
                SoundPlayer.shared.play(.voxMeEnable)
            }
            if let connectedRecord {
                publishSessionLocked(instance: instance, record: connectedRecord)
            }
            return
        }
        // Outside "both" the persisted `lastVoiceTransmissionEnabled` already
        // restores the mic on join, so the flag only needs clearing here — but it
        // has to be READ first: it is what tells the mic a silent channel took,
        // mid-session, from the one a fresh session is about to hand back.
        let reopenAfterSilentChannel = reopenVoiceWhenChannelAllowsIt
        if voiceAllowed {
            reopenVoiceWhenChannelAllowsIt = false
        }
        guard voiceAllowed,
              voiceTransmissionEnabled == false,
              Self.shouldRestoreMicrophoneOnJoin(
                  reopenAfterSilentChannel: reopenAfterSilentChannel,
                  lastVoiceTransmissionEnabled: preferencesStore.preferences.lastVoiceTransmissionEnabled,
                  startWithMicrophoneMuted: preferencesStore.preferences.startWithMicrophoneMuted
              ) else { return }
        do {
            try ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
            voiceTransmissionEnabled = true
            SoundPlayer.shared.play(.voxMeEnable)
            if let connectedRecord {
                publishSessionLocked(instance: instance, record: connectedRecord)
            }
        } catch {
            AudioLogger.log("auto-restore mic on join failed: %@", error.localizedDescription)
        }
    }

    /// Whether joining a channel should reopen the "both" mode gate.
    ///
    /// Two ways the app can owe the user a gate it closed on its own:
    ///
    /// - a channel that carries no voice forced it shut, and we have just left it
    ///   (`reopenAfterSilentChannel`), still inside the same session;
    /// - the session itself ended — reconnect, auto-reconnect, or a relaunch. The
    ///   engine dies with it, so the join that follows rearms gate-closed however
    ///   the user had left it. `engineWasHot == false` is what marks that case: a
    ///   plain channel change keeps the engine, returns early from the arm, and
    ///   must not have the gate rewritten under it.
    ///
    /// In the second case the persisted intent decides, exactly as it does for
    /// always-on and push-to-talk, whose mic `lastVoiceTransmissionEnabled`
    /// restores on join. Nothing here opens a mic the user had closed.
    ///
    /// `startWithMicrophoneMuted` refuses that second case only. Arriving on a
    /// server is what the user asked to be silent; a channel that confiscated the
    /// mic in this very session still gives it back, because the user opened it
    /// here, deliberately, after arriving.
    static func shouldRestoreBothModeGate(
        engineWasHot: Bool,
        reopenAfterSilentChannel: Bool,
        lastVoiceTransmissionEnabled: Bool,
        startWithMicrophoneMuted: Bool
    ) -> Bool {
        if reopenAfterSilentChannel { return true }
        if startWithMicrophoneMuted { return false }
        return engineWasHot == false && lastVoiceTransmissionEnabled
    }

    /// The same question outside "both" mode, where the engine IS the gate and a
    /// closed mic has already written `lastVoiceTransmissionEnabled` false — so
    /// unlike the gate above, the persisted intent is required even when leaving a
    /// silent channel. Kept as its own rule rather than folded into that one: the
    /// two modes really do decide differently, and pretending otherwise would
    /// change behaviour that has been in the field for versions.
    static func shouldRestoreMicrophoneOnJoin(
        reopenAfterSilentChannel: Bool,
        lastVoiceTransmissionEnabled: Bool,
        startWithMicrophoneMuted: Bool
    ) -> Bool {
        guard lastVoiceTransmissionEnabled else { return false }
        return reopenAfterSilentChannel || startWithMicrophoneMuted == false
    }

    /// Applies the current microphone hotkey settings (from the preferences
    /// sink — the passed values are the PUBLISHED ones; @Published fires in
    /// willSet, so re-reading the store here would see stale prefs).
    ///
    /// On a mode CHANGE the transmit state is normalized explicitly, so no
    /// mode can inherit another mode's flags in a way that opens the mic
    /// without user action: `pushToTalkPressed`/`bothGateOpen` always reset,
    /// and `voiceTransmissionEnabled` is re-derived from whether the
    /// user-facing gate was open under the OLD mode. Concretely: leaving a
    /// muted "both" (engine hot, gate closed) for always-on tears the engine
    /// down instead of going live; entering "both" always starts gated-closed.
    func applyMicrophoneHotkeySettings(mode: AppPreferences.MicrophoneMode, pushToTalkKeyConfigured: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.cachedPushToTalkKeyConfigured = pushToTalkKeyConfigured
            let oldMode = self.cachedMicrophoneMode
            guard mode != oldMode else { return }
            // The user-facing "mic on" gate under the OLD mode — the intent
            // the new mode must honor (read before the cache flips).
            let wasGateOpen = self.microphoneGateOpenLocked
            self.cachedMicrophoneMode = mode
            self.pushToTalkPressed = false
            self.bothGateOpen = false
            guard let instance = self.instance else { return }
            switch mode {
            case .alwaysOn:
                if wasGateOpen == false, self.voiceTransmissionEnabled {
                    // Engine hot but user-muted (both-mode gate closed): going
                    // live silently is the one transition that must not happen.
                    self.stopAdvancedMicrophoneInputLocked(instance: instance, reason: "mode change to always-on while muted")
                    self.voiceTransmissionEnabled = false
                }
            case .pushToTalk:
                // An armed state carries over only if the user-facing gate was
                // open. Engine hot but user-muted (both-mode gate closed) must
                // tear down like the always-on case: with no PTT key configured
                // this mode falls back to always-transmit, so leaving the
                // engine armed would open the mic without user action.
                if wasGateOpen == false, self.voiceTransmissionEnabled {
                    self.stopAdvancedMicrophoneInputLocked(instance: instance, reason: "mode change to push-to-talk while muted")
                    self.voiceTransmissionEnabled = false
                }
            case .both:
                // Arm hot with the gate closed (silent) for instant PTT.
                self.armBothModeEngineIfNeededLocked(instance: instance)
            }
            if let record = self.connectedRecord {
                self.publishSessionLocked(instance: instance, record: record)
            }
        }
    }

    /// Briefly ignore the next device-change-triggered restart. Used by paths that
    /// intentionally create transient CoreAudio aggregates (speaker tap, audio preview),
    /// since those creations fire `kAudioHardwarePropertyDevices` and would otherwise
    /// trigger a debounced `restartSoundSystem` that disrupts the new audio graph.
    func suppressNextDeviceChange(for duration: TimeInterval) {
        queue.async { [weak self] in
            guard let self else { return }
            self.extendDeviceChangeSuppressionLocked(duration: duration)
        }
    }

    func handleDebouncedAudioHardwareChange(selector: UInt32) {
        queue.async { [weak self] in
            guard let self else { return }
            self.audioHardwareChangeWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                self?.processAudioHardwareChangeLocked(selector: selector)
            }
            self.audioHardwareChangeWorkItem = workItem
            self.queue.asyncAfter(deadline: .now() + .milliseconds(500), execute: workItem)
        }
    }

    func restartSoundSystem(completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(.success(())) }
                return
            }

            guard !self.isRestartingSoundSystem else {
                AudioLogger.log("restartSoundSystem: skipped (already restarting)")
                DispatchQueue.main.async { completion(.success(())) }
                return
            }
            self.isRestartingSoundSystem = true
            defer { self.isRestartingSoundSystem = false }

            self.extendDeviceChangeSuppressionLocked(duration: 5.0)
            AudioLogger.log("restartSoundSystem: begin")

            // A microphone waiting for its device to come back counts as one we had.
            let awaited = self.microphoneAwaitingInputDevice
            let hadMic = self.isAnyMicrophoneEngineRunning || self.inputAudioReady || awaited != nil
            let hadVoice = self.voiceTransmissionEnabled || awaited == true
            if hadMic, let instance = self.instance {
                self.stopAdvancedMicrophoneInputLocked(instance: instance, reason: "restartSoundSystem")
            }

            if self.teamTalkVirtualInputReady, let instance = self.instance {
                _ = TT_CloseSoundInputDevice(instance)
                self.teamTalkVirtualInputReady = false
            }

            let hadOutput = self.outputAudioReady
            if hadOutput, let instance = self.instance {
                self.teardownOutputRenderLocked(instance: instance)
                _ = TT_CloseSoundOutputDevice(instance)
                self.outputAudioReady = false
            }

            let ok = TT_RestartSoundSystem()
            self.cachedAudioDeviceCatalog = nil

            AudioLogger.log("restartSoundSystem: TT_RestartSoundSystem returned %d", ok)

            guard ok != 0 else {
                DispatchQueue.main.async {
                    completion(.failure(TeamTalkConnectionError.internalError(L10n.text("preferences.audio.refreshDevices.error"))))
                }
                return
            }

            // Re-open output if either: (a) it was open before the restart, or
            // (b) it wasn't open but the user's current preference is a real
            // device. Case (b) covers the no-output→device switch while only
            // the mic is active: hadOutput is false, but the user does want
            // playback after the change. ensureDirectOutputAudioReadyLocked
            // self-skips when the preference is no-output, so an unconditional
            // call would also be safe — this guard just avoids the function
            // call when there's clearly nothing to do.
            let prefersOutputDevice = !self.preferencesStore.preferences.preferredOutputDevice.usesNoOutput
            if (hadOutput || prefersOutputDevice), let instance = self.instance {
                do {
                    // Reopens the virtual output + muxed event and starts the render
                    // engine directly (gain/mute reapplied inside).
                    try self.ensureDirectOutputAudioReadyLocked(instance: instance)
                } catch {
                    AudioLogger.log("restartSoundSystem: output re-open failed — %@", error.localizedDescription)
                    DispatchQueue.main.async { completion(.failure(error)) }
                    return
                }
            }

            if hadMic, let instance = self.instance {
                do {
                    try self.ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
                    if hadVoice { self.voiceTransmissionEnabled = true }
                    // Back after its device returned: it was off, so say it is on again,
                    // as turning it on does.
                    if awaited != nil {
                        if self.microphoneGateOpenLocked {
                            SoundPlayer.shared.play(.voxMeEnable)
                        }
                        if let connectedRecord = self.connectedRecord {
                            self.publishSessionLocked(instance: instance, record: connectedRecord)
                        }
                    }
                } catch {
                    AudioLogger.log("restartSoundSystem: mic restart failed — %@", error.localizedDescription)
                    // Brought back when the chosen device is plugged in again.
                    self.microphoneAwaitingInputDevice = hadVoice
                    self.voiceTransmissionEnabled = false
                    self.inputAudioReady = false
                    self.advancedMicrophoneTargetFormat = nil
                    SoundPlayer.shared.play(.voxMeDisable)
                    if let connectedRecord = self.connectedRecord {
                        self.publishSessionLocked(instance: instance, record: connectedRecord)
                    }
                    self.lastAudioWarningMessage = L10n.text("connectedServer.audio.error.microphoneRestartFailed")
                }
            }

            self.captureAudioRoutingSnapshotLocked()
            AudioLogger.log("restartSoundSystem: done")
            DispatchQueue.main.async { completion(.success(())) }
        }
    }

    func applyAudioPreferences(
        _ preferences: AppPreferences,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async {
                    completion(.success(()))
                }
                return
            }

            guard let instance = self.instance, let record = self.connectedRecord else {
                DispatchQueue.main.async {
                    completion(.success(()))
                }
                return
            }

            // Fast path: close and reopen just the affected devices (~0.1s, a
            // brief stutter). This is the behavior that shipped before ee7af8b
            // rerouted active-audio changes through a full TT_RestartSoundSystem,
            // which takes ~12s on large device setups (27 devices measured) and
            // drops ALL audio for the whole call. reinitializeAudioDevicesLocked
            // is unchanged from that prior version; the cached device list is
            // valid for routing-only changes (hardware add/remove is handled
            // separately and refreshes the cache). Fall back to the full restart
            // only if the fast reopen actually throws.
            // Only reinitialize the device(s) that actually changed. An input-only
            // change must NOT close/reopen the output (and vice versa) — both to
            // avoid a needless playback gap and to keep input switches away from
            // the intermittent TT_CloseSoundOutputDevice deadlock entirely.
            let outputChanged = self.appliedOutputPreference == nil
                || preferences.preferredOutputDevice != self.appliedOutputPreference
            let inputChanged = self.appliedInputPreference == nil
                || preferences.preferredInputDevice != self.appliedInputPreference
            // Another microphone chosen: the one we were waiting for is no longer wanted.
            if inputChanged {
                self.microphoneAwaitingInputDevice = nil
            }
            // Microphone processing (AEC / noise-suppression mode / channel preset)
            // changed without a device change — the capture engine must be rebuilt so
            // the WebRTC processor is recreated with the new flags, otherwise the change
            // only takes effect after the user manually stops & restarts transmission.
            let micProcessingChanged = self.advancedMicrophoneProcessingChangedLocked(preferences: preferences)

            // Output channel routing (which physical outputs carry the mix) is a
            // plane remap inside our render engine — no device reopen, no gap —
            // so it is pushed unconditionally rather than gated behind a reinit.
            self.applyOutputChannelSelectionLocked(preferences: preferences)

            guard outputChanged || inputChanged || micProcessingChanged else {
                self.appliedOutputPreference = preferences.preferredOutputDevice
                self.appliedInputPreference = preferences.preferredInputDevice
                DispatchQueue.main.async { completion(.success(())) }
                return
            }

            do {
                try self.reinitializeAudioDevicesLocked(
                    instance: instance,
                    preferences: preferences,
                    reinitInput: inputChanged || micProcessingChanged,
                    reinitOutput: outputChanged
                )
                self.captureAudioRoutingSnapshotLocked()
                self.publishSessionLocked(instance: instance, record: record)
                DispatchQueue.main.async {
                    completion(.success(()))
                }
            } catch {
                AudioLogger.log("applyAudioPreferences: fast reinit failed (%@) — falling back to full sound-system restart", error.localizedDescription)
                self.restartSoundSystem { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success:
                        if let instance = self.instance, let record = self.connectedRecord {
                            self.publishSessionLocked(instance: instance, record: record)
                        }
                        DispatchQueue.main.async { completion(.success(())) }
                    case .failure(let error):
                        DispatchQueue.main.async { completion(.failure(error)) }
                    }
                }
            }
        }
    }

    func reloadPreferredAudioDevicesIfNeeded(completion: @escaping (Result<Void, Error>) -> Void) {
        applyAudioPreferences(preferencesStore.preferences, completion: completion)
    }

    func applyInputGainDB(_ value: Double) {
        let clamped = AppPreferences.clampGainDB(value)
        queue.async { [weak self] in
            guard let self, self.channelInputGainDB == nil else {
                return
            }

            self.advancedMicrophoneEngine.updateInputGainDB(clamped)
        }
    }

    func applyMicrophoneLimiter(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.advancedMicrophoneEngine.updateLimiterEnabled(
                Self.microphoneLimiterIsOn(channelGainDB: self.channelInputGainDB, preference: enabled)
            )
        }
    }

    /// A channel's level isn't the user's choice and can't be turned down, so its limiter
    /// doesn't wait for them to find the checkbox. Everywhere else, the checkbox decides.
    static func microphoneLimiterIsOn(channelGainDB: Double?, preference: Bool) -> Bool {
        channelGainDB != nil || preference
    }

    /// The channel's level (`AudioConfig.nGainLevel`, 0–32000) as a gain, on the
    /// official clients' scale: `WEBRTC_GAINCONTROLLER2_FIXEDGAIN_MAX` dB at the top.
    /// Held to the slider's range, the most the user's own slider can set; the limiter
    /// after the gain stage keeps a loud voice from clipping at that level. Nil when the
    /// channel leaves the gain to the user.
    static func channelInputGainDB(enabled: Bool, level: Int32) -> Double? {
        guard enabled else { return nil }
        let fraction = min(max(Double(level) / 32000, 0), 1)
        return AppPreferences.clampGainDB(Double(WEBRTC_GAINCONTROLLER2_FIXEDGAIN_MAX) * fraction)
    }

    /// Follows our channel's gain. The user's own value stays in the preferences,
    /// so it comes back in a channel that imposes none.
    func refreshChannelInputGainLocked(instance: UnsafeMutableRawPointer) {
        var channel = Channel()
        let channelID = TT_GetMyChannelID(instance)
        let gain = channelID > 0 && TT_GetChannel(instance, channelID, &channel) != 0
            ? Self.channelInputGainDB(enabled: channel.audiocfg.bEnableAGC != 0, level: channel.audiocfg.nGainLevel)
            : nil
        guard gain != channelInputGainDB else { return }
        channelInputGainDB = gain
        AudioLogger.log("Channel gain: %@", gain.map { String(format: "%.1f dB", $0) } ?? "none")
        advancedMicrophoneEngine.updateInputGainDB(
            gain ?? preferencesStore.preferences.inputGainDB,
            limiterEnabled: Self.microphoneLimiterIsOn(
                channelGainDB: gain, preference: preferencesStore.preferences.microphoneLimiterEnabled)
        )
    }

    /// Gain of the media bus (every media-file stream, remote or our own monitored
    /// one). Unlike the output gain this needs no SDK instance — it is entirely ours,
    /// applied per source in the render engine — so it takes effect even before the
    /// pump has a stream to feed.
    func applyMediaGainDB(_ value: Double) {
        outputRenderEngine.setMediaBusGainDB(AppPreferences.clampGainDB(value))
    }

    func applyOutputGainDB(_ value: Double) {
        let clamped = AppPreferences.clampGainDB(value)
        queue.async { [weak self] in
            guard let self else {
                return
            }

            guard let instance = self.instance, self.connectedRecord != nil else {
                return
            }

            self.applyOutputGainLocked(instance: instance, gainDB: clamped)
        }
    }

    func requestMicrophoneAccess(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    completion(granted)
                }
            }
        case .denied, .restricted:
            completion(false)
        @unknown default:
            completion(false)
        }
    }

    func activateVoiceTransmission(completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let instance = self.instance, let record = self.connectedRecord else {
                self.healStaleSessionIfNeededLocked()
                self.finishOnMain(.failure(self.sessionUnavailableErrorLocked()), completion: completion)
                return
            }

            guard TT_GetMyChannelID(instance) > 0 else {
                self.finishOnMain(
                    .failure(TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.notInChannel"))),
                    completion: completion
                )
                return
            }

            // Turning the microphone on is the user's own answer to one that went away with
            // its device: if it fails here, a replug later must not turn it on unasked.
            self.microphoneAwaitingInputDevice = nil
            self.extendDeviceChangeSuppressionLocked(duration: 3.0)
            // Kept running for the Audio-preferences preview while muted, the engine
            // is already open on the current devices, so there is nothing new to
            // snapshot. The snapshot scans every CoreAudio device twice (~22 ms each
            // on a 24-device rig, measured) on this queue, which also feeds the
            // preview: the preview lost 65-75 ms at every unmute.
            let engineWasOpen = self.inputAudioReady
            do {
                try self.ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
                self.voiceTransmissionEnabled = true
                SoundPlayer.shared.play(.voxMeEnable)
                self.publishSessionLocked(instance: instance, record: record)
                let preferencesStore = self.preferencesStore
                DispatchQueue.main.async {
                    preferencesStore.updateLastVoiceTransmissionEnabled(true)
                }
                if engineWasOpen == false {
                    self.captureAudioRoutingSnapshotLocked()
                }
                self.finishOnMain(.success(()), completion: completion)
            } catch {
                self.finishOnMain(.failure(error), completion: completion)
            }
        }
    }

    func deactivateVoiceTransmission(completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let instance = self.instance, let record = self.connectedRecord else {
                self.healStaleSessionIfNeededLocked()
                self.finishOnMain(.failure(self.sessionUnavailableErrorLocked()), completion: completion)
                return
            }

            if self.previewMonitorEnabled, self.inputAudioReady {
                // The Audio-preferences preview is playing this engine: keep it
                // running and only close the gate, so muting doesn't cut the preview
                // for the second it takes to reopen a capture. Nothing reaches the
                // channel — every chunk is gated on voiceTransmissionEnabled — and
                // the flush ends the SDK's input session as stopping would.
                // Stopping the preview stops the engine (setPreviewMonitor).
                AudioLogger.log("deactivateVoiceTransmission: gate closed, engine kept for the preview")
                self.voiceSyncDelayLine.clear()
                _ = TT_InsertAudioBlock(instance, nil)
                self.voiceInputSessionActive = false
                self.voiceTransmissionEnabled = false
            } else {
                if self.isAnyMicrophoneEngineRunning || self.inputAudioReady {
                    self.stopAdvancedMicrophoneInputLocked(instance: instance, reason: "deactivateVoiceTransmission")
                }
                // Muted on purpose: a device plugged back in later must not reopen it.
                self.microphoneAwaitingInputDevice = nil
                self.voiceTransmissionEnabled = false
                self.inputAudioReady = false
                self.advancedMicrophoneTargetFormat = nil
            }
            SoundPlayer.shared.play(.voxMeDisable)
            self.publishSessionLocked(instance: instance, record: record)

            let preferencesStore = self.preferencesStore
            DispatchQueue.main.async {
                preferencesStore.updateLastVoiceTransmissionEnabled(false)
            }
            self.finishOnMain(.success(()), completion: completion)
        }
    }

    func ensureOutputAudioReadyLocked(instance: UnsafeMutableRawPointer) throws {
        guard outputAudioReady == false else {
            return
        }

        try ensureDirectOutputAudioReadyLocked(instance: instance)
    }

    func ensureAdvancedMicrophoneInputReadyLocked(instance: UnsafeMutableRawPointer) throws {
        // An engine that is already up keeps the target format it was built
        // with, and that format may belong to a channel we have since left —
        // the channel can change while the mic is off, and nothing recomputes
        // it on the way back on. The SDK then refuses every block for as long
        // as the mismatch lasts (silently: the user looks live and is mute).
        // Revalidate against the current channel before taking the shortcut.
        guard inputAudioReady == false else {
            refreshAdvancedMicrophoneTargetIfNeededLocked(instance: instance)
            return
        }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .stopAdvancedMicrophonePreview, object: nil)
        }
        // The preview has just handed its capture over to this engine. If the engine then
        // fails to start, hand it back, or the preview stays "running" and silent.
        func handPreviewBack() {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .liveMicrophoneInputStopped, object: nil)
            }
        }

        guard let deviceInfo = InputAudioDeviceResolver.resolveCurrentInputDevice(for: preferencesStore.preferences.preferredInputDevice) else {
            handPreviewBack()
            throw TeamTalkConnectionError.internalError(L10n.text("preferences.audio.advanced.error.deviceUnavailable"))
        }

        AudioLogger.log("ensureAdvancedMicrophoneInputReady: device=%@ channels=%d rate=%.0f", deviceInfo.name, deviceInfo.inputChannels, deviceInfo.nominalSampleRate)

        let effectivePreferences = effectiveMicrophoneProcessingPreferencesLocked(for: deviceInfo)
        let targetFormat: AdvancedMicrophoneAudioTargetFormat
        do {
            targetFormat = try currentAdvancedMicrophoneTargetFormatLocked(instance: instance)
        } catch {
            handPreviewBack()
            throw error
        }

        AudioLogger.log("ensureAdvancedMicrophoneInputReady: targetFormat rate=%.0f channels=%d txInterval=%d", targetFormat.sampleRate, targetFormat.channels, targetFormat.txIntervalMSec)

        do {
            let aecEnabled = effectivePreferences.echoCancellationEnabled
            let configuration = AdvancedMicrophoneAudioConfiguration(
                device: deviceInfo,
                preset: effectivePreferences.preset,
                inputGainDB: channelInputGainDB ?? preferencesStore.preferences.inputGainDB,
                limiterEnabled: Self.microphoneLimiterIsOn(
                    channelGainDB: channelInputGainDB, preference: preferencesStore.preferences.microphoneLimiterEnabled),
                targetFormat: targetFormat,
                echoCancellationEnabled: aecEnabled,
                noiseSuppressionEnabled: effectivePreferences.noiseSuppressionEnabled
            )
            try ensureTeamTalkVirtualInputReadyLocked(instance: instance)
            try ensureDirectOutputAudioReadyLocked(instance: instance)
            _ = try advancedMicrophoneEngine.start(configuration: configuration)
            advancedMicrophoneTargetFormat = targetFormat
            inputAudioReady = true
            appliedInputPreference = preferencesStore.preferences.preferredInputDevice
            appliedAdvancedInputAudio = effectivePreferences
            lastAudioWarningMessage = nil
            microphoneAwaitingInputDevice = nil

            // Monitor sample rate changes on the active input device.
            let activeDeviceUID = deviceInfo.uid
            DispatchQueue.main.async { [weak self] in
                let deviceID = InputAudioDeviceResolver.audioDeviceID(forUID: activeDeviceUID)
                self?.audioDeviceChangeMonitor?.monitorSampleRate(forDeviceID: deviceID)
            }

            // Enable AEC reference signal.
            if aecEnabled {
                if #available(macOS 14.2, *), startSpeakerTapForAEC() {
                    AudioLogger.log("AEC: using speaker tap for reference signal")
                } else {
                    // Fallback (pre-macOS 14.2): use the SDK muxed (remote) stream as
                    // the AEC far-end reference. Playback uses per-user mixing, so this
                    // muxed event is for AEC only; handleAudioBlockLocked feeds it.
                    TT_EnableAudioBlockEvent(instance, TT_MUXED_USERID, UInt32(STREAMTYPE_VOICE.rawValue), 1)
                    AudioLogger.log("AEC: using SDK muxed audio for reference signal (fallback)")
                }
            }
        } catch {
            if teamTalkVirtualInputReady {
                _ = TT_CloseSoundInputDevice(instance)
                teamTalkVirtualInputReady = false
            }
            inputAudioReady = false
            advancedMicrophoneTargetFormat = nil
            do {
                try ensureDirectOutputAudioReadyLocked(instance: instance)
            } catch { }
            handPreviewBack()
            throw error
        }
    }

    func reinitializeAudioDevicesLocked(
        instance: UnsafeMutableRawPointer,
        preferences: AppPreferences,
        reinitInput: Bool = true,
        reinitOutput: Bool = true
    ) throws {
        let aecTapActive = speakerTapCaptureStorage != nil
        AudioLogger.log("reinitializeAudioDevicesLocked: begin (reinitInput=%d reinitOutput=%d voice=%d inputReady=%d outputReady=%d micEngine=%d aecTap=%d virtualInput=%d)",
            reinitInput ? 1 : 0,
            reinitOutput ? 1 : 0,
            voiceTransmissionEnabled ? 1 : 0,
            inputAudioReady ? 1 : 0,
            outputAudioReady ? 1 : 0,
            isAnyMicrophoneEngineRunning ? 1 : 0,
            aecTapActive ? 1 : 0,
            teamTalkVirtualInputReady ? 1 : 0)
        let wasVoiceTransmissionEnabled = voiceTransmissionEnabled
        let wasInputAudioReady = inputAudioReady

        if reinitInput {
            if wasVoiceTransmissionEnabled || wasInputAudioReady || isAnyMicrophoneEngineRunning {
                stopAdvancedMicrophoneInputLocked(instance: instance, reason: "reinitializeAudioDevicesLocked")
            }
            AudioLogger.log("reinit: mic input stopped")
            voiceTransmissionEnabled = false
            inputAudioReady = false
            advancedMicrophoneTargetFormat = nil

            if teamTalkVirtualInputReady {
                AudioLogger.log("reinit: closing virtual input device")
                _ = TT_CloseSoundInputDevice(instance)
                AudioLogger.log("reinit: closed virtual input device")
                teamTalkVirtualInputReady = false
            }
        }

        if reinitOutput {
            // Output bypass: the SDK output stays on the virtual device and is
            // NEVER closed here — that close (TT_CloseSoundOutputDevice -> ACE
            // recursive_mutex -> ResetAudioPlayers) is the call that intermittently
            // deadlocks under HAL overload. Switching the output device is purely a
            // rebind of OUR render engine to the newly-selected CoreAudio device:
            // all our code, fast, and no SDK audio mutex involved. Master gain/mute
            // persist in the engine across the switch.
            if let device = resolveOutputEngineDeviceLocked() {
                // Push the new device's channel routing BEFORE the rebind, so the
                // very first render on the new device already lands on the right
                // outputs (the engine re-resolves it against the new channel count).
                outputRenderEngine.setChannelSelection(
                    preferencesStore.outputChannelSelection(for: device.uid)
                )
                if outputRenderEngine.isRunning {
                    AudioLogger.log("reinit: switching output engine to %@", device.name)
                    try outputRenderEngine.switchDevice(device.deviceID)
                    AudioLogger.log("reinit: output engine switched")
                } else {
                    AudioLogger.log("reinit: output engine idle; starts on next muxed block")
                }
            } else {
                AudioLogger.log("reinit: no output device resolved for switch")
            }
            appliedOutputPreference = preferencesStore.preferences.preferredOutputDevice
        }

        if reinitInput, wasVoiceTransmissionEnabled || wasInputAudioReady {
            AudioLogger.log("reinit: restarting mic input")
            try ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
            AudioLogger.log("reinit: mic input restarted")
        }

        if reinitInput, wasVoiceTransmissionEnabled {
            voiceTransmissionEnabled = true
        }

        captureAudioRoutingSnapshotLocked()
        AudioLogger.log("reinitializeAudioDevicesLocked: done")
    }

    func makeAudioStatusText() -> String {
        var status: String
        if microphoneGateOpenLocked {
            status = L10n.text("connectedServer.audio.status.microphoneActive")
        } else if inputAudioReady {
            status = L10n.text("connectedServer.audio.status.inputReady")
        } else if outputAudioReady {
            status = L10n.text("connectedServer.audio.status.outputReady")
        } else if preferencesStore.preferences.preferredOutputDevice.usesNoOutput {
            // No output is a deliberate choice, not a failure — don't report it
            // as "unavailable" (which reads as an error, esp. via VoiceOver).
            status = L10n.text("connectedServer.audio.status.noOutput")
        } else {
            status = L10n.text("connectedServer.audio.status.unavailable")
        }
        if recordingMuxedActive || recordingSeparateActive {
            status += " — " + L10n.text("connectedServer.audio.status.recording")
        }
        if let lastAudioWarningMessage {
            status += " — " + lastAudioWarningMessage
        }
        return status
    }

    func ensureDirectOutputAudioReadyLocked(instance: UnsafeMutableRawPointer) throws {
        guard outputAudioReady == false else {
            return
        }

        // Explicit "no output device" preference: the user wants this profile
        // to transmit and stay connected while another instance carries the
        // audio. Skip the SDK init entirely and leave outputAudioReady=false.
        if preferencesStore.preferences.preferredOutputDevice.usesNoOutput {
            AudioLogger.log("ensureDirectOutputAudioReady: preference is no-output — skipping init")
            return
        }

        // Output bypass: point the SDK at the virtual output device so it never
        // owns a physical CoreAudio output device (whose close intermittently
        // deadlocks). We receive each remote user's decoded PCM as per-user audio
        // blocks and MIX them ourselves (the local user is never fed in, so you
        // never hear yourself) through OutputAudioRenderEngine, which also lets us
        // own per-person pan/volume/mute. The physical output device is chosen by
        // the render engine (resolveOutputEngineDeviceLocked), not the SDK.
        AudioLogger.log("ensureDirectOutputAudioReady: opening virtual output device (bypass)")
        guard TT_InitSoundOutputDevice(instance, TT_SOUNDDEVICE_ID_TEAMTALK_VIRTUAL) != 0 else {
            AudioLogger.log("ensureDirectOutputAudioReady: FAILED to open virtual output device")
            throw TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.outputStartFailed"))
        }
        outputAudioReady = true
        appliedOutputPreference = preferencesStore.preferences.preferredOutputDevice
        startOutputRenderEngineLocked()
        // Start the dedicated block drainer BEFORE enabling events, so the user
        // set pushed by the refresh below lands on a running pump.
        audioBlockPump.start(instance: instance, engine: outputRenderEngine)
        // Enable per-user audio block events for whoever is already in our channel.
        refreshPerUserAudioEventsLocked(instance: instance)
        // Re-arm our own media subscription if a stream is already active (e.g. the
        // output path was (re)opened mid-stream after a reconnect).
        refreshLocalMediaAudioEventLocked(instance: instance)
        AudioLogger.log("ensureDirectOutputAudioReady: virtual output ready")
    }

    /// Resolve the CoreAudio output device the render engine should bind to,
    /// honoring the user's explicit preference and falling back to the system
    /// default output.
    ///
    /// `preference` defaults to the live store, but a caller working from a
    /// snapshot must pass that snapshot's value: resolving against the store
    /// while deciding from a parameter is two sources of truth for one answer.
    func resolveOutputEngineDeviceLocked(
        preference: AudioDevicePreference? = nil
    ) -> InputAudioDeviceResolver.OutputAudioDeviceInfo? {
        InputAudioDeviceResolver.outputEngineDevice(
            for: preference ?? preferencesStore.preferences.preferredOutputDevice,
            in: InputAudioDeviceResolver.availableOutputDevices()
        )
    }

    /// Push the stored channel routing for whichever output device is currently
    /// bound. Safe to call when the engine is idle — the selection is stored and
    /// re-resolved the next time it starts.
    ///
    /// This runs on every `applyAudioPreferences`, including the calls its early
    /// return drops, and it cannot simply move below that guard: a routing-only
    /// change leaves every device preference equal, so the guard would drop the
    /// one call that was meant to apply it. The same is true when the preference
    /// is "system default" and macOS switches the default device underneath us —
    /// nothing in the preferences changes, but the routing to push does.
    ///
    /// So the cost is skipped where it provably cannot matter instead: with no
    /// routing stored for any device the answer is `.auto` whatever the device
    /// turns out to be, and `updateOutputChannelSelection` only ever writes
    /// entries, so an empty table means no device has ever been routed. That is
    /// every user who has not touched this setting, which is the case the
    /// enumeration was being paid for.
    func applyOutputChannelSelectionLocked(preferences: AppPreferences) {
        guard preferences.preferredOutputDevice.usesNoOutput == false,
              preferences.outputChannelSelections.isEmpty == false,
              let device = resolveOutputEngineDeviceLocked(
                  preference: preferences.preferredOutputDevice
              ) else { return }
        outputRenderEngine.setChannelSelection(
            preferences.outputChannelSelections[device.uid] ?? .auto
        )
    }

    /// Start the output render engine on the currently-selected output device.
    func startOutputRenderEngineLocked() {
        guard outputAudioReady, outputRenderEngine.isRunning == false else { return }
        guard let device = resolveOutputEngineDeviceLocked() else {
            AudioLogger.log("outputRenderEngine: no output device available to start")
            return
        }
        outputRenderEngine.setMasterGainDB(preferencesStore.preferences.outputGainDB)
        outputRenderEngine.setMediaBusGainDB(preferencesStore.preferences.mediaGainDB)
        outputRenderEngine.setMuted(masterMuted)
        outputRenderEngine.setChannelSelection(
            preferencesStore.outputChannelSelection(for: device.uid)
        )
        do {
            try outputRenderEngine.start(deviceID: device.deviceID)
            AudioLogger.log("outputRenderEngine: started on %@", device.name)
        } catch {
            AudioLogger.log("outputRenderEngine: start failed — %@", error.localizedDescription)
        }
    }

    /// Separate mixer key for a user's media-file stream (kept distinct from their
    /// voice stream). Static so AudioBlockPump shares the same mapping.
    nonisolated static func outputMediaSourceKey(_ userID: Int32) -> Int32 { userID | 0x4000_0000 }
    func outputMediaSourceKey(_ userID: Int32) -> Int32 { Self.outputMediaSourceKey(userID) }

    /// Reserved mixer key for the local "hear myself" monitor (negative, so it
    /// never collides with real user IDs or media keys, both positive).
    var localMonitorEngineKey: Int32 { -1 }

    /// Reserved mixer key for our OWN streamed media file, so the local user hears
    /// what they broadcast. Negative for the same no-collision reason. Static so
    /// AudioBlockPump shares the same key.
    nonisolated static let localMediaEngineKey: Int32 = -2
    var localMediaEngineKey: Int32 { Self.localMediaEngineKey }

    /// Subscribe (or unsubscribe) to our OWN media-file stream so the local user
    /// hears the media they broadcast into the channel. The SDK delivers this on
    /// TT_LOCAL_USERID + STREAMTYPE_MEDIAFILE_AUDIO. Voice is intentionally never
    /// self-monitored here — "hear myself" handles that separately.
    func refreshLocalMediaAudioEventLocked(instance: UnsafeMutableRawPointer) {
        // Device streams self-monitor only when the user opted in (the source is
        // usually audible locally already — hearing it back would be an echo).
        let monitorAllowed = deviceStreamSource == nil || deviceStreamMonitorEnabled
        // Voice sync measures the media path's latency from our own stream's
        // local playback blocks, so live-capture streams keep the subscription
        // even with monitor off — drained measure-only, never rendered.
        let measurementNeeded = deviceStreamSource != nil
        let shouldEnable = outputAudioReady && mediaStreamingActive && (monitorAllowed || measurementNeeded)
        // Push the mode even when the enable state is unchanged: the same
        // enabled subscription can flip between monitor and measure-only. The
        // pump drains this stream and removes its mix source on leaving
        // monitor (ordered after its final enqueue).
        let mode: AudioBlockPump.LocalMediaMode = shouldEnable
            ? (monitorAllowed ? .monitor : .measureOnly)
            : .off
        audioBlockPump.setLocalMediaMode(mode)
        guard shouldEnable != localMediaAudioEnabled else { return }
        let media = UInt32(STREAMTYPE_MEDIAFILE_AUDIO.rawValue)
        if shouldEnable {
            TT_EnableAudioBlockEvent(instance, TT_LOCAL_USERID, media, 1)
            AudioLogger.log("local media: subscribed to own media stream (%@)",
                            monitorAllowed ? "playback" : "sync measurement")
        } else {
            TT_EnableAudioBlockEvent(instance, TT_LOCAL_USERID, media, 0)
            AudioLogger.log("local media: unsubscribed from own media stream")
        }
        localMediaAudioEnabled = shouldEnable
    }

    /// Reconcile per-user audio block events with the users currently in our
    /// channel: enable for newly-present remote users, disable + drop for users
    /// who left. The local user is never enabled, so our own voice is never mixed.
    func refreshPerUserAudioEventsLocked(instance: UnsafeMutableRawPointer) {
        perUserAudioNeedsRefresh = false
        guard outputAudioReady else { return }
        let myUserID = TT_GetMyUserID(instance)
        let myChannel = TT_GetMyChannelID(instance)
        // Per-user audio block events want a SINGLE stream type (unlike the muxed
        // user, which accepts an OR'd mask), so enable VOICE and MEDIA separately.
        let voice = UInt32(STREAMTYPE_VOICE.rawValue)
        let media = UInt32(STREAMTYPE_MEDIAFILE_AUDIO.rawValue)

        var desired = Set<Int32>()
        if myChannel > 0 {
            for user in channelUsersLocked(instance: instance, channelID: myChannel)
            where user.nUserID != myUserID && user.nUserID > 0 {
                desired.insert(user.nUserID)
            }
        }

        let toEnable = desired.subtracting(perUserAudioEnabled)
        let toDisable = perUserAudioEnabled.subtracting(desired)
        for userID in toEnable {
            TT_EnableAudioBlockEvent(instance, userID, voice, 1)
            TT_EnableAudioBlockEvent(instance, userID, media, 1)
        }
        for userID in toDisable {
            TT_EnableAudioBlockEvent(instance, userID, voice, 0)
            TT_EnableAudioBlockEvent(instance, userID, media, 0)
        }
        perUserAudioEnabled = desired
        // The pump removes departed users' mix sources itself, ordered after its
        // final block enqueue for them (so no ghost source reappears).
        audioBlockPump.setUsers(desired)
    }

    func channelUsersLocked(instance: UnsafeMutableRawPointer, channelID: Int32) -> [User] {
        var count: INT32 = 0
        guard TT_GetChannelUsers(instance, channelID, nil, &count) != 0, count > 0 else { return [] }
        var users = Array(repeating: User(), count: Int(count))
        guard TT_GetChannelUsers(instance, channelID, &users, &count) != 0 else { return [] }
        return Array(users.prefix(Int(count)))
    }

    /// Dispatch a CLIENTEVENT_USER_AUDIOBLOCK. Only the muxed stream (the
    /// pre-14.2 AEC reference fallback, whose consumer is confined to this
    /// queue) is acquired here. Per-user voice/media and our own media stream
    /// are drained by AudioBlockPump on its dedicated timer — acquiring them on
    /// this queue starved every mix source at once whenever a tick ran long
    /// (heavy publish in a crowded channel), making everyone sound choppy.
    func handleAudioBlockLocked(instance: UnsafeMutableRawPointer, source: Int32) {
        guard source == TT_MUXED_USERID else { return }
        guard let block = TT_AcquireUserAudioBlock(instance, UInt32(STREAMTYPE_VOICE.rawValue), TT_MUXED_USERID) else { return }
        if speakerTapCaptureStorage == nil,
           let aec = advancedMicrophoneEngine.echoCanceller,
           let rawAudio = block.pointee.lpRawAudio {
            let int16Ptr = rawAudio.assumingMemoryBound(to: Int16.self)
            aec.feedReference(int16Ptr, count: Int(block.pointee.nSamples), channels: Int(block.pointee.nChannels), sampleRate: Int(block.pointee.nSampleRate))
        }
        TT_ReleaseUserAudioBlock(instance, block)
    }

    /// Tear down the output render path (engine + all per-user / muxed events).
    func teardownOutputRenderLocked(instance: UnsafeMutableRawPointer?) {
        // Stop the block pump FIRST (synchronous): after this no SDK calls come
        // from its queue, so the events below can be disabled and the instance
        // torn down without racing an in-flight acquire.
        audioBlockPump.stop()
        outputRenderEngine.stop()
        if let instance {
            let voice = UInt32(STREAMTYPE_VOICE.rawValue)
            let media = UInt32(STREAMTYPE_MEDIAFILE_AUDIO.rawValue)
            for userID in perUserAudioEnabled {
                TT_EnableAudioBlockEvent(instance, userID, voice, 0)
                TT_EnableAudioBlockEvent(instance, userID, media, 0)
            }
            TT_EnableAudioBlockEvent(instance, TT_MUXED_USERID, voice, 0)
            if localMediaAudioEnabled {
                TT_EnableAudioBlockEvent(instance, TT_LOCAL_USERID, media, 0)
            }
        }
        perUserAudioEnabled.removeAll()
        localMediaAudioEnabled = false
        perUserAudioNeedsRefresh = false
    }

    func stopAdvancedMicrophoneInputLocked(instance: UnsafeMutableRawPointer, reason: String) {
        AudioLogger.log("stopAdvancedMicrophoneInput: reason=%@", reason)
        // Stop AEC reference source.
        if #available(macOS 14.2, *) {
            (speakerTapCaptureStorage as? SpeakerTapCapture)?.stop()
        }
        speakerTapCaptureStorage = nil
        // Disable the muxed AEC-reference event (playback uses per-user events,
        // managed separately by refreshPerUserAudioEventsLocked).
        TT_EnableAudioBlockEvent(instance, TT_MUXED_USERID, UInt32(STREAMTYPE_VOICE.rawValue), 0)
        advancedMicrophoneEngine.stop()
        outputRenderEngine.removeUser(localMonitorEngineKey)
        // Queued voice-sync chunks belong to the input session being torn down
        // (mic stop, preset change, explicit voice-disable) — drop them before
        // the flush below ends the SDK's input session.
        voiceSyncDelayLine.clear()
        _ = TT_InsertAudioBlock(instance, nil)
        // The session this ID belonged to is gone; the next turn mints another.
        voiceInputSessionActive = false
        inputAudioReady = false
        advancedMicrophoneTargetFormat = nil
        appliedAdvancedInputAudio = nil
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .liveMicrophoneInputStopped, object: nil)
        }
    }

    /// Rebuilds the AEC speaker tap after the system default output changed without the
    /// microphone restarting (an output-only switch): the tap was made on the old default.
    func restartSpeakerTapForAECLocked(instance: UnsafeMutableRawPointer) {
        guard #available(macOS 14.2, *), let tap = speakerTapCaptureStorage as? SpeakerTapCapture else { return }
        tap.stop()
        speakerTapCaptureStorage = nil
        if startSpeakerTapForAEC() {
            AudioLogger.log("AEC: speaker tap rebuilt on the new default output")
        } else {
            TT_EnableAudioBlockEvent(instance, TT_MUXED_USERID, UInt32(STREAMTYPE_VOICE.rawValue), 1)
            AudioLogger.log("AEC: speaker tap rebuild failed — SDK muxed audio for reference signal (fallback)")
        }
    }

    @available(macOS 14.2, *)
    private func startSpeakerTapForAEC() -> Bool {
        let tap = SpeakerTapCapture { [weak self] samples, frameCount, channels, sampleRate in
            guard let aec = self?.advancedMicrophoneEngine.echoCanceller else { return }
            aec.feedReference(samples, count: frameCount, channels: channels, sampleRate: sampleRate)
        }
        // Suppress device change notifications briefly — creating the aggregate device
        // triggers kAudioHardwarePropertyDevices which would restart the sound system.
        extendDeviceChangeSuppressionLocked(duration: 2.0)
        guard tap.start() else {
            AudioLogger.log("AEC: speaker tap failed to start")
            suppressDeviceChangeUntil = .distantPast
            return false
        }
        speakerTapCaptureStorage = tap
        return true
    }

    func ensureTeamTalkVirtualInputReadyLocked(instance: UnsafeMutableRawPointer) throws {
        guard teamTalkVirtualInputReady == false else {
            return
        }

        AudioLogger.log("ensureTeamTalkVirtualInputReady: opening virtual input device")
        guard TT_InitSoundInputDevice(instance, TT_SOUNDDEVICE_ID_TEAMTALK_VIRTUAL) != 0 else {
            AudioLogger.log("ensureTeamTalkVirtualInputReady: FAILED")
            throw TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.inputStartFailed"))
        }

        teamTalkVirtualInputReady = true
        AudioLogger.log("ensureTeamTalkVirtualInputReady: virtual input ready")
    }

    /// Whether the microphone processing preferences (AEC/noise-suppression mode or
    /// channel preset) for the currently-active input device differ from what the
    /// running capture engine was built with. Returns false when no engine is live.
    func advancedMicrophoneProcessingChangedLocked(preferences: AppPreferences) -> Bool {
        guard inputAudioReady || isAnyMicrophoneEngineRunning,
              let applied = appliedAdvancedInputAudio,
              let deviceInfo = InputAudioDeviceResolver.resolveCurrentInputDevice(for: preferences.preferredInputDevice) else {
            return false
        }
        return effectiveMicrophoneProcessingPreferencesLocked(for: deviceInfo) != applied
    }

    func effectiveMicrophoneProcessingPreferencesLocked(
        for deviceInfo: InputAudioDeviceInfo
    ) -> AdvancedInputAudioPreferences {
        let effectivePreferences = preferencesStore.advancedInputAudio(for: deviceInfo.uid)
        return InputAudioDeviceResolver.normalizedPreferences(
            effectivePreferences,
            for: deviceInfo
        ).preferences
    }

    func currentAdvancedInputAudioPreferencesLocked(
        preferences: AppPreferences
    ) -> AdvancedInputAudioPreferences {
        let deviceID = InputAudioDeviceResolver.currentInputDeviceID(for: preferences.preferredInputDevice)
        return preferencesStore.advancedInputAudio(for: deviceID)
    }

    func insertAdvancedMicrophoneAudioChunkLocked(_ chunk: AdvancedMicrophoneAudioChunk) {
        guard let instance else {
            AudioCaptureDiagnostics.shared.recordInsertAttempt(
                sampleRate: chunk.sampleRate,
                accepted: false,
                gated: true
            )
            return
        }
        let inChannel = TT_GetMyChannelID(instance) > 0
        let transmitting = isEffectivelyTransmittingLocked && inChannel

        // Local monitor at CAPTURE time — it must stay live even when the
        // transmit below is voice-sync-delayed. Feed the processed mic audio
        // straight into the output mixer — local, no SDK round-trip. Drives both
        // "hear myself" and the connected-mode Audio-preferences mic preview (one
        // shared source key, so enabling both never doubles the audio). Hear
        // myself is what goes out to the channel, so it follows the transmit
        // gate; the preview is for checking the mic, so it plays whether or not
        // the gate is open (push-to-talk released, "both" mode closed).
        if previewMonitorEnabled || (hearMyselfEnabled && transmitting) {
            outputRenderEngine.enqueueUser(
                localMonitorEngineKey,
                pcm: chunk.samples,
                frames: Int(chunk.sampleCount),
                channels: Int(chunk.channels),
                sampleRate: Double(chunk.sampleRate),
                profile: .lowLatency
            )
        }

        guard transmitting else {
            endVoiceInputSessionLocked(instance: instance)
            AudioCaptureDiagnostics.shared.recordInsertAttempt(
                sampleRate: chunk.sampleRate,
                accepted: false,
                gated: true
            )
            return
        }

        // Voice↔stream sync: while a live-capture media stream runs, outgoing
        // voice is delayed by the stream's measured sender-side latency so
        // both arrive in time at receivers. The gate above was evaluated at
        // capture time — the delayed chunk carries what the user was actually
        // doing when the audio happened (PTT tails ride out after release).
        let chunkIsSilent = Self.chunkIsSilent(chunk)
        let delaySeconds = voiceSyncDelaySecondsLocked(chunkIsSilent: chunkIsSilent)
        if delaySeconds > 0 || voiceSyncDelayLine.isEmpty == false {
            voiceSyncDelayLine.enqueue(chunk, delaySeconds: delaySeconds, isSilent: chunkIsSilent)
        } else {
            _ = performVoiceInsertLocked(chunk)
        }
    }

    /// The current voice-sync delay: 0 unless a live-capture media stream is
    /// active; then the measured media latency plus the manual trim
    /// preference. While the estimator is still measuring, voice runs LIVE
    /// (no blind fallback): an early too-large delay can never fully unwind
    /// under a continuously-open mic, so the snap ~2 s in is the first delay
    /// applied. The fallback covers only the no-measurement case (no output
    /// engine running).
    func voiceSyncDelaySecondsLocked(chunkIsSilent: Bool) -> Double {
        guard deviceStreamSource != nil, mediaStreamingActive else { return 0 }
        // Watchdog re-snaps apply between phrases — FIFO empty, or the
        // current chunk is silence (an always-on mic never empties the FIFO,
        // so inter-phrase silence is the safe adjustment point).
        if voiceSyncDelayLine.isEmpty || chunkIsSilent {
            voiceSyncEstimator.adoptPendingResnapIfAny()
        }
        let measured: Double
        if let snapped = voiceSyncEstimator.snappedDelaySeconds {
            measured = snapped
        } else if voiceSyncEstimator.isMeasuring {
            measured = 0
        } else {
            measured = MediaSyncEstimator.fallbackDelaySeconds
        }
        guard measured > 0 else { return 0 }
        let trim = Double(preferencesStore.preferences.deviceStreamVoiceSyncTrimMSec) / 1000
        return max(0, measured + trim)
    }

    /// Peak-level silence check for the sync delay line's shrink logic
    /// (~-36 dBFS threshold; the mic engine's processed output is near-zero
    /// between phrases).
    private static func chunkIsSilent(_ chunk: AdvancedMicrophoneAudioChunk) -> Bool {
        chunk.samples.allSatisfy { $0 > -512 && $0 < 512 }
    }

    /// The actual SDK voice insert (direct, or deferred via the delay line).
    /// Returns false only for a full SDK queue — the delay line keeps the
    /// chunk and retries; any other blocker consumes the chunk.
    @discardableResult
    func performVoiceInsertLocked(_ chunk: AdvancedMicrophoneAudioChunk) -> Bool {
        // Re-checked at drain time: the channel may have been left while
        // chunks were queued — those drop, they don't retry.
        guard let instance, TT_GetMyChannelID(instance) > 0 else { return true }
        beginVoiceInputSessionIfNeededLocked()
        return chunk.samples.withUnsafeBufferPointer { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress else { return true }
            var audioBlock = AudioBlock()
            audioBlock.nStreamID = currentVoiceStreamID
            audioBlock.nSampleRate = chunk.sampleRate
            audioBlock.nChannels = chunk.channels
            audioBlock.lpRawAudio = UnsafeMutableRawPointer(mutating: baseAddress)
            audioBlock.nSamples = chunk.sampleCount
            audioBlock.uSampleIndex = 0
            let accepted = TT_InsertAudioBlock(instance, &audioBlock) != 0
            AudioCaptureDiagnostics.shared.recordInsertAttempt(
                sampleRate: chunk.sampleRate,
                accepted: accepted,
                gated: false
            )
            noteVoiceInsertOutcomeLocked(accepted: accepted, chunk: chunk)
            return accepted
        }
    }

    /// Opens an audio-input session if none is running, minting a fresh stream ID.
    ///
    /// A server that runs its channel as a speaking queue (`CHANNEL_SOLO_TRANSMIT`)
    /// does not merely drop you from the queue when your turn ends — it also
    /// RETIRES the stream ID you were speaking under, and refuses everything
    /// carrying it from then on ("Don't allow user to transmit until a new
    /// stream (id) is started", `ServerChannel::CanTransmit`). The Qt client
    /// gets a new one for free: each `TT_EnableVoiceTransmission(false/true)`
    /// starts a session. We feed blocks instead, and our ID used to be minted
    /// once when the capture engine started — so it never changed for a whole
    /// session, whatever the mic gate did. First turn worked; every turn after
    /// it was refused in silence, in every mic mode.
    ///
    /// So the ID now belongs to a turn, not to the engine.
    func beginVoiceInputSessionIfNeededLocked() {
        guard voiceInputSessionActive == false else { return }
        currentVoiceStreamID = nextVoiceStreamIDLocked()
        voiceInputSessionActive = true
    }

    /// Closes the audio-input session the SDK holds, so the next turn starts a
    /// genuinely new stream rather than resuming the old one.
    ///
    /// Deferred while the voice-sync delay line still holds chunks: those belong
    /// to the turn being closed and must go out under its own ID. The gate stays
    /// shut and mic chunks keep arriving, so this is retried until the line
    /// drains — no timer needed.
    func endVoiceInputSessionLocked(instance: UnsafeMutableRawPointer) {
        guard voiceInputSessionActive, voiceSyncDelayLine.isEmpty else { return }
        voiceInputSessionActive = false
        // Passing no block is how the SDK is told the input session is over.
        _ = TT_InsertAudioBlock(instance, nil)
    }

    /// Tracks a run of refused inserts and heals it.
    ///
    /// A refusal is normally a transient full queue: the delay line retries the
    /// chunk and the next one lands. But the capture can also end up in a state
    /// the SDK rejects outright — a target format left over from another channel
    /// is the one we've seen — and nothing about it is self-correcting. A field
    /// log showed 2 million consecutive refusals over roughly twelve hours:
    /// the user was mute the whole time, with a live-looking mic, and the only
    /// cure was a capture restart that happened by chance.
    ///
    /// So: log the run at a fixed cadence instead of per chunk (it was 47 lines
    /// a second, ~150 MB of `audio.log`), and once a full second of voice has
    /// been refused, restart the capture and tell the user. The back-off keeps a
    /// genuinely wedged SDK from turning into a restart loop.
    func noteVoiceInsertOutcomeLocked(accepted: Bool, chunk: AdvancedMicrophoneAudioChunk) {
        if accepted {
            // A block getting through is the only proof a restart worked, so it is
            // what clears the attempt count — not `resetVoiceInsertFailureTracking`,
            // which also runs just before each attempt and would reset the budget it
            // is meant to spend, restoring the endless loop.
            voiceCaptureRecoveryAttempts = 0
            if refusedVoiceInsertCount > 0 {
                AudioLogger.log(
                    "TT_InsertAudioBlock: recovered after %d refused blocks (%.1f s)",
                    refusedVoiceInsertCount,
                    refusedVoiceSeconds
                )
                resetVoiceInsertFailureTrackingLocked()
            }
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        refusedVoiceInsertCount += 1
        if chunk.sampleRate > 0 {
            refusedVoiceSeconds += Double(chunk.sampleCount) / Double(chunk.sampleRate)
        }

        if refusedVoiceInsertCount == 1 || now - lastRefusedVoiceLogAt >= Self.refusedVoiceLogInterval {
            lastRefusedVoiceLogAt = now
            // Deliberately does NOT name a cause. TT_InsertAudioBlock returns a bare
            // FALSE and the SDK keeps its reason to itself — the older wording said
            // "queue full", which is only one of the ways it can refuse, and reading
            // it as fact sent a diagnosis down the wrong path.
            AudioLogger.log(
                "TT_InsertAudioBlock: refused, audio block dropped (%d refused, %.1f s of voice)",
                refusedVoiceInsertCount,
                refusedVoiceSeconds
            )
        }
        if refusedVoiceInsertCount == 1 {
            logChannelDiagnosticsLocked(reason: "first refused voice block")
        }

        guard refusedVoiceSeconds >= Self.refusedVoiceRecoveryThreshold,
              now - lastVoiceCaptureRecoveryAt >= Self.voiceCaptureRecoveryBackoff else { return }
        lastVoiceCaptureRecoveryAt = now
        let refusedSeconds = refusedVoiceSeconds
        resetVoiceInsertFailureTrackingLocked()

        // Off this tick: we're inside the chunk's buffer pointer, and the
        // restart tears down the very engine that produced it.
        queue.async { [weak self] in
            self?.recoverStalledVoiceCaptureLocked(refusedSeconds: refusedSeconds)
        }
    }

    /// Dumps everything the server exposes about the channel we're in, in one line.
    ///
    /// Written for the case no amount of reading has explained: a channel where the
    /// app applies exactly the format the SDK reports for it, and every insert is
    /// refused anyway, from the very first block. The SDK gives no reason, so this
    /// prints the whole picture — channel type mask, full codec, voice timeout,
    /// transmit list, our rights — rather than the one field a hunch points at.
    /// Same approach that settled the NO_RECORDING silence.
    func logChannelDiagnosticsLocked(reason: String) {
        guard let instance else { return }
        let channelID = TT_GetMyChannelID(instance)
        guard channelID > 0 else {
            AudioLogger.log("channel diag (%@): not in a channel", reason)
            return
        }
        var channel = Channel()
        guard TT_GetChannel(instance, channelID, &channel) != 0 else {
            AudioLogger.log("channel diag (%@): TT_GetChannel failed for #%d", reason, channelID)
            return
        }

        var transmitList: [String] = []
        withUnsafeBytes(of: &channel.transmitUsers) { raw in
            let entries = raw.bindMemory(to: Int32.self)
            for entry in stride(from: 0, to: entries.count - 1, by: 2) where entries[entry] != 0 {
                transmitList.append(String(format: "%d:0x%X", entries[entry], UInt32(bitPattern: entries[entry + 1])))
            }
        }

        let codec = channel.audiocodec
        let codecDescription: String
        switch codec.nCodec {
        case OPUS_CODEC:
            let opus = codec.opus
            codecDescription = String(
                // Raw fields only — no derived values. A log that computes something
                // is a log that can be wrong in a way nobody checks.
                format: "opus rate=%d ch=%d frame=%dms txInterval=%dms bitrate=%d app=%d vbr=%d dtx=%d fec=%d complexity=%d",
                opus.nSampleRate, opus.nChannels, opus.nFrameSizeMSec, opus.nTxIntervalMSec,
                opus.nBitRate, opus.nApplication, opus.bVBR, opus.bDTX, opus.bFEC, opus.nComplexity
            )
        case NO_CODEC:
            codecDescription = "NO_CODEC"
        default:
            codecDescription = String(format: "codec=%d (not opus)", codec.nCodec.rawValue)
        }

        AudioLogger.log(
            "channel diag (%@): #%d \"%@\" type=0x%X codec=%@ voiceTimeout=%dms maxUsers=%d transmitUsers=[%@] myUserID=%d myRights=0x%X sending=%@",
            reason,
            channelID,
            ttString(from: channel.szName),
            channel.uChannelType,
            codecDescription,
            channel.nTimeOutTimerVoiceMSec,
            channel.nMaxUsers,
            transmitList.joined(separator: " "),
            TT_GetMyUserID(instance),
            TT_GetMyUserRights(instance),
            advancedMicrophoneTargetFormat.map(Self.describe(targetFormat:)) ?? "none"
        )
    }

    private func resetVoiceInsertFailureTrackingLocked() {
        refusedVoiceInsertCount = 0
        refusedVoiceSeconds = 0
        lastRefusedVoiceLogAt = 0
    }

    /// Rebuilds the capture after a run of refused inserts, and says so — being
    /// mute is not something the user can see, so it can't be fixed silently.
    private func recoverStalledVoiceCaptureLocked(refusedSeconds: Double) {
        guard let instance, inputAudioReady else { return }

        // Restarting cannot help where the channel carries no voice: the capture
        // comes back on the same invented format, is refused again, and the guard
        // announces itself every 30 s for as long as the user stays — measured on a
        // real server. Close the mic once, say why, and stop trying.
        guard canTransmitVoiceInCurrentChannelLocked(instance: instance) else {
            AudioLogger.log("voice capture stalled: channel carries no voice — closing the mic instead of restarting")
            reopenVoiceWhenChannelAllowsIt = microphoneGateOpenLocked
            stopAdvancedMicrophoneInputLocked(instance: instance, reason: "channel carries no voice")
            voiceTransmissionEnabled = false
            bothGateOpen = false
            SoundPlayer.shared.play(.voxMeDisable)
            // An operator taking the floor was announced when the channel changed;
            // the mic closing here is the same news.
            if voiceRightLossAnnouncedChannelID != TT_GetMyChannelID(instance) {
                appendTransmissionBlockedHistoryLocked()
            }
            if let connectedRecord {
                publishSessionLocked(instance: instance, record: connectedRecord)
            }
            return
        }

        // Restarts that changed nothing are not worth repeating: the fault isn't one
        // a rebuild can reach, and going round again only costs the user another
        // announcement. Turn the mic off and say so — that, they can act on.
        guard voiceCaptureRecoveryAttempts < Self.maxVoiceCaptureRecoveryAttempts else {
            AudioLogger.log(
                "voice capture stalled: %d restarts changed nothing — turning the mic off",
                voiceCaptureRecoveryAttempts
            )
            logChannelDiagnosticsLocked(reason: "giving up on voice capture")
            stopAdvancedMicrophoneInputLocked(instance: instance, reason: "voice capture unrecoverable")
            voiceTransmissionEnabled = false
            bothGateOpen = false
            lastAudioWarningMessage = L10n.text("connectedServer.audio.error.microphoneRestartFailed")
            SoundPlayer.shared.play(.voxMeDisable)
            appendMicrophoneStalledHistoryLocked(recovered: false)
            if let connectedRecord {
                publishSessionLocked(instance: instance, record: connectedRecord)
            }
            return
        }
        voiceCaptureRecoveryAttempts += 1

        AudioLogger.log(
            "voice capture stalled: restarting after %.1f s of refused voice (attempt %d/%d)",
            refusedSeconds,
            voiceCaptureRecoveryAttempts,
            Self.maxVoiceCaptureRecoveryAttempts
        )

        stopAdvancedMicrophoneInputLocked(instance: instance, reason: "voice capture stalled")
        do {
            try ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
            appendMicrophoneStalledHistoryLocked()
        } catch {
            AudioLogger.log("voice capture stall recovery failed — %@", error.localizedDescription)
            voiceTransmissionEnabled = false
            lastAudioWarningMessage = L10n.text("connectedServer.audio.error.microphoneRestartFailed")
            SoundPlayer.shared.play(.voxMeDisable)
            appendMicrophoneStalledHistoryLocked(recovered: false)
        }
        if let connectedRecord {
            publishSessionLocked(instance: instance, record: connectedRecord)
        }
    }

    private nonisolated static func describe(targetFormat: AdvancedMicrophoneAudioTargetFormat) -> String {
        "\(Int(targetFormat.sampleRate))Hz/\(targetFormat.channels)ch/\(targetFormat.txIntervalMSec)ms"
    }

    func refreshAdvancedMicrophoneTargetIfNeededLocked(instance: UnsafeMutableRawPointer) {
        guard isAnyMicrophoneEngineRunning else {
            return
        }

        guard let currentTargetFormat = try? currentAdvancedMicrophoneTargetFormatLocked(instance: instance) else {
            return
        }

        guard currentTargetFormat != advancedMicrophoneTargetFormat else {
            return
        }

        // Logged because a mismatch means the capture was running against a
        // stale channel format — the one state where the SDK refuses every
        // block. Knowing which path let it drift is what the log is for.
        AudioLogger.log(
            "microphone target format drifted: running=%@ channel=%@",
            advancedMicrophoneTargetFormat.map(Self.describe(targetFormat:)) ?? "none",
            Self.describe(targetFormat: currentTargetFormat)
        )

        do {
            stopAdvancedMicrophoneInputLocked(instance: instance, reason: "refreshAdvancedMicrophoneTargetIfNeededLocked")
            try ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
        } catch {
            stopAdvancedMicrophoneInputLocked(instance: instance, reason: "refreshAdvancedMicrophoneTargetIfNeededLocked rollback")
            voiceTransmissionEnabled = false
            SoundPlayer.shared.play(.voxMeDisable)
            if let connectedRecord {
                publishSessionLocked(instance: instance, record: connectedRecord)
            }
        }
    }

    func currentAdvancedMicrophoneTargetFormatLocked(instance: UnsafeMutableRawPointer) throws -> AdvancedMicrophoneAudioTargetFormat {
        let channelID = TT_GetMyChannelID(instance)
        guard channelID > 0 else {
            throw TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.notInChannel"))
        }

        var channel = Channel()
        guard TT_GetChannel(instance, channelID, &channel) != 0 else {
            throw TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.notInChannel"))
        }

        let audioCodec = channel.audiocodec
        switch audioCodec.nCodec {
        case OPUS_CODEC:
            let channels = max(1, min(2, Int(audioCodec.opus.nChannels)))
            let txInterval = audioCodec.opus.nTxIntervalMSec > 0 ? audioCodec.opus.nTxIntervalMSec : 20
            return AdvancedMicrophoneAudioTargetFormat(
                sampleRate: Double(audioCodec.opus.nSampleRate),
                channels: channels,
                txIntervalMSec: txInterval
            )

        case SPEEX_CODEC:
            return AdvancedMicrophoneAudioTargetFormat(
                sampleRate: sampleRate(forSpeexBandmode: audioCodec.speex.nBandmode),
                channels: audioCodec.speex.bStereoPlayback != 0 ? 2 : 1,
                txIntervalMSec: audioCodec.speex.nTxIntervalMSec > 0 ? audioCodec.speex.nTxIntervalMSec : 20
            )

        case SPEEX_VBR_CODEC:
            return AdvancedMicrophoneAudioTargetFormat(
                sampleRate: sampleRate(forSpeexBandmode: audioCodec.speex_vbr.nBandmode),
                channels: audioCodec.speex_vbr.bStereoPlayback != 0 ? 2 : 1,
                txIntervalMSec: audioCodec.speex_vbr.nTxIntervalMSec > 0 ? audioCodec.speex_vbr.nTxIntervalMSec : 20
            )

        default:
            return AdvancedMicrophoneAudioTargetFormat(sampleRate: 48_000, channels: 1, txIntervalMSec: 20)
        }
    }

    func sampleRate(forSpeexBandmode bandmode: Int32) -> Double {
        switch bandmode {
        case 1:
            return 16_000
        case 2:
            return 32_000
        default:
            return 8_000
        }
    }

    func applyOutputGainLocked(instance: UnsafeMutableRawPointer, gainDB: Double) {
        // Master output gain is applied by our render engine on the muxed stream.
        outputRenderEngine.setMasterGainDB(gainDB)
    }

    // MARK: - Jitter Control

    func applyJitterControlLocked(instance: UnsafeMutableRawPointer, userID: Int32) {
        let enabled = preferencesStore.preferences.adaptiveJitterBuffer
        var config = JitterConfig()
        config.nFixedDelayMSec = 0
        config.bUseAdativeDejitter = enabled ? 1 : 0
        config.nMaxAdaptiveDelayMSec = enabled ? 1000 : 0
        config.nActiveAdaptiveDelayMSec = 0
        _ = TT_SetUserJitterControl(instance, userID, StreamType(STREAMTYPE_VOICE.rawValue), &config)
    }

    // MARK: - Hear Myself

    func toggleHearMyself(completion: @escaping @MainActor (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, let instance = self.instance else { return }
            guard TT_GetMyUserID(instance) > 0 else { return }
            let newEnabled = !self.hearMyselfEnabled
            self.hearMyselfEnabled = newEnabled
            // LOCAL monitor — no SDK round-trip. When on, the mic-chunk path feeds
            // your own processed audio straight into the output mixer (see
            // insertAdvancedMicrophoneAudioChunkLocked), so you hear yourself with
            // only local buffering latency instead of mic→server→back. When off,
            // drop the monitor source.
            if newEnabled == false && self.previewMonitorEnabled == false {
                self.outputRenderEngine.removeUser(self.localMonitorEngineKey)
            }
            DispatchQueue.main.async { completion(newEnabled) }
        }
    }

    /// Connected-mode mic preview: monitor the live mic through the output engine (the
    /// input device is owned by the live capture, so a second capture can't open). Shares
    /// the local-monitor source with hearMyself, and is fed before the transmit gate, so it
    /// plays while muted too.
    ///
    /// Turns the preview monitor on and reports whether it did: when the live engine is
    /// running, or when muted in a channel, where it starts the engine with the gate
    /// closed. Otherwise (disconnected, or outside a channel, where the engine has no
    /// target format) it reports false and the caller opens its own capture.
    func startPreviewMonitorIfLiveMicrophone(completion: @escaping @MainActor (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            var live = self.instance != nil && (self.isAnyMicrophoneEngineRunning || self.inputAudioReady)
            // Muted in a channel: start the live engine with the gate closed and
            // preview that, so unmuting and muting again only move the gate and the
            // preview never drops out. Outside a channel there is no target format
            // for the engine, and the preview opens its own capture instead.
            if live == false,
               let instance = self.instance,
               TT_GetMyChannelID(instance) > 0,
               AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                self.previewMonitorEnabled = true
                do {
                    try self.ensureAdvancedMicrophoneInputReadyLocked(instance: instance)
                    AudioLogger.log("preview: live engine started muted for the preview")
                    live = true
                } catch {
                    AudioLogger.log("preview: live engine start failed — %@", error.localizedDescription)
                    self.previewMonitorEnabled = false
                }
            }
            if live { self.previewMonitorEnabled = true }
            DispatchQueue.main.async { completion(live) }
        }
    }

    /// Turns the preview monitor on or off. Off, it also stops an engine that was running
    /// only for the preview (muted: started by startPreviewMonitorIfLiveMicrophone).
    func setPreviewMonitor(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.previewMonitorEnabled = enabled
            if enabled == false && self.hearMyselfEnabled == false {
                self.outputRenderEngine.removeUser(self.localMonitorEngineKey)
            }
            // An engine kept running only for the preview (muted, "both" mode not
            // arming it) goes when the preview does.
            if enabled == false,
               self.voiceTransmissionEnabled == false,
               let instance = self.instance,
               self.isAnyMicrophoneEngineRunning || self.inputAudioReady {
                self.stopAdvancedMicrophoneInputLocked(instance: instance, reason: "preview stopped while muted")
                self.inputAudioReady = false
                self.advancedMicrophoneTargetFormat = nil
            }
        }
    }

    // MARK: - Recording

    func startMuxedRecording(folder: URL, format: AudioFileFormat, completion: @escaping @MainActor (Result<String, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self, let instance = self.instance, let record = self.connectedRecord else {
                DispatchQueue.main.async { completion(.failure(TeamTalkConnectionError.connectionFailed)) }
                return
            }
            let channelID = TT_GetMyChannelID(instance)
            guard channelID > 0 else {
                DispatchQueue.main.async { completion(.failure(TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.notInChannel")))) }
                return
            }
            var channel = Channel()
            guard TT_GetChannel(instance, channelID, &channel) != 0 else {
                DispatchQueue.main.async { completion(.failure(TeamTalkConnectionError.internalError(L10n.text("connectedServer.audio.error.notInChannel")))) }
                return
            }
            // Check CHANNEL_NO_RECORDING flag (unless user has USERRIGHT_RECORD_VOICE).
            if (channel.uChannelType & UInt32(CHANNEL_NO_RECORDING.rawValue)) != 0 {
                var account = UserAccount()
                let hasRecordRight = TT_GetMyUserAccount(instance, &account) != 0
                    && (account.uUserRights & UInt32(USERRIGHT_RECORD_VOICE.rawValue)) != 0
                if !hasRecordRight {
                    DispatchQueue.main.async { completion(.failure(TeamTalkConnectionError.internalError(L10n.text("recording.error.channelNoRecording")))) }
                    return
                }
            }
            var audioCodec = channel.audiocodec
            let ext = Self.fileExtension(for: format)
            let timestamp = Self.recordingTimestamp()
            let fileName = "\(timestamp) Conference\(ext)"
            let filePath = folder.appendingPathComponent(fileName).path

            let streamTypes = StreamTypes(UInt32(STREAMTYPE_VOICE.rawValue) | UInt32(STREAMTYPE_MEDIAFILE_AUDIO.rawValue))
            let ok = filePath.withCString { cPath in
                TT_StartRecordingMuxedStreams(instance, streamTypes, &audioCodec, cPath, format)
            }
            guard ok != 0 else {
                DispatchQueue.main.async { completion(.failure(TeamTalkConnectionError.internalError(L10n.text("recording.error.startFailed")))) }
                return
            }
            self.recordingMuxedActive = true
            self.recordingFolder = folder
            self.recordingFormat = format
            self.publishSessionLocked(instance: instance, record: record)
            DispatchQueue.main.async { completion(.success(fileName)) }
        }
    }

    func stopMuxedRecording(completion: (@MainActor () -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self, let instance = self.instance else {
                if let completion { DispatchQueue.main.async { completion() } }
                return
            }
            if self.recordingMuxedActive {
                _ = TT_StopRecordingMuxedAudioFile(instance)
                self.recordingMuxedActive = false
                if let record = self.connectedRecord {
                    self.publishSessionLocked(instance: instance, record: record)
                }
            }
            if let completion { DispatchQueue.main.async { completion() } }
        }
    }

    func restartMuxedRecordingForChannelChange() {
        guard recordingMuxedActive, let folder = recordingFolder else { return }
        let format = recordingFormat
        stopMuxedRecording { [weak self] in
            self?.startMuxedRecording(folder: folder, format: format) { _ in }
        }
    }

    func startSeparateRecording(folder: URL, format: AudioFileFormat, completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self, let instance = self.instance, let record = self.connectedRecord else {
                DispatchQueue.main.async { completion(.failure(TeamTalkConnectionError.connectionFailed)) }
                return
            }
            let folderPath = folder.path
            var users = self.fetchServerUsersLocked(instance: instance)
            var localUser = User()
            localUser.nUserID = TT_LOCAL_USERID
            users.append(localUser)
            for user in users {
                folderPath.withCString { cPath in
                    _ = TT_SetUserMediaStorageDirEx(instance, user.nUserID, cPath, nil, format, 1000)
                }
            }
            self.recordingSeparateActive = true
            self.recordingFolder = folder
            self.recordingFormat = format
            self.publishSessionLocked(instance: instance, record: record)
            DispatchQueue.main.async { completion(.success(())) }
        }
    }

    func stopSeparateRecording(completion: (@MainActor () -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self, let instance = self.instance else {
                if let completion { DispatchQueue.main.async { completion() } }
                return
            }
            if self.recordingSeparateActive {
                var users = self.fetchServerUsersLocked(instance: instance)
                var localUser = User()
                localUser.nUserID = TT_LOCAL_USERID
                users.append(localUser)
                let emptyPath = ""
                for user in users {
                    emptyPath.withCString { cPath in
                        _ = TT_SetUserMediaStorageDir(instance, user.nUserID, cPath, nil, self.recordingFormat)
                    }
                }
                self.recordingSeparateActive = false
                if let record = self.connectedRecord {
                    self.publishSessionLocked(instance: instance, record: record)
                }
            }
            if let completion { DispatchQueue.main.async { completion() } }
        }
    }

    func setUserMediaStorageDirForNewUser(_ userID: Int32) {
        guard recordingSeparateActive, let folder = recordingFolder else { return }
        let folderPath = folder.path
        let format = recordingFormat
        queue.async { [weak self] in
            guard let self, let instance = self.instance else { return }
            folderPath.withCString { cPath in
                _ = TT_SetUserMediaStorageDir(instance, userID, cPath, nil, format)
            }
        }
    }

    nonisolated static func fileExtension(for format: AudioFileFormat) -> String {
        switch format {
        case AFF_WAVE_FORMAT: return ".wav"
        case AFF_CHANNELCODEC_FORMAT: return ".ogg"
        case AFF_MP3_16KBIT_FORMAT, AFF_MP3_32KBIT_FORMAT, AFF_MP3_64KBIT_FORMAT,
             AFF_MP3_128KBIT_FORMAT, AFF_MP3_256KBIT_FORMAT, AFF_MP3_320KBIT_FORMAT:
            return ".mp3"
        default: return ".wav"
        }
    }

    nonisolated static func recordingTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    // MARK: - Master Mute

    func toggleMasterMute(completion: @escaping @MainActor (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, self.instance != nil else { return }
            let newMuted = !self.masterMuted
            self.outputRenderEngine.setMuted(newMuted)
            self.masterMuted = newMuted
            SoundPlayer.shared.play(newMuted ? .muteAll : .unmuteAll)
            DispatchQueue.main.async {
                completion(newMuted)
            }
        }
    }

    nonisolated static func teamTalkVolume(for gainDB: Double) -> INT32 {
        let defaultVolume = Double(SOUND_VOLUME_DEFAULT.rawValue)
        let minVolume = Double(SOUND_VOLUME_MIN.rawValue)
        let maxVolume = Double(SOUND_VOLUME_MAX.rawValue)
        let linear = pow(10.0, gainDB / 20.0)
        let scaled = defaultVolume * linear
        let clamped = min(max(scaled.rounded(), minVolume), maxVolume)
        return INT32(clamped)
    }

    // Percent <-> SDK volume uses a GEOMETRIC (perceptually-uniform / dB-linear) curve:
    // 50% = SOUND_VOLUME_DEFAULT (unity), 100% = SOUND_VOLUME_MAX, 0% = silence. Each
    // percent is a constant ~0.6 dB step, so the slider sounds even across its range. A
    // plain linear-gain mapping made the top half brutal — at SOUND_VOLUME_MAX=32000
    // (32x), 50->51% jumped 1x->1.6x (~+4 dB) while 99->100% barely moved.
    nonisolated static func userVolumeFromPercent(_ percent: Double) -> INT32 {
        let pct = min(max(percent, 0), 100)
        if pct <= 0 { return INT32(SOUND_VOLUME_MIN.rawValue) }
        let defaultVolume = Double(SOUND_VOLUME_DEFAULT.rawValue)
        let maxVolume = Double(SOUND_VOLUME_MAX.rawValue)
        let ratio = pow(maxVolume / defaultVolume, (pct - 50) / 50)
        let raw = (defaultVolume * ratio).rounded()
        return INT32(min(max(raw, 1), maxVolume))
    }

    nonisolated static func percentFromUserVolume(_ volume: INT32) -> Int {
        let v = Double(volume)
        if v <= 0 { return 0 }
        let defaultVolume = Double(SOUND_VOLUME_DEFAULT.rawValue)
        let maxVolume = Double(SOUND_VOLUME_MAX.rawValue)
        let pct = 50 + 50 * (log(v / defaultVolume) / log(maxVolume / defaultVolume))
        return Int(min(max(pct.rounded(), 0), 100))
    }

    /// Stable per-server scope used to namespace stored per-user volumes (issue #24).
    /// Host:port identifies the physical server, so it is shared correctly across
    /// duplicate saved entries that point to the same server. Host is lowercased for
    /// case-insensitive matching.
    nonisolated static func serverVolumeScope(for record: SavedServerRecord) -> String {
        "\(record.host.lowercased()):\(record.tcpPort)"
    }

    nonisolated static func formatGainDB(_ value: Double) -> String {
        let rounded = AppPreferences.clampGainDB(value)
        if rounded > 0 {
            return String(format: "+%.0f dB", rounded)
        }
        return String(format: "%.0f dB", rounded)
    }

    // MARK: - Hardware change handling

    func extendDeviceChangeSuppressionLocked(duration: TimeInterval) {
        suppressDeviceChangeUntil = max(suppressDeviceChangeUntil, Date().addingTimeInterval(duration))
    }

    func processAudioHardwareChangeLocked(selector: UInt32) {
        if Date() < suppressDeviceChangeUntil {
            // Look again once the suppression ends rather than dropping the change: a
            // device replugged while the sound system restarts would otherwise stay
            // unnoticed until something else changes. The check compares state, so it
            // does nothing when the suppressed event was our own aggregate churn.
            AudioLogger.log("processAudioHardwareChange: suppressed, rechecking when it ends")
            audioHardwareChangeWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                self?.processAudioHardwareChangeLocked(selector: selector)
            }
            audioHardwareChangeWorkItem = workItem
            let delay = max(suppressDeviceChangeUntil.timeIntervalSinceNow, 0) + 0.5
            queue.asyncAfter(deadline: .now() + delay, execute: workItem)
            return
        }

        let previous = lastAudioRoutingSnapshot
        // The SDK's device list is stale after any change; the snapshot below doesn't read
        // it (it asks CoreAudio), the device picker does.
        cachedAudioDeviceCatalog = nil
        let current = makeAudioRoutingSnapshotLocked()

        let preferences = preferencesStore.preferences
        let reaction = Self.audioRouteReaction(
            previous: previous,
            current: current,
            inputPreference: preferences.preferredInputDevice,
            outputPreference: preferences.preferredOutputDevice,
            selector: selector,
            outputOpen: outputAudioReady,
            inputOpen: isAnyMicrophoneEngineRunning || inputAudioReady,
            microphoneAwaitingInput: microphoneAwaitingInputDevice != nil
        )

        AudioLogger.log(
            "processAudioHardwareChange: selector=0x%08X reaction=%@ in=%@ out=%@ inID=%@ outEngine=%@ outID=%@",
            selector,
            String(describing: reaction),
            current.resolvedInputUID ?? "nil",
            current.preferredOutputPersistentID ?? "default",
            current.inputDeviceObjectID.map { String($0) } ?? "nil",
            current.outputEngineDeviceUID ?? "nil",
            current.outputEngineDeviceObjectID.map { String($0) } ?? "nil"
        )

        lastAudioRoutingSnapshot = current

        guard reaction != .none,
              let instance,
              let record = connectedRecord,
              outputAudioReady || inputAudioReady || isAnyMicrophoneEngineRunning
                || microphoneAwaitingInputDevice != nil else {
            AudioLogger.log("processAudioHardwareChange: catalog refresh only")
            return
        }

        if reaction == .switchOutput {
            // Only the output moved: rebind our render engine, as choosing another output
            // in Preferences does. The microphone keeps running, uninterrupted.
            do {
                AudioLogger.log("processAudioHardwareChange: switching the output only")
                try reinitializeAudioDevicesLocked(instance: instance, preferences: preferences,
                                                   reinitInput: false, reinitOutput: true)
                if previous?.defaultOutputUID != current.defaultOutputUID {
                    restartSpeakerTapForAECLocked(instance: instance)
                }
                publishSessionLocked(instance: instance, record: record)
                return
            } catch {
                AudioLogger.log("processAudioHardwareChange: output switch failed (%@) — restarting the sound system",
                                error.localizedDescription)
            }
        }

        AudioLogger.log("processAudioHardwareChange: restarting sound system for route change")
        restartSoundSystem { [weak self] result in
            guard let self else { return }
            if case .success = result,
               let instance = self.instance,
               let record = self.connectedRecord {
                self.publishSessionLocked(instance: instance, record: record)
            }
        }
    }

    func captureAudioRoutingSnapshotLocked() {
        lastAudioRoutingSnapshot = makeAudioRoutingSnapshotLocked()
    }

    func makeAudioRoutingSnapshotLocked() -> AudioRoutingSnapshot {
        let preferences = preferencesStore.preferences
        let resolvedInput = InputAudioDeviceResolver.resolveCurrentInputDevice(
            for: preferences.preferredInputDevice
        )
        let outputPreference = preferences.preferredOutputDevice

        // Whether the chosen output is there is asked of CoreAudio, in the same scan that
        // finds the engine's device, every time. It used to be read from the SDK's device
        // catalog when that happened to be cached and assumed true when it wasn't — and
        // the catalog is emptied on every hardware change, so two snapshots of the same
        // devices could disagree, and the sound system restarted over nothing (after an
        // unmute with "No output" chosen, say).
        let chosenOutputPresent: Bool
        let outputEngineDevice: InputAudioDeviceResolver.OutputAudioDeviceInfo?
        if outputPreference.usesNoOutput {
            chosenOutputPresent = true
            outputEngineDevice = nil
        } else {
            let outputs = InputAudioDeviceResolver.availableOutputDevices()
            chosenOutputPresent = outputPreference.usesSystemDefault
                || InputAudioDeviceResolver.resolveOutputDevice(
                    persistentID: outputPreference.persistentID,
                    displayName: outputPreference.displayName,
                    in: outputs
                ) != nil
            outputEngineDevice = InputAudioDeviceResolver.outputEngineDevice(for: outputPreference, in: outputs)
        }

        return AudioRoutingSnapshot(
            resolvedInputUID: resolvedInput?.uid,
            defaultInputUID: InputAudioDeviceResolver.defaultInputDeviceUID(),
            defaultOutputUID: InputAudioDeviceResolver.defaultOutputDeviceUID(),
            preferredOutputPersistentID: outputPreference.persistentID,
            chosenOutputPresent: chosenOutputPresent,
            activeInputSampleRate: resolvedInput?.nominalSampleRate ?? 0,
            inputDeviceObjectID: resolvedInput.flatMap { InputAudioDeviceResolver.audioDeviceID(forUID: $0.uid) },
            outputEngineDeviceUID: outputEngineDevice?.uid,
            outputEngineDeviceObjectID: outputEngineDevice?.deviceID
        )
    }

    /// What a hardware change calls for.
    enum AudioRouteReaction: Equatable {
        case none
        /// Only the output moved: rebind the render engine; the microphone keeps running.
        case switchOutput
        /// The input moved, or an output that isn't open needs opening: the full restart.
        case restartSoundSystem
    }

    /// Compares the routing before and after a hardware change.
    ///
    /// The input moved when: the open microphone's device came back under a new object ID
    /// (a replug or a coreaudiod restart hand out new IDs while every UID stays the same,
    /// and the stream opened on the old one is dead); the system default input changed
    /// while it is the one used; the chosen input went away; the chosen input came back
    /// while the microphone waits for it; or its sample rate changed.
    ///
    /// The output moved when: the open output engine's device is another device, or the
    /// same one under a new object ID; the system default output changed while it is the
    /// one used; or the chosen output went away or came back.
    nonisolated static func audioRouteReaction(
        previous: AudioRoutingSnapshot?,
        current: AudioRoutingSnapshot,
        inputPreference: AudioDevicePreference,
        outputPreference: AudioDevicePreference,
        selector: UInt32,
        outputOpen: Bool,
        inputOpen: Bool,
        microphoneAwaitingInput: Bool
    ) -> AudioRouteReaction {
        guard let previous else { return .none }

        let explicitInput = inputPreference.usesSystemDefault == false
        let inputMoved =
            (inputOpen
                && previous.resolvedInputUID == current.resolvedInputUID
                && previous.inputDeviceObjectID != current.inputDeviceObjectID)
            || (inputPreference.usesSystemDefault && previous.defaultInputUID != current.defaultInputUID)
            || (explicitInput && previous.resolvedInputUID != nil && current.resolvedInputUID == nil)
            || (explicitInput && microphoneAwaitingInput
                && previous.resolvedInputUID == nil && current.resolvedInputUID != nil)
            || (selector == kAudioDevicePropertyNominalSampleRate
                && previous.resolvedInputUID == current.resolvedInputUID
                && previous.activeInputSampleRate != current.activeInputSampleRate)
        if inputMoved { return .restartSoundSystem }

        let outputMoved =
            (outputOpen
                && (previous.outputEngineDeviceUID != current.outputEngineDeviceUID
                    || previous.outputEngineDeviceObjectID != current.outputEngineDeviceObjectID))
            || (outputPreference.usesSystemDefault && previous.defaultOutputUID != current.defaultOutputUID)
            || (outputPreference.usesNoOutput == false
                && previous.chosenOutputPresent != current.chosenOutputPresent)
        guard outputMoved, outputPreference.usesNoOutput == false else { return .none }
        // An output that isn't open has no engine to rebind: the restart opens it.
        return outputOpen ? .switchOutput : .restartSoundSystem
    }
}
