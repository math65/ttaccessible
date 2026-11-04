//
//  ConnectedServerViewController.swift
//  ttaccessible
//
//  Created by Mathieu Martin on 17/03/2026.
//

import AppKit
import UniformTypeIdentifiers

// MARK: - AudioGainControlView (see AudioGainControlView.swift)

// Row view qui ne remonte pas les custom actions de ses enfants vers VoiceOver.
final class ServerTreeRowView: NSTableRowView {
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { nil }
}

// Cellule d'étiquette qui transmet l'action « presser » de VoiceOver (VO-Espace)
// à une closure, pour que VO-Espace active une ligne comme le fait la touche Entrée.
// Sans cela, VO-Espace ne fait rien sur ces étiquettes et seule Entrée permet de
// rejoindre un serveur / un salon.
final class PressActionTextField: NSTextField {
    var onPress: (() -> Void)?
    var onShowMenu: (() -> Bool)?

    override func accessibilityPerformShowMenu() -> Bool {
        onShowMenu?() ?? super.accessibilityPerformShowMenu()
    }

    /// Whether VoiceOver hears the tooltip as help. Off where the tooltip only repeats
    /// the accessibility label: the channel tree sets both to the row's full text, so a
    /// truncated row can still be read with the mouse, and every row — a long topic
    /// most of all — was spoken twice, once as its label and again as help.
    var speaksToolTipAsHelp = true

    override func accessibilityHelp() -> String? {
        speaksToolTipAsHelp ? super.accessibilityHelp() : nil
    }

    /// Whether VoiceOver hears the label as the value too, instead of the text on screen.
    /// On where the label already says everything the field shows: a channel with a topic
    /// displays it on a second line, so the value (name, line break, topic) differed from
    /// the label (name, "Topic:", topic) and VoiceOver read both — the name and topic, then
    /// the whole row again. When the two match, as on every user row, it reads the row once.
    /// The text VoiceOver fetches by character range must match too: fixing the value alone
    /// left the range text (name, line break, topic) and topic rows still read twice.
    /// VoiceOver asks the cell for that text, so the cell below serves the label there.
    var readsLabelAsValue = false

    override class var cellClass: AnyClass? {
        get { PressActionTextFieldCell.self }
        set {}
    }

    override func accessibilityValue() -> String? {
        readsLabelAsValue ? accessibilityLabel() : super.accessibilityValue()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return super.accessibilityPerformPress() }
        onPress()
        return true
    }
}

/// The accessibility element behind a `PressActionTextField` is its cell, and the cell is
/// what VoiceOver asks for the text by character range. When the field reads its label as
/// its value, the cell gives that same label here instead of the text on screen.
final class PressActionTextFieldCell: NSTextFieldCell {
    private var rowLabel: String? {
        guard let field = controlView as? PressActionTextField, field.readsLabelAsValue else { return nil }
        return field.accessibilityLabel() ?? ""
    }

    // NSTextFieldCell answers VoiceOver through the attribute API, not the NSAccessibility
    // methods (overriding those changed nothing, measured), so the text is served here.
    @available(macOS, deprecated: 10.10)
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        guard let label = rowLabel as NSString? else { return super.accessibilityAttributeValue(attribute) }
        switch attribute {
        case .numberOfCharacters:
            return label.length
        case .visibleCharacterRange:
            return NSValue(range: NSRange(location: 0, length: label.length))
        default:
            return super.accessibilityAttributeValue(attribute)
        }
    }

    @available(macOS, deprecated: 10.10)
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.ParameterizedAttribute, forParameter parameter: Any?) -> Any? {
        guard let label = rowLabel as NSString?,
              attribute == .stringForRange || attribute == .attributedStringForRange,
              let range = (parameter as? NSValue)?.rangeValue
        else { return super.accessibilityAttributeValue(attribute, forParameter: parameter) }
        let text = label.substring(with: NSIntersectionRange(range, NSRange(location: 0, length: label.length)))
        return attribute == .stringForRange ? text : NSAttributedString(string: text)
    }
}


final class ConnectedServerViewController: NSViewController {
    enum Column {
        static let main = NSUserInterfaceItemIdentifier("main")
        static let chat = NSUserInterfaceItemIdentifier("chat")
    }

    enum SelectionKey: Equatable {
        case channel(Int32)
        case user(Int32)
    }

    let preferencesStore: AppPreferencesStore
    let connectionController: TeamTalkConnectionController
    let menuState: SavedServersMenuState
    unowned let appDelegate: AppDelegate
    let outlineView = ConnectedServerOutlineView(frame: .zero)
    let chatTableView = ChatTableView(frame: .zero)
    let historyTableView = NSTableView(frame: .zero)
    let channelsScrollView = NSScrollView(frame: .zero)
    let chatScrollView = NSScrollView(frame: .zero)
    let historyScrollView = NSScrollView(frame: .zero)
    let titleLabel = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")
    let audioStatusLabel = NSTextField(labelWithString: "")
    let chatTitleLabel = NSTextField(labelWithString: "")
    let historyTitleLabel = NSTextField(labelWithString: "")
    let messageField = NSTextField(frame: .zero)
    let sendButton = NSButton(title: "", target: nil, action: nil)
    let microphoneButton = NSButton(title: "", target: nil, action: nil)
    let collapsibleVideoPanel = CollapsibleVideoPanelView()
    lazy var channelMixerCoordinator = ChannelMixerCoordinator(controller: connectionController)
    lazy var channelMixerSectionView: NSView = buildChannelMixerSection()
    lazy var channelMixerKeyboardController = ChannelMixerKeyboardController(
        coordinator: channelMixerCoordinator,
        // The window-wide level shortcuts drive the window's own sliders, which own the
        // value and its persistence. 1 % per arrow, 10 % per page key, Home/End to the
        // ends — MixerLevelMove is the one place that says so.
        masterVolumeAdjust: { [weak self] move in self?.outputGainControl.adjustAndDescribe(move: move) },
        mediaVolumeAdjust: { [weak self] move in self?.mediaGainControl.adjustAndDescribe(move: move) }
    )
    let embeddedMediaStreamingControls = MediaStreamingPlayerViewController()
    var lastVideoDisplayState = VideoDisplayState.empty
    lazy var inputGainControl = AudioGainControlView(
        title: L10n.text("connectedServer.audio.inputGain.label"),
        accessibilityLabel: L10n.text("connectedServer.audio.inputGain.accessibilityLabel")
    ) { [weak self] value in
        self?.applyInputGain(value)
    }
    lazy var outputGainControl = AudioGainControlView(
        title: L10n.text("connectedServer.audio.outputGain.label"),
        accessibilityLabel: L10n.text("connectedServer.audio.outputGain.accessibilityLabel")
    ) { [weak self] value in
        self?.applyOutputGain(value)
    }
    lazy var soundEffectsGainControl = AudioGainControlView(
        title: L10n.text("connectedServer.audio.soundEffectsGain.label"),
        accessibilityLabel: L10n.text("connectedServer.audio.soundEffectsGain.accessibilityLabel")
    ) { [weak self] value in
        self?.applySoundEffectsGain(value)
    }
    /// The media bus (02c234f) — every media stream at once. It had no control of its own
    /// while the levels lived in the mixer; this is its home.
    lazy var mediaGainControl = AudioGainControlView(
        title: L10n.text("connectedServer.audio.mediaGain.label"),
        accessibilityLabel: L10n.text("connectedServer.audio.mediaGain.accessibilityLabel")
    ) { [weak self] value in
        self?.applyMediaGain(value)
    }
    lazy var contextMenu: NSMenu = makeContextMenu()
    /// The window's two panes; kept so the first launch can position the divider.
    private weak var connectedSplitView: ConnectedServerSplitView?

