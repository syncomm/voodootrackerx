// Owns the two-row control panel UI and its local chrome/layout rules.
// It does not own app state, module loading, or tracker rendering behavior.
import AppKit

final class TrackerCenteredTextFieldCell: NSTextFieldCell {
    var horizontalInset: CGFloat = 6

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let insetRect = rect.insetBy(dx: horizontalInset, dy: 0)
        var baselineRect = super.drawingRect(forBounds: insetRect)
        let textSize = cellSize(forBounds: rect)
        baselineRect.origin.y = rect.origin.y + floor((rect.height - textSize.height) * 0.5)
        baselineRect.size.height = textSize.height
        return baselineRect
    }
}

final class TrackerStepper: NSStepper {
    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawArrowButton(isUpper: true)
        drawArrowButton(isUpper: false)
    }

    private func drawArrowButton(isUpper: Bool) {
        let buttonWidth = min(CGFloat(15), bounds.width - 2)
        let buttonHeight: CGFloat = 11
        let rect = NSRect(
            x: floor((bounds.width - buttonWidth) * 0.5),
            y: isUpper ? bounds.maxY - buttonHeight - 1 : 1,
            width: buttonWidth,
            height: buttonHeight
        )
        let enabledAlpha: CGFloat = isEnabled ? 1 : 0.38
        let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
        TrackerControlPalette.interactiveFieldBackground.withAlphaComponent(enabledAlpha).setFill()
        path.fill()
        TrackerControlPalette.groupSeparator.withAlphaComponent(isEnabled ? 1 : 0.45).setStroke()
        path.lineWidth = 1
        path.stroke()

        TrackerTheme.legacyDark.accent.withAlphaComponent(isEnabled ? 0.68 : 0.30).setFill()
        let centerX = rect.midX
        let centerY = rect.midY
        let arrow = NSBezierPath()
        if isUpper {
            arrow.move(to: NSPoint(x: centerX, y: centerY + 2.5))
            arrow.line(to: NSPoint(x: centerX - 3, y: centerY - 1.5))
            arrow.line(to: NSPoint(x: centerX + 3, y: centerY - 1.5))
        } else {
            arrow.move(to: NSPoint(x: centerX, y: centerY - 2.5))
            arrow.line(to: NSPoint(x: centerX - 3, y: centerY + 1.5))
            arrow.line(to: NSPoint(x: centerX + 3, y: centerY + 1.5))
        }
        arrow.close()
        arrow.fill()
    }
}

final class ControlPanelView: NSView {
    private typealias Layout = TrackerThemeMetrics.ControlPanelLayout
    private typealias Sizing = TrackerThemeMetrics.ControlPanelSizing

    let playButton = ControlPanelView.makeButton(title: "PLAY", symbolName: "play.fill")
    let stopButton = ControlPanelView.makeButton(title: "STOP", symbolName: "stop.fill")
    let loopButton = ControlPanelView.makeToggleButton(title: "LOOP", symbolName: "repeat")
    let editModeButton = ControlPanelView.makeToggleButton(title: "EDIT", symbolName: "record.circle")
    let transportStartsButton = ControlPanelView.makeButton(title: "Play options", symbolName: "chevron.down", width: 188)
    let transportStartsMenu = NSMenu(title: "Play options")
    let topAccentLine = NSView()
    let bottomEdgeLine = NSView()
    private(set) var groupSeparatorViews = [NSView]()
    let songTitleField = ControlPanelView.makeReadoutField(width: nil, minimumWidth: 42, alignment: .center)
    let songTimeField = ControlPanelView.makeReadoutField(width: Sizing.songTimeWidth, alignment: .center)
    let songLengthField = ControlPanelView.makeReadoutField(width: Sizing.songLengthWidth, alignment: .center)
    let songPositionField = ControlPanelView.makeReadoutField(width: Sizing.songPositionWidth, alignment: .center, role: .interactive)
    let songPositionStepper = ControlPanelView.makeStepper()
    let restartPositionField = ControlPanelView.makeReadoutField(width: Sizing.restartPositionWidth, alignment: .center)
    let patternSelector = ControlPanelView.makePopupButton(width: Sizing.patternSelectorWidth)
    let patternRowCountField = ControlPanelView.makeReadoutField(width: Sizing.rowCountWidth, alignment: .center)
    let instrumentSelector = ControlPanelView.makePopupButton(minimumWidth: Sizing.instrumentSelectorMinimumWidth)
    let tempoField = ControlPanelView.makeReadoutField(width: Sizing.timingWidth, alignment: .center)
    let speedField = ControlPanelView.makeReadoutField(width: Sizing.timingWidth, alignment: .center)
    let octaveSelector = ControlPanelView.makePopupButton(width: Sizing.octaveSelectorWidth)
    let channelCountField = ControlPanelView.makeReadoutField(width: Sizing.channelCountWidth, alignment: .center)

    private let theme: TrackerTheme

    init(frame frameRect: NSRect, theme: TrackerTheme = .legacyDark) {
        self.theme = theme
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = TrackerChromePalette.controlPanelBackground.cgColor
        layer?.borderWidth = 0

        buildHierarchy()
        configureDefaults()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ content: ControlPanelContent) {
        songTitleField.stringValue = content.songTitle
        songTimeField.stringValue = content.songTime
        songTimeField.toolTip = content.songTimeTooltip
        songLengthField.stringValue = content.songLength
        songPositionField.stringValue = content.songPosition
        restartPositionField.stringValue = content.restartPosition
        patternRowCountField.stringValue = content.patternRowCount
        channelCountField.stringValue = content.channelCount
        if instrumentSelector.selectedItem?.representedObject is Int {
            selectOrReplaceSinglePopupItem(
                instrumentSelector,
                title: content.selectedInstrumentDisplay,
                tooltip: content.selectedInstrumentTooltip
            )
        }
        applyTiming(content.timing)
        octaveSelector.selectItem(withTitle: String(content.selectedOctave))
        loopButton.state = content.isLoopEnabled ? .on : .off
        editModeButton.state = content.isEditModeEnabled ? .on : .off
        playButton.isEnabled = !content.isPlaybackActive && !content.isPlaybackPreparing
        stopButton.isEnabled = content.isPlaybackActive || content.isPlaybackPreparing
        songPositionStepper.maxValue = Double(content.maximumSongPosition)
        songPositionStepper.integerValue = content.songPositionValue
        songPositionStepper.isEnabled = content.isSongPositionEnabled
        patternSelector.isEnabled = content.isPatternControlsEnabled
        instrumentSelector.isEnabled = content.areInstrumentPlaceholdersEnabled &&
            instrumentSelector.selectedItem?.representedObject is Int
        applyTransportStyles(content)
    }

    func applyTiming(_ timing: ControlPanelTimingContent, endingEdit: NSTextField? = nil) {
        let description = timing.effective == nil ? "Starting" : "Effective"
        let instruction = timing.isEditable ? ". Press Return to apply." : ""
        for (field, value, label) in [
            (speedField, timing.speed, "speed (ticks per row)"),
            (tempoField, timing.tempo, "BPM (beats per minute)")
        ] {
            if field.isEditable != timing.isEditable {
                field.isEditable = timing.isEditable
                field.isSelectable = timing.isEditable
                field.focusRingType = timing.isEditable ? .default : .none
                TrackerThemeStyling.applyReadoutRole(field, role: timing.isEditable ? .interactive : .readout)
            }
            if (field === endingEdit || field.currentEditor() == nil), field.stringValue != value {
                field.stringValue = value
            }
            let tooltip = "\(description) \(label)\(instruction)"
            if field.toolTip != tooltip { field.toolTip = tooltip }
        }
    }

    func applyTransportDestination(_ title: String, help: String, canChooseStart: Bool) {
        guard transportStartsButton.title != title || transportStartsButton.toolTip != help ||
              transportStartsButton.isEnabled != canChooseStart else { return }
        transportStartsButton.title = title
        transportStartsButton.toolTip = help
        transportStartsButton.setAccessibilityLabel(title)
        transportStartsButton.setAccessibilityHelp(help)
        transportStartsButton.isEnabled = canChooseStart
    }