    var session: ConnectedServerSession
    var localMuteState: [Int32: Bool] = [:]
    var localMediaFileMuteState: [Int32: Bool] = [:]
    var selectedKey: SelectionKey?
    var needsInitialFocus = true
    var lastAnnouncedChannelID: Int32 = 0
    var lastAnnouncedChannelMessageID: UUID?
    var lastAnnouncedHistoryEntryID: UUID?
    let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    let relativeTimeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .named
        return formatter
    }()

    func formattedTime(for date: Date) -> String {
        if preferencesStore.preferences.useRelativeTimestamps {
            return relativeTimeFormatter.localizedString(for: date, relativeTo: Date())
        }
        return timeFormatter.string(from: date)
    }

    init(
        session: ConnectedServerSession,
        preferencesStore: AppPreferencesStore,
        connectionController: TeamTalkConnectionController,
        menuState: SavedServersMenuState,
        appDelegate: AppDelegate
    ) {
        self.session = session
        self.preferencesStore = preferencesStore
        self.connectionController = connectionController
        self.menuState = menuState
        self.appDelegate = appDelegate
        super.init(nibName: nil, bundle: nil)
        embeddedMediaStreamingControls.actions = self
        collapsibleVideoPanel.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func loadView() {
        view = NSView()
        configureUI()
        applySession(session, preserveSelection: false)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        connectedSplitView?.applyDefaultPositionIfNeeded()
        configureKeyViewLoop()
        focusOutlineIfNeeded()
        startRelativeTimestampTimerIfNeeded()
    }

    func configureKeyViewLoop() {
        outlineView.nextKeyView = chatTableView
        chatTableView.nextKeyView = messageField
        messageField.nextKeyView = sendButton
        sendButton.nextKeyView = historyTableView
        historyTableView.nextKeyView = outlineView
        view.window?.recalculateKeyViewLoop()
    }

    func update(session: ConnectedServerSession) {
        applySession(session, preserveSelection: true)
        startRelativeTimestampTimerIfNeeded()
        channelMixerCoordinator.update(session: session)
    }

    func showReconnecting() {
        statusLabel.stringValue = L10n.text("connectedServer.reconnecting")
        NSAccessibility.post(element: statusLabel, notification: .valueChanged)
    }

    func focusChannels() {
        view.window?.makeFirstResponder(outlineView)
    }

    func focusChatHistory() {
        view.window?.makeFirstResponder(chatTableView)
    }

    func focusHistory() {
        view.window?.makeFirstResponder(historyTableView)
    }

    func focusChannelMixer() {
        // Unlike the other focus areas, a plain makeFirstResponder does not move the
        // VoiceOver cursor onto the mixer's virtual accessibility tree. Target the first
        // user strip (or the Mixer group itself when the channel has no other users) and
        // post an accessibility focus notification to move VO there.
        let overlay = channelMixerCoordinator.overlay
        let target: NSView = overlay.virtualStrips.first ?? overlay
        // Prepend "Channel Mixer" to the landed element's label for this one read so VO
        // speaks the region name first — a plain focus change would otherwise announce only
        // the element (the strip/area), swallowing the region context.
        (target as? MixerRegionAnnouncing)?.applyRegionPrefix(L10n.text("mixer.area.announce"))
        view.window?.makeFirstResponder(target)
        NSAccessibility.post(element: target, notification: .focusedUIElementChanged)
    }

    func focusMessageInput() {
        guard messageField.isHidden == false else {
            return
        }
        view.window?.makeFirstResponder(messageField)
    }

    func performJoinShortcut() {
        joinSelectedChannel(nil)
    }

    func performLeaveShortcut() {
        leaveCurrentChannel(nil)
    }

    func performMessagesShortcut() {
        focusMessageInput()
    }

    func performToggleMicrophoneShortcut(announceStatus: Bool = true) {
        toggleMicrophone(announceStatus: announceStatus)
    }

    func promptChangeNickname() {
        guard let window = view.window else {
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("connectedServer.identity.nickname.title")
        alert.informativeText = L10n.text("connectedServer.identity.nickname.message")
        alert.addButton(withTitle: L10n.text("common.save"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = session.currentNickname
        field.placeholderString = L10n.text("connectedServer.identity.nickname.placeholder")
        field.setAccessibilityLabel(L10n.text("connectedServer.identity.nickname.field"))
        alert.accessoryView = field

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        connectionController.changeNickname(to: field.stringValue) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success:
                self.announce(L10n.text("connectedServer.identity.nickname.updated"))
            case .failure(let error):
                self.presentActionError(error)
            }
        }
    }

    func promptChangeStatus() {
        guard let window = view.window else {
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("connectedServer.identity.status.title")
        alert.informativeText = L10n.text("connectedServer.identity.status.message")
        alert.addButton(withTitle: L10n.text("common.save"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        let modeButton = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26), pullsDown: false)
        TeamTalkStatusMode.allCases.forEach { mode in
            modeButton.addItem(withTitle: L10n.text(mode.localizationKey))
            modeButton.lastItem?.representedObject = mode.rawValue
        }
        if let index = TeamTalkStatusMode.allCases.firstIndex(of: session.currentStatusMode) {
            modeButton.selectItem(at: index)
        }
        modeButton.setAccessibilityLabel(L10n.text("connectedServer.identity.status.mode"))

        let genderButton = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26), pullsDown: false)
        TeamTalkGender.allCases.forEach { gender in
            genderButton.addItem(withTitle: L10n.text(gender.localizationKey))
            genderButton.lastItem?.representedObject = gender.rawValue
        }
        if let index = TeamTalkGender.allCases.firstIndex(of: session.currentGender) {
            genderButton.selectItem(at: index)
        }
        genderButton.setAccessibilityLabel(L10n.text("connectedServer.identity.status.gender"))

        let messageField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        messageField.stringValue = session.currentStatusMessage
        messageField.placeholderString = L10n.text("connectedServer.identity.status.placeholder")
        messageField.setAccessibilityLabel(L10n.text("connectedServer.identity.status.messageField"))

        let stack = NSStackView(views: [modeButton, genderButton, messageField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        alert.accessoryView = stack

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let selectedMode = TeamTalkStatusMode(
            rawValue: modeButton.selectedItem?.representedObject as? Int32 ?? TeamTalkStatusMode.available.rawValue
        ) ?? .available
        let selectedGender = TeamTalkGender(
            ttFileValue: genderButton.selectedItem?.representedObject as? Int ?? TeamTalkGender.neutral.rawValue
        )

        connectionController.changeStatus(mode: selectedMode, message: messageField.stringValue) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success:
                if selectedGender != self.session.currentGender {
                    self.connectionController.changeGender(selectedGender) { [weak self] genderResult in
                        guard let self else {
                            return
                        }
                        switch genderResult {
                        case .success:
                            self.announce(L10n.text("connectedServer.identity.status.updated"))
                        case .failure(let error):
                            self.presentActionError(error)
                        }
                    }
                } else {
                    self.announce(L10n.text("connectedServer.identity.status.updated"))
                }
            case .failure(let error):
                self.presentActionError(error)
            }
        }
    }

    func configureUI() {
        let backgroundView = NSVisualEffectView()
        backgroundView.material = .underWindowBackground
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        view = backgroundView

        titleLabel.font = .preferredFont(forTextStyle: .title2)

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2

        audioStatusLabel.textColor = .secondaryLabelColor
        audioStatusLabel.lineBreakMode = .byWordWrapping
        audioStatusLabel.maximumNumberOfLines = 2
        audioStatusLabel.setAccessibilityLabel(L10n.text("connectedServer.audio.status.accessibilityLabel"))

        chatTitleLabel.font = .preferredFont(forTextStyle: .headline)
        chatTitleLabel.stringValue = L10n.text("connectedServer.chat.title")

        historyTitleLabel.font = .preferredFont(forTextStyle: .headline)
        historyTitleLabel.stringValue = L10n.text("connectedServer.history.title")

        let column = NSTableColumn(identifier: Column.main)
        column.title = L10n.text("connectedServer.outline.column")
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        if #available(macOS 11.0, *) {
            outlineView.style = .sourceList
        }
        outlineView.rowSizeStyle = .default
        outlineView.focusRingType = .default
        outlineView.allowsMultipleSelection = true
        outlineView.delegate = self
        outlineView.dataSource = self
        outlineView.actionDelegate = self
        outlineView.setAccessibilityLabel(L10n.text("connectedServer.outline.accessibilityLabel"))
        outlineView.menu = contextMenu

        channelsScrollView.documentView = outlineView
        channelsScrollView.hasVerticalScroller = true
        channelsScrollView.borderType = .noBorder
        channelsScrollView.drawsBackground = false

        let chatColumn = NSTableColumn(identifier: Column.chat)
        chatColumn.title = L10n.text("connectedServer.chat.column")
        chatTableView.addTableColumn(chatColumn)
        chatTableView.headerView = nil
        if #available(macOS 11.0, *) {
            chatTableView.style = .inset
        }
        chatTableView.usesAlternatingRowBackgroundColors = false
        chatTableView.selectionHighlightStyle = .regular
        chatTableView.focusRingType = .default
        chatTableView.allowsEmptySelection = true
        chatTableView.rowSizeStyle = .large
        chatTableView.delegate = self
        chatTableView.dataSource = self
        chatTableView.setAccessibilityLabel(L10n.text("connectedServer.chat.history.accessibilityLabel"))
        chatTableView.onCopy = { [weak self] in self?.copySelectedChatMessage(nil) }

        let chatMenu = NSMenu()
        chatMenu.addItem(NSMenuItem(title: L10n.text("chat.contextMenu.copyMessage"), action: #selector(copySelectedChatMessage), keyEquivalent: "c"))
        chatTableView.menu = chatMenu

        chatScrollView.documentView = chatTableView
        chatScrollView.hasVerticalScroller = true
        chatScrollView.borderType = .noBorder
        chatScrollView.drawsBackground = false

        let historyColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history"))
        historyColumn.title = L10n.text("connectedServer.history.column")
        historyTableView.addTableColumn(historyColumn)
        historyTableView.headerView = nil
        if #available(macOS 11.0, *) {
            historyTableView.style = .inset
        }
        historyTableView.usesAlternatingRowBackgroundColors = false
        historyTableView.selectionHighlightStyle = .regular
        historyTableView.focusRingType = .default
        historyTableView.allowsEmptySelection = true
        historyTableView.rowSizeStyle = .default
        historyTableView.delegate = self
        historyTableView.dataSource = self
        historyTableView.setAccessibilityLabel(L10n.text("connectedServer.history.accessibilityLabel"))

        historyScrollView.documentView = historyTableView
        historyScrollView.hasVerticalScroller = true
        historyScrollView.borderType = .noBorder
        historyScrollView.drawsBackground = false

        messageField.placeholderString = L10n.text("connectedServer.chat.input.placeholder")
        messageField.delegate = self
        messageField.target = self
        messageField.action = #selector(sendCurrentMessage)
        messageField.setAccessibilityLabel(L10n.text("connectedServer.chat.input.accessibilityLabel"))
        // An NSTextField wraps by default: past the field's width the text went on to a second
        // line below the visible one, out of VoiceOver's visible range, and the arrow keys read
        // nothing. Scrolling keeps it on one line. Not usesSingleLineMode: it would flatten the
        // line breaks of a pasted message.
        messageField.cell?.wraps = false
        messageField.cell?.isScrollable = true

        sendButton.title = L10n.text("connectedServer.chat.send")
        sendButton.target = self
        sendButton.action = #selector(sendCurrentMessage)
        sendButton.setAccessibilityLabel(L10n.text("connectedServer.chat.send.accessibilityLabel"))

        microphoneButton.target = self
        microphoneButton.action = #selector(toggleMicrophone(_:))
        microphoneButton.bezelStyle = .rounded

        collapsibleVideoPanel.setExpanded(preferencesStore.preferences.videoPanelExpanded, notifyDelegate: false)
        collapsibleVideoPanel.translatesAutoresizingMaskIntoConstraints = false

        addChild(embeddedMediaStreamingControls)
        embeddedMediaStreamingControls.view.translatesAutoresizingMaskIntoConstraints = false

        // -- Two-pane layout --
        // The window used to be ONE tall column: server identity, channel tree, mixer, chat
        // and history all stacked, each with its own minimum height, fighting over a window
        // that was never tall enough — while a third of its width sat empty. The tree now
        // lives in a sidebar and everything else in the content pane, which is what gives
        // the mixer and the chat room to breathe.
        //
        // Reading order is deliberately UNCHANGED — sidebar (identity, mic, channels) then
        // content (video, media, mixer, chat, input, history) — so VoiceOver walks the app
        // in the same sequence as before, and Cmd+1…5 still land where they used to.

        let inputStack = NSStackView(views: [messageField, sendButton])
        inputStack.orientation = .horizontal
        inputStack.alignment = .centerY
        inputStack.spacing = 12
        inputStack.translatesAutoresizingMaskIntoConstraints = false

        channelsScrollView.translatesAutoresizingMaskIntoConstraints = false
        chatScrollView.translatesAutoresizingMaskIntoConstraints = false
        historyScrollView.translatesAutoresizingMaskIntoConstraints = false

        // The global levels are sliders in the window, where you can land on them
        // directly, rather than a strip inside the mixer behind another layer of
        // navigation. Output, input and sound effects keep the order they have always
        // had; media, which 02c234f put in the window before af9aa8e moved every level
        // into the mixer, comes back last, next to the streaming controls it governs.
        let audioControlsStack = NSStackView(views: [
            outputGainControl,
            inputGainControl,
            soundEffectsGainControl,
            mediaGainControl,
            embeddedMediaStreamingControls.view
        ])
        audioControlsStack.orientation = .vertical
        audioControlsStack.alignment = .leading
        audioControlsStack.spacing = 8
        audioControlsStack.translatesAutoresizingMaskIntoConstraints = false

        // Sidebar: who you are, your mic, and where you can go.
        let sidebarStack = NSStackView(views: [
            titleLabel,
            statusLabel,
            audioStatusLabel,
            microphoneButton,
            channelsScrollView
        ])
        sidebarStack.orientation = .vertical
        sidebarStack.alignment = .leading
        sidebarStack.spacing = 8
        sidebarStack.setCustomSpacing(14, after: audioStatusLabel)
        sidebarStack.setCustomSpacing(14, after: microphoneButton)
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false

        // Content: what is being heard and said.
        let mainStack = NSStackView(views: [
            collapsibleVideoPanel,
            audioControlsStack,
            channelMixerSectionView,
            chatTitleLabel,
            chatScrollView,
            inputStack,
            historyTitleLabel,
            historyScrollView
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 10
        mainStack.setCustomSpacing(4, after: chatTitleLabel)
        mainStack.setCustomSpacing(4, after: historyTitleLabel)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let sidebarContainer = NSVisualEffectView()
        sidebarContainer.material = .sidebar
        sidebarContainer.blendingMode = .behindWindow
        sidebarContainer.state = .followsWindowActiveState
        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false

        let contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        sidebarContainer.addSubview(sidebarStack)
        contentContainer.addSubview(mainStack)

        let splitView = ConnectedServerSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.addArrangedSubview(sidebarContainer)
        splitView.addArrangedSubview(contentContainer)
        splitView.autosaveName = "ConnectedServerSplit.v2"

        view.addSubview(splitView)
        connectedSplitView = splitView

        // A floor and a ceiling, both below `required` so the layout stays satisfiable:
        // the mixer keeps a usable size in a short window, and never eats a tall one.
        let mixerMinimumHeight = channelMixerSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 160)
        mixerMinimumHeight.priority = .defaultHigh
        let mixerMaximumHeight = channelMixerSectionView.heightAnchor.constraint(lessThanOrEqualToConstant: 320)
        mixerMaximumHeight.priority = .defaultHigh

        // The history is the one thing that can yield: it keeps a floor, but the chat is
        // what should grow when the window does.
        let historyHeight = historyScrollView.heightAnchor.constraint(equalToConstant: 150)
        historyHeight.priority = .defaultLow

        NSLayoutConstraint.activate([
            splitView.topAnchor.constraint(equalTo: view.topAnchor),
            splitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            sidebarStack.topAnchor.constraint(equalTo: sidebarContainer.topAnchor, constant: 20),
            sidebarStack.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 18),
            sidebarStack.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -18),
            sidebarStack.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor, constant: -18),
            channelsScrollView.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor),
            channelsScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
            microphoneButton.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor),

            mainStack.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 20),
            mainStack.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 20),
            mainStack.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -20),
            mainStack.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -20),
            collapsibleVideoPanel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            channelMixerSectionView.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            mixerMinimumHeight,
            mixerMaximumHeight,
            audioControlsStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            outputGainControl.widthAnchor.constraint(equalTo: audioControlsStack.widthAnchor),
            inputGainControl.widthAnchor.constraint(equalTo: audioControlsStack.widthAnchor),
            soundEffectsGainControl.widthAnchor.constraint(equalTo: audioControlsStack.widthAnchor),
            mediaGainControl.widthAnchor.constraint(equalTo: audioControlsStack.widthAnchor),
            embeddedMediaStreamingControls.view.widthAnchor.constraint(equalTo: audioControlsStack.widthAnchor),
            chatScrollView.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            chatScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            inputStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            historyScrollView.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            historyScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 110),
            historyHeight,
            sendButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 110)
        ])
    }

    func applySession(_ session: ConnectedServerSession, preserveSelection: Bool) {
        let previousSession = self.session
        if preserveSelection == false {
            selectedKey = nil
            localMuteState.removeAll()
            localMediaFileMuteState.removeAll()
        }

        self.session = session
        titleLabel.stringValue = session.displayName
        statusLabel.stringValue = session.statusText
        audioStatusLabel.stringValue = session.audioStatusText

        // Only reload chat/history tables when their data actually changed.
        if previousSession.channelChatHistory != session.channelChatHistory {
            applyIncrementalTableUpdate(
                tableView: chatTableView,
                previousCount: previousSession.channelChatHistory.count,
                newItems: session.channelChatHistory,
                oldItems: previousSession.channelChatHistory
            )
            scrollChatToBottomIfNeeded()
        }
        if previousSession.sessionHistory != session.sessionHistory {
            let shouldScrollHistoryToBottom = shouldScrollHistoryToBottomAfterReload()
            applyIncrementalTableUpdate(
                tableView: historyTableView,
                previousCount: previousSession.sessionHistory.count,
                newItems: session.sessionHistory,
                oldItems: previousSession.sessionHistory
            )
            scrollHistoryToBottomIfNeeded(shouldScroll: shouldScrollHistoryToBottom)
        }
        updateChatInputState()
        updateAudioControls()
        updateVideoSelectionFromTree()

        // Only reload the outline when the channel tree or user list changed.
        let treeChanged = previousSession.rootChannels != session.rootChannels
        if preserveSelection, treeChanged,
           let changedUserIDs = audioOnlyChangedUserIDs(from: previousSession.rootChannels,
                                                        to: session.rootChannels) {
            // Only someone's talking/muted flags moved — your own, above all, when you toggle
            // the microphone. Redraw those rows in place, as the audio runtime path does: a
            // full reload collapses, re-expands and re-selects the tree, and VoiceOver then
            // re-reads whatever row it is on before the "Microphone enabled" announcement.
            reloadVisibleUserRows(for: changedUserIDs)
        } else if treeChanged || !preserveSelection {
            let existingSelection = preserveSelection ? currentSelectionKey() ?? selectedKey : nil
            outlineView.reloadData()
            expandCurrentChannelPath()

            if restoreSelection(existingSelection) == false {
                selectDefaultRow()
            }
        }

        if preserveSelection == false {
            needsInitialFocus = true
        }
        updateMenuState()
        announceChannelChangeIfNeeded(previousChannelID: lastAnnouncedChannelID, newChannelID: session.currentChannelID)
        announceNewChannelMessageIfNeeded(previousSession: previousSession, newSession: session, preserveSelection: preserveSelection)
        announceNewHistoryEntryIfNeeded(previousSession: previousSession, newSession: session)
        lastAnnouncedChannelID = session.currentChannelID
        focusOutlineIfNeeded()
    }

    func applyAudioRuntimeUpdate(_ update: ConnectedServerAudioRuntimeUpdate) {
        var changedUserIDs = Set<Int32>()
        let updatedRoots = updateAudioState(
            in: session.rootChannels,
            updates: update.userAudioStates,
            changedUserIDs: &changedUserIDs
        )

        guard changedUserIDs.isEmpty == false
            || session.voiceTransmissionEnabled != update.voiceTransmissionEnabled
            || session.audioStatusText != update.audioStatusText
            || session.inputAudioReady != update.inputAudioReady
            || session.outputAudioReady != update.outputAudioReady else {
            return
        }

        session = ConnectedServerSession(
            savedServer: session.savedServer,
            displayName: session.displayName,
            currentNickname: session.currentNickname,
            currentStatusMode: session.currentStatusMode,
            currentStatusMessage: session.currentStatusMessage,
            currentGender: session.currentGender,
            statusText: session.statusText,
            currentChannelID: session.currentChannelID,
            isAdministrator: session.isAdministrator,
            rootChannels: updatedRoots,
            usersWithoutChannel: session.usersWithoutChannel,
            channelChatHistory: session.channelChatHistory,
            sessionHistory: session.sessionHistory,
            privateConversations: session.privateConversations,
            selectedPrivateConversationUserID: session.selectedPrivateConversationUserID,
            channelFiles: session.channelFiles,
            activeTransfers: session.activeTransfers,
            outputAudioReady: update.outputAudioReady,
            inputAudioReady: update.inputAudioReady,
            voiceTransmissionEnabled: update.voiceTransmissionEnabled,
            canSendBroadcast: session.canSendBroadcast,
            canBanUsers: session.canBanUsers,
            canKickUsers: session.canKickUsers,
            isNicknameLocked: session.isNicknameLocked,
            isStatusLocked: session.isStatusLocked,
            audioStatusText: update.audioStatusText,
            inputGainDB: session.inputGainDB,
            inputGainSetByChannel: session.inputGainSetByChannel,
            outputGainDB: session.outputGainDB,
            recordingActive: session.recordingActive,
            mediaStreamingActive: session.mediaStreamingActive,
            mediaStreamingFileName: session.mediaStreamingFileName,
            mediaStreamingHasVideo: session.mediaStreamingHasVideo
        )

        updateAudioControls()
        reloadVisibleUserRows(for: changedUserIDs)
        updateMenuState()
        updateVideoSelectionFromTree()
    }

    func applyVideoDisplay(_ state: VideoDisplayState) {
        lastVideoDisplayState = state
        collapsibleVideoPanel.updateVideoState(state)
    }

    func applyMediaStreamingProgress(_ progress: MediaStreamingProgress) {
        embeddedMediaStreamingControls.update(with: progress)
    }

    func updateVideoSelectionFromTree() {
        guard case .user(let user)? = selectedNode else {
            if session.mediaStreamingActive, session.mediaStreamingHasVideo, let me = session.currentUser {
                connectionController.setActiveVideoDisplayFromSelection(
                    userID: me.id,
                    hasMediaVideo: true
                )
            } else {
                connectionController.setActiveVideoDisplayFromSelection(userID: 0, hasMediaVideo: false)
            }
            return
        }
        connectionController.setActiveVideoDisplayFromSelection(
            userID: user.id,
            hasMediaVideo: user.isStreamingMediaFileVideo
        )
    }

    func updateMenuState() {
        let selectedUsers = selectedUserNodes()
            .filter { $0.isCurrentUser == false }
        let allSelectedUsers = selectedUserNodes()
        menuState.setConnectedState(
            hasSelectedChannel: selectedChannel != nil,
            isInChannel: session.currentChannelID > 0
        )
        let singleOtherUser = selectedUsers.count == 1 ? selectedUsers.first : nil
        let currentMuted: Bool = {
            guard let userID = singleOtherUser?.id else { return false }
            return localMuteState[userID] ?? singleOtherUser?.isMuted ?? false
        }()
        let currentMediaFileMuted: Bool = {
            guard let userID = singleOtherUser?.id else { return false }
            return localMediaFileMuteState[userID] ?? singleOtherUser?.isMediaFileMuted ?? false
        }()
        menuState.setSelectedUsersState(
            hasSelectedUsers: selectedUsers.isEmpty == false,
            hasSingleSelectedUser: allSelectedUsers.count == 1,
            hasSingleSelectedOtherUser: singleOtherUser != nil,
            isSelectedUserMuted: currentMuted,
            isSelectedUserMediaFileMuted: currentMediaFileMuted,
            isSelectedUserChannelOperator: singleOtherUser?.isChannelOperator ?? false,
            states: Dictionary(
                uniqueKeysWithValues: UserSubscriptionOption.allCases.map { option in
                    (option, selectedUsers.isEmpty == false && selectedUsers.allSatisfy { $0.isSubscriptionEnabled(option) })
                }
            )
        )
        menuState.setTransmitControl(transmitControlTarget()?.menuState)
        menuState.setMicrophoneMuted(session.voiceTransmissionEnabled == false)
        menuState.setRecordingActive(session.recordingActive)
        menuState.setMediaStreamingActive(session.mediaStreamingActive)
    }

    func updateChatInputState() {
        let isInChannel = session.currentChannelID > 0
        // Hidden, never disabled: on macOS 27.2, VoiceOver takes the label of a field that was
        // disabled and then enabled for its text — it read only as many characters as the
        // label has, and went silent past them. Measured against VoiceOver itself: disabled
        // then enabled breaks, hidden then shown reads everything. Set on a real change only,
        // this runs on every keystroke.
        if messageField.isHidden == isInChannel {
            messageField.isHidden = isInChannel == false
            sendButton.isHidden = isInChannel == false
        }
        sendButton.isEnabled = isInChannel && messageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if isInChannel == false {
            messageField.stringValue = ""
        }
    }

    func updateAudioControls() {
        microphoneButton.title = session.voiceTransmissionEnabled
            ? L10n.text("connectedServer.audio.microphone.disable")
            : L10n.text("connectedServer.audio.microphone.enable")
        microphoneButton.isEnabled = session.currentChannelID > 0 || session.voiceTransmissionEnabled
        // The button says what pressing it does — its own title — and nothing else. It used
        // to carry a fixed "Microphone control" label with the audio status as its value, so
        // VoiceOver read the server audio status line a second time, on the button, and never
        // read the title at all. The status stays where it belongs, in that line and on F9;
        // every route, the button included, announces "Microphone enabled/muted" itself
        // (toggleMicrophone(_:)).
        inputGainControl.setValue(
            session.inputGainDB,
            lockedReason: session.inputGainSetByChannel ? L10n.text("connectedServer.audio.inputGain.setByChannel") : nil
        )
        outputGainControl.setValue(session.outputGainDB)
        soundEffectsGainControl.setValue(preferencesStore.preferences.soundEffectsGainDB)
        mediaGainControl.setValue(preferencesStore.preferences.mediaGainDB)
        // The mixer's strips are drawn from a published snapshot of the channel's users
        // (levels, pan, mute, solo); rebuilding it here keeps them in step with the session.
        channelMixerCoordinator.refreshDisplay()
    }

    func applyIncrementalTableUpdate<T: Equatable>(
        tableView: NSTableView,
        previousCount: Int,
        newItems: [T],
        oldItems: [T]
    ) {
        if newItems.count >= oldItems.count,
           Array(newItems.prefix(oldItems.count)) == oldItems {
            let inserted = IndexSet(integersIn: oldItems.count ..< newItems.count)
            if inserted.isEmpty == false {
                tableView.beginUpdates()
                tableView.insertRows(at: inserted, withAnimation: [])
                tableView.endUpdates()
                return
            }
        }

        tableView.reloadData()
    }

    func updateAudioState(
        in channels: [ConnectedServerChannel],
        updates: [Int32: ConnectedUserAudioState],
        changedUserIDs: inout Set<Int32>
    ) -> [ConnectedServerChannel] {
        channels.map { channel in
            let updatedUsers = channel.users.map { user in
                guard let update = updates[user.id] else {
                    return user
                }
                guard user.isTalking != update.isTalking
                    || user.isMuted != update.isMuted
                    || user.isMediaFileMuted != update.isMediaFileMuted
                    || user.isStreamingMediaFileVideo != update.isStreamingMediaFileVideo else {
                    return user
                }
                changedUserIDs.insert(user.id)
                return ConnectedServerUser(
                    id: user.id,
                    username: user.username,
                    nickname: user.nickname,
                    channelID: user.channelID,
                    statusMode: user.statusMode,
                    statusMessage: user.statusMessage,
                    gender: user.gender,
                    isCurrentUser: user.isCurrentUser,
                    isAdministrator: user.isAdministrator,
                    isChannelOperator: user.isChannelOperator,
                    isTalking: update.isTalking,
                    isMuted: update.isMuted,
                    isMediaFileMuted: update.isMediaFileMuted,
                    isStreamingMediaFileVideo: update.isStreamingMediaFileVideo,
                    isAway: user.isAway,
                    isQuestion: user.isQuestion,
                    ipAddress: user.ipAddress,
                    clientName: user.clientName,
                    clientVersion: user.clientVersion,
                    volumeVoice: user.volumeVoice,
                    volumeMediaFile: user.volumeMediaFile,
                    subscriptionStates: user.subscriptionStates,
                    channelPathComponents: user.channelPathComponents,
                    nameDisplayStyle: user.nameDisplayStyle
                )
            }
            let updatedChildren = updateAudioState(in: channel.children, updates: updates, changedUserIDs: &changedUserIDs)
            return ConnectedServerChannel(
                id: channel.id,
                parentID: channel.parentID,
                name: channel.name,
                topic: channel.topic,
                isPasswordProtected: channel.isPasswordProtected,
                isHidden: channel.isHidden,
                isCurrentChannel: channel.isCurrentChannel,
                pathComponents: channel.pathComponents,
                children: updatedChildren,
                users: updatedUsers,
                canMoveUsersOut: channel.canMoveUsersOut,
                transmitUsers: channel.transmitUsers,
                canControlTransmission: channel.canControlTransmission
            )
        }
    }

    func reloadVisibleUserRows(for userIDs: Set<Int32>) {
        guard userIDs.isEmpty == false else {
            return
        }
        let rows = IndexSet(
            (0 ..< outlineView.numberOfRows).compactMap { row in
                guard case .user(let user) = outlineView.item(atRow: row) as? ServerTreeNode,
                      userIDs.contains(user.id) else {
                    return nil
                }
                return row
            }
        )
        guard rows.isEmpty == false else {
            return
        }
        outlineView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
    }

    /// The users whose rows need redrawing when a new tree differs from the old one only in
    /// the flags the audio runtime path already updates in place (talking, muted, media
    /// muted, video) — found by applying the new tree's flags to the old tree with that same
    /// path and checking nothing else is left over. Nil when anything else changed (a
    /// channel, a name, someone arriving or leaving), which needs the full reload.
    func audioOnlyChangedUserIDs(from old: [ConnectedServerChannel],
                                 to new: [ConnectedServerChannel]) -> Set<Int32>? {
        let states = flatChannels(from: new).flatMap(\.users).map { user in
            (user.id, ConnectedUserAudioState(
                userID: user.id,
                isTalking: user.isTalking,
                isMuted: user.isMuted,
                isMediaFileMuted: user.isMediaFileMuted,
                isStreamingMediaFileVideo: user.isStreamingMediaFileVideo
            ))
        }
        var changedUserIDs = Set<Int32>()
        let patched = updateAudioState(
            in: old,
            updates: Dictionary(states, uniquingKeysWith: { first, _ in first }),
            changedUserIDs: &changedUserIDs
        )
        return patched == new ? changedUserIDs : nil
    }

    func applyInputGain(_ value: Double) {
        let normalized = AppPreferences.clampGainDB(value)
        preferencesStore.updateInputGainDB(normalized)
        connectionController.applyInputGainDB(normalized)
        session = ConnectedServerSession(
            savedServer: session.savedServer,
            displayName: session.displayName,
            currentNickname: session.currentNickname,
            currentStatusMode: session.currentStatusMode,
            currentStatusMessage: session.currentStatusMessage,
            currentGender: session.currentGender,
            statusText: session.statusText,
            currentChannelID: session.currentChannelID,
            isAdministrator: session.isAdministrator,
            rootChannels: session.rootChannels,
            usersWithoutChannel: session.usersWithoutChannel,
            channelChatHistory: session.channelChatHistory,
            sessionHistory: session.sessionHistory,
            privateConversations: session.privateConversations,
            selectedPrivateConversationUserID: session.selectedPrivateConversationUserID,
            channelFiles: session.channelFiles,
            activeTransfers: session.activeTransfers,
            outputAudioReady: session.outputAudioReady,
            inputAudioReady: session.inputAudioReady,
            voiceTransmissionEnabled: session.voiceTransmissionEnabled,
            canSendBroadcast: session.canSendBroadcast,
            canBanUsers: session.canBanUsers,
            canKickUsers: session.canKickUsers,
            isNicknameLocked: session.isNicknameLocked,
            isStatusLocked: session.isStatusLocked,
            audioStatusText: session.audioStatusText,
            inputGainDB: normalized,
            inputGainSetByChannel: session.inputGainSetByChannel,
            outputGainDB: session.outputGainDB,
            recordingActive: session.recordingActive,
            mediaStreamingActive: session.mediaStreamingActive,
            mediaStreamingFileName: session.mediaStreamingFileName,
            mediaStreamingHasVideo: session.mediaStreamingHasVideo
        )
        updateAudioControls()
    }

    func applyOutputGain(_ value: Double) {
        let normalized = AppPreferences.clampGainDB(value)
        preferencesStore.updateOutputGainDB(normalized)
        connectionController.applyOutputGainDB(normalized)
        session = ConnectedServerSession(
            savedServer: session.savedServer,
            displayName: session.displayName,
            currentNickname: session.currentNickname,
            currentStatusMode: session.currentStatusMode,
            currentStatusMessage: session.currentStatusMessage,
            currentGender: session.currentGender,
            statusText: session.statusText,
            currentChannelID: session.currentChannelID,
            isAdministrator: session.isAdministrator,
            rootChannels: session.rootChannels,
            usersWithoutChannel: session.usersWithoutChannel,
            channelChatHistory: session.channelChatHistory,
            sessionHistory: session.sessionHistory,
            privateConversations: session.privateConversations,
            selectedPrivateConversationUserID: session.selectedPrivateConversationUserID,
            channelFiles: session.channelFiles,
            activeTransfers: session.activeTransfers,
            outputAudioReady: session.outputAudioReady,
            inputAudioReady: session.inputAudioReady,
            voiceTransmissionEnabled: session.voiceTransmissionEnabled,
            canSendBroadcast: session.canSendBroadcast,
            canBanUsers: session.canBanUsers,
            canKickUsers: session.canKickUsers,
            isNicknameLocked: session.isNicknameLocked,
            isStatusLocked: session.isStatusLocked,
            audioStatusText: session.audioStatusText,
            inputGainDB: session.inputGainDB,
            inputGainSetByChannel: session.inputGainSetByChannel,
            outputGainDB: normalized,
            recordingActive: session.recordingActive,
            mediaStreamingActive: session.mediaStreamingActive,
            mediaStreamingFileName: session.mediaStreamingFileName,
            mediaStreamingHasVideo: session.mediaStreamingHasVideo
        )
        updateAudioControls()
    }

    func applyMediaGain(_ value: Double) {
        // The media bus level is global (not per-session): persist it, then hand it to
        // the render engine, which applies it to every media source at mix time.
        let normalized = AppPreferences.clampGainDB(value)
        preferencesStore.updateMediaGainDB(normalized)
        connectionController.applyMediaGainDB(normalized)
    }

    func applySoundEffectsGain(_ value: Double) {
        // Sound-effects level is a global preference (not per-session), so it just
        // persists to the store, which pushes the new level to the SoundPlayer.
        let normalized = AppPreferences.clampGainDB(value)
        preferencesStore.updateSoundEffectsGainDB(normalized)
    }

    func promptBroadcastMessage() {
        guard let window = view.window else {
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("broadcast.prompt.title")
        alert.informativeText = L10n.text("broadcast.prompt.message")
        alert.addButton(withTitle: L10n.text("common.ok"))
        alert.addButton(withTitle: L10n.text("common.cancel"))

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        textField.placeholderString = L10n.text("broadcast.prompt.placeholder")
        textField.setAccessibilityLabel(L10n.text("broadcast.prompt.accessibilityLabel"))
        alert.accessoryView = textField
        alert.window.initialFirstResponder = textField

        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else {
                return
            }

            let message = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard message.isEmpty == false else {
                return
            }

            self.connectionController.sendBroadcastMessage(message) { [weak self] result in
                if case .failure(let error) = result {
                    self?.presentActionError(error)
                }
            }
        }
    }

    // MARK: - Announcements (see ConnectedServerViewController+Announcements.swift)

    func scrollChatToBottomIfNeeded() {
        let rowCount = session.channelChatHistory.count
        guard rowCount > 0 else {
            return
        }

        chatTableView.scrollRowToVisible(rowCount - 1)
    }

    func shouldScrollHistoryToBottomAfterReload() -> Bool {
        let rowCount = historyTableView.numberOfRows
        guard rowCount > 0 else {
            return true
        }

        if view.window?.firstResponder !== historyTableView {
            return true
        }

        let visibleRect = historyTableView.visibleRect
        return visibleRect.maxY >= historyTableView.bounds.maxY - 12
    }

    func scrollHistoryToBottomIfNeeded(shouldScroll: Bool) {
        guard shouldScroll else {
            return
        }

        let rowCount = session.sessionHistory.count
        guard rowCount > 0 else {
            return
        }

        historyTableView.scrollRowToVisible(rowCount - 1)
    }

    // MARK: - Table View Helpers (see ConnectedServerViewController+TableViewDataDelegate.swift)

    var selectedNode: ServerTreeNode? {
        let row = outlineView.selectedRow
        guard row >= 0 else {
            return nil
        }
        return outlineView.item(atRow: row) as? ServerTreeNode
    }

    var selectedChannel: ConnectedServerChannel? {
        guard case .channel(let channel)? = selectedNode else {
            return nil
        }
        return channel
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("connectedServer.menu.contextTitle"))

        let joinItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.join"),
            action: #selector(joinSelectedChannel),
            keyEquivalent: ""
        )
        joinItem.target = self
        menu.addItem(joinItem)

        let leaveItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.leave"),
            action: #selector(leaveCurrentChannel),
            keyEquivalent: ""
        )
        leaveItem.target = self
        menu.addItem(leaveItem)

        let privateMessageItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.privateMessage"),
            action: #selector(openPrivateConversation),
            keyEquivalent: ""
        )
        privateMessageItem.target = self
        menu.addItem(privateMessageItem)

        let volumeItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.userVolume"),
            action: #selector(adjustUserVolume),
            keyEquivalent: ""
        )
        volumeItem.target = self
        menu.addItem(volumeItem)

        let muteItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.muteUser"),
            action: #selector(toggleMuteUserAction),
            keyEquivalent: ""
        )
        muteItem.target = self
        menu.addItem(muteItem)

        let mediaFileMuteItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.muteMediaFile"),
            action: #selector(toggleMuteUserMediaFileAction),
            keyEquivalent: ""
        )
        mediaFileMuteItem.target = self
        menu.addItem(mediaFileMuteItem)

        let opItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.makeOperator"),
            action: #selector(toggleChannelOperatorAction),
            keyEquivalent: ""
        )
        opItem.target = self
        menu.addItem(opItem)

        menu.addItem(makeTransmitControlMenuItem())

        let kickItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.kickUser"),
            action: #selector(kickUserAction),
            keyEquivalent: ""
        )
        kickItem.target = self
        menu.addItem(kickItem)

        let kickServerItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.kickUserFromServer"),
            action: #selector(kickUserFromServerAction),
            keyEquivalent: ""
        )
        kickServerItem.target = self
        menu.addItem(kickServerItem)

        let kickBanItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.kickBanUser"),
            action: #selector(kickBanUserAction),
            keyEquivalent: ""
        )
        kickBanItem.target = self
        menu.addItem(kickBanItem)

        let moveItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.moveUser"),
            action: #selector(moveUserAction),
            keyEquivalent: ""
        )
        moveItem.target = self
        menu.addItem(moveItem)

        let moveChannelUsersItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.moveChannelUsers"),
            action: #selector(moveChannelUsersAction),
            keyEquivalent: ""
        )
        moveChannelUsersItem.target = self
        menu.addItem(moveChannelUsersItem)

        menu.addItem(.separator())

        let createItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.createChannel"),
            action: #selector(createChannelAction),
            keyEquivalent: ""
        )
        createItem.target = self
        menu.addItem(createItem)

        let editItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.editChannel"),
            action: #selector(editChannelAction),
            keyEquivalent: ""
        )
        editItem.target = self
        menu.addItem(editItem)

        let deleteItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.deleteChannel"),
            action: #selector(deleteChannelAction),
            keyEquivalent: ""
        )
        deleteItem.target = self
        menu.addItem(deleteItem)

        // Saving a channel password is automatic on a successful join, which
        // includes a one-off visit to a protected channel. This is the way back
        // out — otherwise the only way to drop a saved channel secret is to
        // delete the whole saved server.
        let forgetPasswordItem = NSMenuItem(
            title: L10n.text("connectedServer.menu.forgetChannelPassword"),
            action: #selector(forgetChannelPasswordAction),
            keyEquivalent: ""
        )
        forgetPasswordItem.target = self
        menu.addItem(forgetPasswordItem)

        // Fills the "Transmit Control" submenu as the menu opens.
        menu.delegate = self

        return menu
    }

    // MARK: - User Actions (see ConnectedServerViewController+UserActions.swift)

    /// Swallow the "dropped, but reconnecting" error. Any command in flight
    /// when the connection drops unwinds with it, and the UI is already showing
    /// the reconnecting state — a modal alert (and its VoiceOver announcement)
    /// on top of that is noise, and there can be one per in-flight command.
    ///
    /// Note this override only covers the handful of call sites that hand an
    /// `Error` to `NSResponder`; almost every command failure in this screen
    /// goes through `presentActionError(_:)` instead, which has the same guard.
    override func presentError(_ error: Error) -> Bool {
        if TeamTalkConnectionError.isReconnectingDrop(error) {
            return false
        }
        return super.presentError(error)
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let isUser = { if case .user? = self.selectedNode { return true }; return false }()
        let selectedUser: ConnectedServerUser? = { if case .user(let u) = self.selectedNode { return u }; return nil }()
        let isOther = isUser && selectedUser?.isCurrentUser == false
        let canModerate: Bool = {
            guard let me = session.currentUser else { return false }
            return me.isAdministrator || me.isChannelOperator
        }()
        switch menuItem.action {
        case #selector(forgetChannelPasswordAction):
            // Shown only when there really is a saved password to forget, and
            // hidden rather than dimmed otherwise — a permanently disabled item
            // is just one more thing to arrow past under VoiceOver.
            //
            // hasSavedChannelPassword reads an in-memory mirror behind a lock:
            // menu validation runs every time a menu opens, so it must not do
            // keychain I/O or hop onto the controller's serial queue.
            guard case .channel(let channel)? = selectedNode,
                  channel.isPasswordProtected,
                  connectionController.hasSavedChannelPassword(forChannelID: channel.id) else {
                menuItem.isHidden = true
                return false
            }
            menuItem.isHidden = false
            return true
        case #selector(toggleMuteUserAction):
            let muted = selectedUser.map { localMuteState[$0.id] ?? $0.isMuted } == true
            menuItem.title = muted ? L10n.text("connectedServer.menu.unmuteUser") : L10n.text("connectedServer.menu.muteUser")
            return isOther
        case #selector(toggleMuteUserMediaFileAction):
            let muted = selectedUser.map { localMediaFileMuteState[$0.id] ?? $0.isMediaFileMuted } == true
            menuItem.title = muted ? L10n.text("connectedServer.menu.unmuteMediaFile") : L10n.text("connectedServer.menu.muteMediaFile")
            return isOther
        case #selector(toggleChannelOperatorAction):
            if let user = selectedUser, isOther {
                menuItem.title = user.isChannelOperator
                    ? L10n.text("connectedServer.menu.revokeOperator")
                    : L10n.text("connectedServer.menu.makeOperator")
            }
            return isOther
        case #selector(kickUserAction):
            return isOther && canModerate
        case #selector(kickUserFromServerAction):
            return isOther && session.canKickUsers
        case #selector(kickBanUserAction):
            return isOther && session.canBanUsers
        case #selector(moveUserAction):
            // Current user can move themselves; otherwise admin/op required
            let selectedUsers = selectedUserNodes()
            guard !selectedUsers.isEmpty else { return false }
            let hasOthers = selectedUsers.contains { !$0.isCurrentUser }
            return !hasOthers || canModerate
        case #selector(moveChannelUsersAction):
            // Bulk-move a channel's occupants. Works whether a channel row or a
            // user row is selected (resolves to the user's channel), as long as
            // that channel has users and we may move people out of THAT channel
            // — `canModerate` is target-blind and would offer the action on
            // channels the server rejects.
            guard let channel = bulkMoveTargetChannel(), !channel.users.isEmpty else { return false }
            return canMoveUsers(from: channel)
        default:
            return true
        }
    }

    @objc func announceAudioStateAction(_ sender: Any? = nil) {
        announce(session.audioStatusText)
    }

    @objc func exportChatHistory(_ sender: Any? = nil) {
        guard !session.channelChatHistory.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = L10n.text("export.panel.title")
        panel.nameFieldStringValue = "chat-\(session.displayName).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let lines = session.channelChatHistory.map { msg in
            let time = DateFormatter.localizedString(from: msg.receivedAt, dateStyle: .short, timeStyle: .short)
            return "[\(time)] " + L10n.format("chat.line.senderMessage", msg.senderDisplayName, msg.message)
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Channel Actions (see ConnectedServerViewController+ChannelActions.swift)

    func promptServerProperties() {
        guard let window = view.window,
              let props = connectionController.getServerProperties() else { return }
        let vc = ServerPropertiesViewController(properties: props)
        vc.onSave = { [weak self] updated in
            self?.connectionController.updateServerProperties(updated) { [weak self] result in
                switch result {
                case .success:
                    self?.announce(L10n.text("serverProperties.announced.updated"))
                case .failure(let error):
                    self?.presentActionError(error)
                }
            }
        }
        window.contentViewController?.presentAsSheet(vc)
    }

    func expandCurrentChannelPath() {
        // Collapse everything first.
        outlineView.collapseItem(nil, collapseChildren: true)

        // Expand the path from root to the current channel.
        guard session.currentChannelID > 0 else { return }

        let path = channelPathToRoot(for: session.currentChannelID, in: session.rootChannels)
        for channelID in path {
            if let item = findOutlineItem(channelID: channelID) {
                outlineView.expandItem(item)
            }
        }
    }

    /// Returns the chain of channel IDs from root down to (and including) the target channel.
    private func channelPathToRoot(for targetID: Int32, in channels: [ConnectedServerChannel]) -> [Int32] {
        for channel in channels {
            if channel.id == targetID {
                return [channel.id]
            }
            let subPath = channelPathToRoot(for: targetID, in: channel.children)
            if !subPath.isEmpty {
                return [channel.id] + subPath
            }
        }
        return []
    }

    /// Finds the NSOutlineView item (ServerTreeNode) for a given channel ID.
    private func findOutlineItem(channelID: Int32) -> ServerTreeNode? {
        func search(parent: Any?) -> ServerTreeNode? {
            let count = outlineView.numberOfChildren(ofItem: parent)
            for i in 0..<count {
                guard let item = outlineView.child(i, ofItem: parent) as? ServerTreeNode else { continue }
                if case .channel(let ch) = item, ch.id == channelID {
                    return item
                }
                if let found = search(parent: item) {
                    return found
                }
            }
            return nil
        }
        return search(parent: nil)
    }

    func focusOutlineIfNeeded() {
        guard needsInitialFocus, view.window != nil else {
            return
        }

        needsInitialFocus = false
        view.window?.makeFirstResponder(outlineView)
    }

    func selectDefaultRow() {
        if session.currentChannelID > 0,
           selectNode(matching: .channel(session.currentChannelID)) {
            return
        }

        guard outlineView.numberOfRows > 0 else {
            return
        }

        outlineView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        outlineView.scrollRowToVisible(0)
    }

    func restoreSelection(_ key: SelectionKey?) -> Bool {
        guard let key else {
            return false
        }

        return selectNode(matching: key)
    }

    func selectNode(matching key: SelectionKey) -> Bool {
        for row in 0 ..< outlineView.numberOfRows {
            guard let item = outlineView.item(atRow: row) as? ServerTreeNode else {
                continue
            }

            if selectionKey(for: item) == key {
                outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                outlineView.scrollRowToVisible(row)
                selectedKey = key
                return true
            }
        }

        return false
    }

    func currentSelectionKey() -> SelectionKey? {
        let row = outlineView.selectedRow
        guard row >= 0,
              let item = outlineView.item(atRow: row) as? ServerTreeNode else {
            return nil
        }

        return selectionKey(for: item)
    }

    func selectionKey(for node: ServerTreeNode) -> SelectionKey {
        switch node {
        case .channel(let channel):
            return .channel(channel.id)
        case .user(let user):
            return .user(user.id)
        }
    }

    // MARK: - Tree Navigation Helpers (see ConnectedServerViewController+OutlineDataSource.swift)

    // MARK: - Display Formatters (see ConnectedServerViewController+OutlineDelegate.swift)

    func selectedUserForInfo() -> ConnectedServerUser? {
        selectedUserNodes().first
    }

    func presentActionError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L10n.text("connectedServer.action.error.title")
        alert.informativeText = message
        alert.runModal()
        announce(message)
    }

    /// Error-taking overload: this is the one command failures should use, so a
    /// drop that armed a reconnect stays silent. Reporting it would stack a
    /// modal alert per in-flight command on top of the "reconnecting…" state —
    /// and the message alone can't be filtered, since it is identical to a
    /// genuine connection failure.
    func presentActionError(_ error: Error) {
        guard !TeamTalkConnectionError.isReconnectingDrop(error) else { return }
        presentActionError(error.localizedDescription)
    }

    @objc
    func sendCurrentMessage(_ sender: Any? = nil) {
        let message = messageField.stringValue
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return
        }

        connectionController.sendChannelMessage(trimmed) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success:
                self.messageField.stringValue = ""
                self.updateChatInputState()
                if self.messageField.isHidden == false {
                    self.view.window?.makeFirstResponder(self.messageField)
                }
                self.announce(L10n.text("connectedServer.chat.sent"))
            case .failure(let error):
                self.presentActionError(error)
            }
        }
    }

    @objc
    func toggleMicrophone(_ sender: Any? = nil) {
        // The button announces like every other route: it no longer carries the audio status
        // as its value (432eeed), and that value changing was the only thing VoiceOver said
        // after a press.
        toggleMicrophone(announceStatus: true)
    }

    func toggleMicrophone(announceStatus: Bool) {
        // Turning the mic ON where the server will discard our voice is worse than
        // refusing: the app would announce an open mic, play the confirmation sound,
        // and leave the user talking to no one. Turning it OFF stays allowed in every
        // case — a mic already open must always be closable.
        if session.voiceTransmissionEnabled == false,
           connectionController.canTransmitVoiceInCurrentChannel() == false {
            announce(L10n.text("connectedServer.audio.voiceNotAllowedInChannel"))
            return
        }

        // In "both" mode ⌘⇧A toggles the always-on gate (lightweight) instead of
        // arming/disarming the mic engine — the engine stays hot for instant PTT.
        if connectionController.currentMicrophoneMode == .both {
            // Opening the gate can arm the mic engine, which needs microphone
            // access — request it unconditionally: when the mic is already
            // authorized (any armed state) this returns immediately, and the
            // authoritative open/closed result comes back from the toggle
            // itself rather than a possibly-stale main-thread snapshot.
            connectionController.requestMicrophoneAccess { [weak self] granted in
                guard let self else { return }
                guard granted else {
                    self.presentActionError(L10n.text("connectedServer.audio.error.microphonePermissionDenied"))
                    return
                }
                self.connectionController.toggleBothModeGate { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let gateNowOpen):
                        if announceStatus {
                            self.announceNow(gateNowOpen
                                ? L10n.text("connectedServer.audio.voiceEnabled")
                                : L10n.text("connectedServer.audio.voiceDisabled"))
                        }
                    case .failure(let error):
                        self.presentActionError(error.localizedDescription)
                    }
                }
            }
            return
        }

        if session.voiceTransmissionEnabled {
            connectionController.deactivateVoiceTransmission { [weak self] result in
                guard let self else {
                    return
                }

                switch result {
                case .success:
                    if announceStatus {
                        self.announceNow(L10n.text("connectedServer.audio.voiceDisabled"))
                    }
                case .failure(let error):
                    self.presentActionError(error)
                }
            }
            return
        }

        connectionController.requestMicrophoneAccess { [weak self] granted in
            guard let self else {
                return
            }
            guard granted else {
                self.presentActionError(L10n.text("connectedServer.audio.error.microphonePermissionDenied"))
                return
            }

            self.connectionController.activateVoiceTransmission { [weak self] result in
                guard let self else {
                    return
                }

                switch result {
                case .success:
                    if announceStatus {
                        self.announceNow(L10n.text("connectedServer.audio.voiceEnabled"))
                    }
                case .failure(let error):
                    self.presentActionError(error)
                }
            }
        }
    }

    var pendingAnnouncements = AnnouncementBatch()
    var announcementTimer: Timer?
    var relativeTimestampTimer: Timer?

    func startRelativeTimestampTimerIfNeeded() {
        relativeTimestampTimer?.invalidate()
        relativeTimestampTimer = nil
        guard preferencesStore.preferences.useRelativeTimestamps else { return }
        relativeTimestampTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self, self.preferencesStore.preferences.useRelativeTimestamps else {
                self?.relativeTimestampTimer?.invalidate()
                self?.relativeTimestampTimer = nil
                return
            }
            self.chatTableView.reloadData()
            self.historyTableView.reloadData()
        }
    }
}