    @objc private func showTransportStarts(_ sender: NSButton) {
        transportStartsMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY), in: sender)
    }

    func cancelTimingEditing() {
        speedField.abortEditing()
        tempoField.abortEditing()
    }

    /// Presents existing one-based instrument identities without inventing palette slots.
    func reloadInstruments(palette: [Int: PlaybackInstrument], selection: TrackerEditorSelection) {
        let slots = palette.keys.filter { (1...255).contains($0) }.sorted()
        instrumentSelector.removeAllItems()
        guard !slots.isEmpty else {
            instrumentSelector.addItem(withTitle: "No Inst")
            instrumentSelector.toolTip = "No represented instruments"
            instrumentSelector.isEnabled = false
            return
        }
        for slot in slots {
            let display = ControlPanelSlotDisplay.instrument(slot: slot, name: palette[slot]?.name)
            instrumentSelector.addItem(withTitle: display.displayTitle)
            instrumentSelector.lastItem?.representedObject = slot
            instrumentSelector.lastItem?.toolTip = display.tooltip
        }
        instrumentSelector.selectItem(at: slots.firstIndex(of: selection.selectedInstrument) ?? 0)
        instrumentSelector.toolTip = instrumentSelector.selectedItem?.toolTip
    }

    private func selectOrReplaceSinglePopupItem(_ popup: NSPopUpButton, title: String, tooltip: String) {
        if let item = popup.item(withTitle: title) {
            popup.toolTip = tooltip
            item.toolTip = tooltip
            popup.selectItem(withTitle: title)
            return
        }

        if let slot = Self.controlSlot(from: title),
           let itemIndex = popup.itemArray.firstIndex(where: { $0.representedObject as? Int == slot }) {
            popup.toolTip = tooltip
            let item = popup.itemArray[itemIndex]
            item.title = title
            item.toolTip = tooltip
            popup.selectItem(at: itemIndex)
            return
        }

    }

    private static func controlSlot(from title: String) -> Int? {
        guard title.count >= 3 else {
            return nil
        }
        let code = title.prefix(3)
        guard code.first == "I" else {
            return nil
        }
        return Int(code.dropFirst(), radix: 16)
    }

    private func buildHierarchy() {
        configureTopAccentLine()
        configureBottomEdgeLine()
        let rootStack = NSStackView()
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.orientation = .vertical
        rootStack.alignment = .width
        rootStack.distribution = .fill
        rootStack.spacing = Layout.interRowSpacing
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Layout.contentInsets.left),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Layout.contentInsets.right),
            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: Sizing.accentLineHeight + Layout.contentInsets.top),
            rootStack.heightAnchor.constraint(equalToConstant: (Layout.rowHeight * 2) + Layout.interRowSpacing)
        ])

        let topRow = makeTopRow()
        let bottomRow = makeBottomRow()
        rootStack.addArrangedSubview(topRow)
        rootStack.addArrangedSubview(bottomRow)
        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: rootStack.leadingAnchor),
            topRow.trailingAnchor.constraint(equalTo: rootStack.trailingAnchor),
            bottomRow.leadingAnchor.constraint(equalTo: rootStack.leadingAnchor),
            bottomRow.trailingAnchor.constraint(equalTo: rootStack.trailingAnchor)
        ])
    }

    private func configureTopAccentLine() {
        topAccentLine.translatesAutoresizingMaskIntoConstraints = false
        topAccentLine.wantsLayer = true
        topAccentLine.layer?.backgroundColor = TrackerControlPalette.panelTopAccent.cgColor
        addSubview(topAccentLine)
        NSLayoutConstraint.activate([
            topAccentLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            topAccentLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            topAccentLine.topAnchor.constraint(equalTo: topAnchor),
            topAccentLine.heightAnchor.constraint(equalToConstant: Sizing.accentLineHeight)
        ])
    }

    private func configureBottomEdgeLine() {
        bottomEdgeLine.translatesAutoresizingMaskIntoConstraints = false
        bottomEdgeLine.wantsLayer = true
        bottomEdgeLine.layer?.backgroundColor = TrackerControlPalette.panelBottomEdge.cgColor
        addSubview(bottomEdgeLine)
        NSLayoutConstraint.activate([
            bottomEdgeLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomEdgeLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomEdgeLine.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomEdgeLine.heightAnchor.constraint(equalToConstant: Sizing.panelEdgeLineHeight)
        ])
    }

    private func configureDefaults() {
        octaveSelector.addItems(withTitles: (0...8).map(String.init))
        octaveSelector.selectItem(withTitle: "4")
        patternSelector.addItem(withTitle: ControlPanelDisplayState.patternDisplayTitle(patternIndex: 0))
        instrumentSelector.addItem(withTitle: "No Inst")
        for field in [tempoField, speedField] { field.isSelectable = false }
        applyTiming(ControlPanelTimingContent())
        songTitleField.stringValue = BlankTrackerDocument.defaultTitle
        songTimeField.stringValue = "--:--"
        songLengthField.stringValue = "01"
        songPositionField.stringValue = "00"
        restartPositionField.stringValue = "00"
        patternRowCountField.stringValue = "64"
        channelCountField.stringValue = "8"
        playButton.toolTip = "Play"
        transportStartsButton.target = self
        transportStartsButton.action = #selector(showTransportStarts(_:))
        transportStartsButton.cell?.lineBreakMode = .byTruncatingTail
        stopButton.toolTip = "Stop playback"
        loopButton.toolTip = "Loop current pattern on next Play"
        editModeButton.toolTip = "Toggle edit mode"
        songTitleField.toolTip = "Module title"
        songTimeField.toolTip = "Song time"
        songLengthField.toolTip = "Song length in orders"
        songPositionField.toolTip = "Current song position"
        songPositionStepper.toolTip = "Change song position"
        restartPositionField.toolTip = "Restart order"
        patternSelector.toolTip = "Current pattern"
        patternRowCountField.toolTip = "Rows in current pattern"
        instrumentSelector.toolTip = "Current instrument"
        instrumentSelector.cell?.lineBreakMode = .byTruncatingTail
        instrumentSelector.setAccessibilityLabel("Current instrument")
        patternSelector.setAccessibilityLabel("Current pattern")
        tempoField.setAccessibilityLabel("BPM (beats per minute)")
        speedField.setAccessibilityLabel("Speed (ticks per row)")
        octaveSelector.toolTip = "Selected editor octave"
        channelCountField.toolTip = "Tracker channels"
        applyTransportStyles(ControlPanelContent())
    }

    private func makeTopRow() -> NSView {
        let transportButtons = NSStackView(views: [playButton, stopButton, loopButton, editModeButton, transportStartsButton])
        transportButtons.translatesAutoresizingMaskIntoConstraints = false
        transportButtons.orientation = .horizontal
        transportButtons.alignment = .centerY
        transportButtons.spacing = Layout.controlStackSpacing
        lockHorizontalSize(transportButtons)

        let songMetaControls = NSStackView(views: [
            makeInlineGroup(label: "LEN", content: songLengthField),
            makeInlineGroup(label: "POS", content: makeStepperFieldPair(field: songPositionField, stepper: songPositionStepper)),
            makeInlineGroup(label: "RST", content: restartPositionField)
        ])
        songMetaControls.translatesAutoresizingMaskIntoConstraints = false
        songMetaControls.orientation = .horizontal
        songMetaControls.alignment = .centerY
        songMetaControls.spacing = Layout.controlStackSpacing
        lockHorizontalSize(songMetaControls)

        let titleGroup = makeInlineGroup(label: "TITLE", content: songTitleField)
        titleGroup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleGroup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        songTitleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        songTitleField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let songGroup = NSStackView(views: [
            titleGroup,
            makeInlineGroup(label: "TIME", content: songTimeField)
        ])
        songGroup.translatesAutoresizingMaskIntoConstraints = false
        songGroup.orientation = .horizontal
        songGroup.alignment = .centerY
        songGroup.distribution = .fill
        songGroup.spacing = Layout.controlStackSpacing
        songGroup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        songGroup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let separatorAfterTransport = makeGroupSeparator()
        let separatorBeforeMeta = makeGroupSeparator()
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        [transportButtons, separatorAfterTransport, songGroup, separatorBeforeMeta, songMetaControls].forEach(row.addSubview)
        row.heightAnchor.constraint(equalToConstant: Layout.rowHeight).isActive = true
        NSLayoutConstraint.activate([
            transportButtons.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            transportButtons.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            separatorAfterTransport.leadingAnchor.constraint(equalTo: transportButtons.trailingAnchor),
            separatorAfterTransport.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            songGroup.leadingAnchor.constraint(equalTo: separatorAfterTransport.trailingAnchor),
            songGroup.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            separatorBeforeMeta.leadingAnchor.constraint(equalTo: songGroup.trailingAnchor),
            separatorBeforeMeta.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            songMetaControls.leadingAnchor.constraint(equalTo: separatorBeforeMeta.trailingAnchor),
            songMetaControls.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            songMetaControls.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        return row
    }

    private func makeBottomRow() -> NSView {
        let patternControls = NSStackView(views: [
            makeInlineGroup(label: "PTN", content: patternSelector),
            makeInlineGroup(label: "ROWS", content: patternRowCountField),
            makeInlineGroup(label: "CHN", content: channelCountField)
        ])
        patternControls.translatesAutoresizingMaskIntoConstraints = false
        patternControls.orientation = .horizontal
        patternControls.alignment = .centerY
        patternControls.spacing = Layout.controlStackSpacing
        lockHorizontalSize(patternControls)

        let sourceControls = makeInlineGroup(label: "INST", content: instrumentSelector)
        sourceControls.translatesAutoresizingMaskIntoConstraints = false
        sourceControls.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sourceControls.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        instrumentSelector.setContentHuggingPriority(.defaultLow, for: .horizontal)
        instrumentSelector.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let timingControls = NSStackView(views: [
            makeInlineGroup(label: "BPM", content: tempoField),
            makeInlineGroup(label: "SPD", content: speedField),
            makeInlineGroup(label: "OCT", content: octaveSelector)
        ])
        timingControls.translatesAutoresizingMaskIntoConstraints = false
        timingControls.orientation = .horizontal
        timingControls.alignment = .centerY
        timingControls.spacing = Layout.controlStackSpacing
        lockHorizontalSize(timingControls)

        let separatorAfterPattern = makeGroupSeparator()
        let timingSeparator = makeGroupSeparator(isTiming: true)
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        [patternControls, separatorAfterPattern, sourceControls, timingSeparator, timingControls].forEach(row.addSubview)
        row.heightAnchor.constraint(equalToConstant: Layout.rowHeight).isActive = true
        NSLayoutConstraint.activate([
            patternControls.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            patternControls.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            separatorAfterPattern.leadingAnchor.constraint(equalTo: patternControls.trailingAnchor),
            separatorAfterPattern.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            sourceControls.leadingAnchor.constraint(equalTo: separatorAfterPattern.trailingAnchor),
            sourceControls.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            timingSeparator.leadingAnchor.constraint(equalTo: sourceControls.trailingAnchor),
            timingSeparator.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            timingControls.leadingAnchor.constraint(equalTo: timingSeparator.trailingAnchor),
            timingControls.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            timingControls.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        patternSelector.nextKeyView = instrumentSelector
        instrumentSelector.nextKeyView = octaveSelector
        return row
    }

    private func makeInlineGroup(label title: String, content: NSView) -> NSStackView {
        let label = TrackerThemeStyling.makeControlLabel(title: title, theme: theme)
        let stack = NSStackView(views: [label, content])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = Layout.labelSpacing
        return stack
    }

    private func lockHorizontalSize(_ view: NSView) {
        let fittingWidth = ceil(view.fittingSize.width)
        if fittingWidth > 0 {
            view.widthAnchor.constraint(equalToConstant: fittingWidth).isActive = true
        }
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func makeFlexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return spacer
    }

    private func makeFixedSpacer(width: CGFloat) -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: width).isActive = true
        spacer.setContentHuggingPriority(.required, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.required, for: .horizontal)
        return spacer
    }

    private func makeGroupSeparator(isTiming: Bool = false) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.widthAnchor.constraint(equalToConstant: isTiming ? Sizing.timingGroupSeparatorFootprint : Sizing.groupSeparatorFootprint).isActive = true
        container.heightAnchor.constraint(equalToConstant: Layout.rowHeight).isActive = true
        container.setContentHuggingPriority(.required, for: .horizontal)
        container.setContentCompressionResistancePriority(.required, for: .horizontal)

        let separator = NSView()
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.wantsLayer = true
        separator.layer?.backgroundColor = (isTiming ? TrackerControlPalette.timingGroupSeparator : TrackerControlPalette.groupSeparator).cgColor
        container.addSubview(separator)
        NSLayoutConstraint.activate([
            separator.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            separator.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            separator.widthAnchor.constraint(equalToConstant: Sizing.groupSeparatorWidth),
            separator.heightAnchor.constraint(equalToConstant: isTiming ? Sizing.timingGroupSeparatorHeight : Sizing.groupSeparatorHeight)
        ])
        groupSeparatorViews.append(separator)
        return container
    }

    private func makeStepperFieldPair(field: NSTextField, stepper: NSStepper) -> NSView {
        let pair = NSStackView(views: [field, stepper])
        pair.translatesAutoresizingMaskIntoConstraints = false
        pair.orientation = .horizontal
        pair.alignment = .centerY
        pair.spacing = Layout.stepperSpacing
        return pair
    }

    private static func makeButton(title: String, symbolName: String? = nil, width: CGFloat = Sizing.primaryButtonMinimumWidth) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.setButtonType(.momentaryPushIn)
        TrackerThemeStyling.applyButtonChrome(button, accentColor: TrackerTheme.legacyDark.text)
        applySymbol(symbolName, to: button)
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        return button
    }

    private static func makeToggleButton(title: String, symbolName: String? = nil, compact: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.setButtonType(.pushOnPushOff)
        TrackerThemeStyling.applyButtonChrome(button, accentColor: TrackerTheme.legacyDark.accent)
        applySymbol(symbolName, to: button)
        button.widthAnchor.constraint(equalToConstant: compact ? Sizing.compactToggleButtonMinimumWidth : Sizing.toggleButtonMinimumWidth).isActive = true
        return button
    }

    private static func makePopupButton(width: CGFloat? = nil, minimumWidth: CGFloat? = nil) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        TrackerThemeStyling.applyPopupChrome(button, width: width, minimumWidth: minimumWidth, theme: .legacyDark)
        return button
    }

    private static func makeReadoutField(
        width: CGFloat?,
        minimumWidth: CGFloat? = nil,
        alignment: NSTextAlignment,
        role: TrackerControlFieldRole = .readout
    ) -> NSTextField {
        let field = NSTextField(string: "")
        field.cell = TrackerCenteredTextFieldCell(textCell: "")
        TrackerThemeStyling.applyReadoutChrome(
            field,
            width: width,
            minimumWidth: minimumWidth,
            alignment: alignment,
            theme: .legacyDark,
            role: role
        )
        return field
    }

    private static func makeStepper() -> NSStepper {
        let stepper = TrackerStepper()
        stepper.translatesAutoresizingMaskIntoConstraints = false
        stepper.controlSize = .small
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.autorepeat = true
        stepper.maxValue = 0
        stepper.minValue = 0
        stepper.heightAnchor.constraint(equalToConstant: Sizing.controlHeight).isActive = true
        stepper.widthAnchor.constraint(equalToConstant: Sizing.stepperWidth).isActive = true
        return stepper
    }

    private static func applySymbol(_ symbolName: String?, to button: NSButton) {
        guard let symbolName,
              let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else {
            return
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        button.image = image.withSymbolConfiguration(configuration)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
    }

    private func applyTransportStyles(_ content: ControlPanelContent) {
        TrackerThemeStyling.applyTransportButtonStyle(
            playButton,
            style: content.isPlaybackActive ? .playActive : .playIdle
        )
        TrackerThemeStyling.applyTransportButtonStyle(
            stopButton,
            style: content.isPlaybackActive ? .stopActive : .stopInactive
        )
        TrackerThemeStyling.applyTransportButtonStyle(
            loopButton,
            style: content.isLoopEnabled ? .toggleActive : .toggleInactive
        )
        TrackerThemeStyling.applyTransportButtonStyle(
            editModeButton,
            style: content.isEditModeEnabled ? .toggleActive : .toggleInactive
        )
    }
}