// MARK: - NSOutlineViewDataSource (see ConnectedServerViewController+OutlineDataSource.swift)
// MARK: - NSOutlineViewDelegate (see ConnectedServerViewController+OutlineDelegate.swift)
// MARK: - NSTableViewDataSource & NSTableViewDelegate (see ConnectedServerViewController+TableViewDataDelegate.swift)

extension ConnectedServerViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        updateChatInputState()
    }
}

extension ConnectedServerViewController: ConnectedServerOutlineViewActionDelegate {
    func connectedServerOutlineViewDidRequestDefaultAction(_ outlineView: ConnectedServerOutlineView) {
        performDefaultAction()
    }

    func connectedServerOutlineView(_ outlineView: ConnectedServerOutlineView, menuForRow row: Int) -> NSMenu? {
        guard let node = outlineView.item(atRow: row) as? ServerTreeNode else {
            return nil
        }
        switch node {
        case .channel, .user:
            return contextMenu
        }
    }
}

extension ConnectedServerViewController: MediaStreamingPlayerActions {
    func mediaStreamingPlayerDidTogglePlayPause() {
        connectionController.toggleMediaStreamingPaused()
    }

    func mediaStreamingPlayerDidStop() {
        connectionController.stopStreamingMediaFile()
        announce(L10n.text("mediaStream.announced.finished"))
    }

    func mediaStreamingPlayerDidSeek(toMSec offsetMSec: UInt32) {
        connectionController.seekMediaStreaming(toMSec: offsetMSec)
    }

    func mediaStreamingPlayerDidChangeBroadcastGainPercent(_ percent: Int) {
        connectionController.setMediaStreamingBroadcastGainPercent(percent)
    }
}

extension ConnectedServerViewController: CollapsibleVideoPanelViewDelegate {
    func collapsibleVideoPanelViewDidToggleExpanded(_ view: CollapsibleVideoPanelView, expanded: Bool) {
        preferencesStore.updateVideoPanelExpanded(expanded)
    }
}

extension ConnectedServerViewController: NSUserInterfaceValidations {
    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(joinSelectedChannel(_:)):
            guard let channel = selectedChannel else {
                return false
            }
            return channel.isCurrentChannel == false
        case #selector(leaveCurrentChannel(_:)):
            return session.currentChannelID > 0
        case #selector(openPrivateConversation(_:)):
            if case .user = selectedNode {
                return true
            }
            return false
        default:
            return true
        }
    }
}
