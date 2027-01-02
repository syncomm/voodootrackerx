// Owns app lifecycle, menu/setup, module loading, and top-level coordination between state and the main window.
// It intentionally does not build the window hierarchy directly, but it still owns tracker state/render coordination for now.
import AppKit
import UniformTypeIdentifiers

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSTextFieldDelegate {
    private static var retainedDelegate: AppDelegate?
    // The initial viewport uses the same TextKit row height as the grid it will lay out.
    private static let patternGridRowHeight = NSLayoutManager().defaultLineHeight(for: TrackerThemeFonts.trackerBody)
    private var windowController: TrackerWindowController?
    private var songOrderEditorWindowController: SongOrderEditorWindowController?
    private let instrumentEditorWindowPresenter = InstrumentEditorWindowPresenter()
    private let sampleEditorWindowPresenter = SampleEditorWindowPresenter()
    private var editableDocumentIdentity: UUID?
    private var loadedModuleIdentity: UUID?
    private var editableDocumentRevision: UInt64 = 0
    private var editableContentRevision: UInt64 = 0
    private var preparedEditablePlaybackIdentity: UUID?
    private var preparedEditablePlaybackRevision: UInt64?
    private enum TrackerStartCommand: Int {
        case play, space, cursor, selectedOrder, song, currentPattern
    }

    private struct TrackerPlaybackOrigin {
        let context: PlaybackStartContext
        let isolated: Bool
    }

    private struct TrackerPlayIntent {
        let id = UUID()
        let command: TrackerStartCommand
        let origin: TrackerPlaybackOrigin
        let snapshotContext: PlaybackStartContext
        let identity: UUID
        let contentRevision: UInt64?
        let loopEnabled: Bool
    }

    private enum SpaceReplay {
        case firstStart
        case captured(TrackerPlaybackOrigin)
        case unavailable(String, help: String)
    }

    private var spaceReplay: SpaceReplay = .firstStart
    private var trackerPlayIntent: TrackerPlayIntent?
    private var pendingTrackerPosition: PlaybackPosition?
    private var admittedTrackerPlay: (intent: TrackerPlayIntent, epoch: UInt64)?
    private var trackerStop: (wasActive: Bool, capture: PlaybackPosition?)?
    private var timingEdit: (field: NSControl, version: EditableDocumentEditVersion)?
    private let songDuration = SongDurationDisplayModel()
    private var blankDocument: BlankTrackerDocument? {
        didSet {
            editableDocumentRevision &+= 1
            metadataTextView?.cancelFieldEntry()
        }
    }
    private var loadedMetadata: ParsedModuleMetadata?
    private lazy var documentReplacementCoordinator = DocumentReplacementCoordinator(
        contextProvider: { [weak self] in
            self?.currentDocumentReplacementContext() ?? DocumentReplacementContext(
                source: .none,
                hasConflictingDocumentPresentation: true
            )
        },
        replacementHandler: { [weak self] action in
            self?.performDocumentReplacement(action)
        }
    )
    private lazy var editableDocumentEditCoordinator = EditableDocumentEditCoordinator(
        contextProvider: { [weak self] in self?.currentEditableDocumentEditContext() ?? .none },
        versionProvider: { [weak self] in self?.currentEditableDocumentEditVersion },
        trackerTargetProvider: { [weak self] in self?.currentEditableTrackerEditTarget() },
        documentApplyHandler: { [weak self] document, application in
            self?.applyEditableDocumentSnapshot(document, application: application)
        }
    )
    private lazy var editableDocumentNavigationCoordinator = EditableDocumentNavigationCoordinator(
        contextProvider: { [weak self] in
            guard let self else { return .none }
            return self.editableDocumentContext(isPlaybackActive: self.playbackEngine.state.isPlaying)
        },
        documentApplyHandler: { [weak self] document, application in
            self?.applyEditableNavigationSnapshot(document, application: application)
        }
    )
    private lazy var clearSongDataCoordinator = ClearSongDataCoordinator(
        contextProvider: { [weak self] in self?.currentClearSongDataContext() ?? .unavailable },
        commitHandler: { [weak self] target in self?.commitClearSongData(target) ?? false },
        stateChangeHandler: { [weak self] in self?.refreshClearSongDataAvailability() }
    )
    private lazy var instrumentKeymapRangeAssignmentCoordinator =
        InstrumentKeymapRangeAssignmentCoordinator(
            contextProvider: { [weak self] in
                self?.currentInstrumentKeymapRangeAssignmentContext() ?? .unavailable
            },
            commitHandler: { [weak self] instrument, sample, lower, upper in
                self?.editableDocumentEditCoordinator.mapSampleToNoteRange(
                    instrumentIndex: instrument,
                    sampleIndex: sample,
                    lowerNote: lower,
                    upperNote: upper
                ) ?? .failure(.noEditableDocument)
            },
            stateChangeHandler: { [weak self] in self?.refreshInstrumentEditor() }
        )
    private lazy var sampleEditorWAVImportCoordinator = SampleEditorWAVImportCoordinator(
        contextProvider: { [weak self] in
            self?.currentSampleEditorWAVImportContext() ?? SampleEditorWAVImportContext(
                documentIdentity: nil, documentRevision: 0, document: nil, isPlaybackActive: false
            )
        },
        worker: .live(),
        fileChooser: { [weak self] request, completion in
            self?.chooseSampleEditorWAVFile(request: request, completion: completion) ?? completion(nil)
        },
        occupiedSampleChoice: { [weak self] canAddAsNew, completion in
            self?.chooseSampleEditorOccupiedImport(
                canAddAsNew: canAddAsNew,
                completion: completion
            ) ?? completion(nil)
        },
        stereoChannelChooser: { [weak self] completion in
            self?.chooseSampleEditorWAVStereoChannel(completion: completion) ?? completion(nil)
        },
        commitHandler: { [weak self] candidate, action in
            self?.commitSampleEditorWAVImport(candidate, action: action) ?? false
        },
        errorHandler: { [weak self] message in self?.presentSampleEditorWAVImportError(message) },
        importingStateHandler: { [weak self] _ in
            guard let self else { return }
            self.sampleEditorWindowPresenter.refresh(displayState: self.currentSampleEditorDisplayState())
        }
    )
    private lazy var sampleEditorClearCoordinator = SampleEditorClearCoordinator(
        contextProvider: { [weak self] in
            self?.currentSampleEditorClearContext() ?? .unavailable
        },
        commitHandler: { [weak self] instrumentIndex, sampleIndex in
            self?.editableDocumentEditCoordinator.clearSample(
                instrumentAt: instrumentIndex,
                sampleAt: sampleIndex
            ) ?? false
        },
        stateChangeHandler: { [weak self] in
            guard let self else { return }
            self.sampleEditorWindowPresenter.refresh(displayState: self.currentSampleEditorDisplayState())
        }
    )
    private lazy var sampleEditorMoveCoordinator = SampleEditorMoveCoordinator(
        contextProvider: { [weak self] in
            self?.currentSampleEditorMoveContext() ?? .unavailable
        },
        commitHandler: { [weak self] permutation, instrumentIndex in
            self?.editableDocumentEditCoordinator.applySampleSlotPermutation(
                permutation,
                instrumentAt: instrumentIndex
            ) ?? false
        },
        stateChangeHandler: { [weak self] in
            guard let self else { return }
            self.sampleEditorWindowPresenter.refresh(displayState: self.currentSampleEditorDisplayState())
        }
    )
    private lazy var sampleEditorSwapCoordinator = SampleEditorSwapCoordinator(
        contextProvider: { [weak self] in
            self?.currentSampleEditorSwapContext() ?? .unavailable
        },
        commitHandler: { [weak self] permutation, instrumentIndex in
            self?.editableDocumentEditCoordinator.applySampleSlotPermutation(
                permutation,
                instrumentAt: instrumentIndex
            ) ?? false
        },
        stateChangeHandler: { [weak self] in
            guard let self else { return }
            self.sampleEditorWindowPresenter.refresh(displayState: self.currentSampleEditorDisplayState())
        }
    )
    private var displayedPatternEntries = [ModuleMetadataLoader.PatternSelectionEntry]()
    private var invalidReferencedPatternIndices = [Int]()
    // These are UI/session projections. A stopped editable document owns its
    // canonical position and viewed pattern; loaded modules and playback follow do not.
    private var selectedPatternSelectionIndex = 0
    private var selectedSongPositionIndex = 0
    private var currentPatternIndex = 0
    private var loadedModuleSelection = TrackerEditorSelection.default
    private var cursor = PatternCursor(row: 0, channel: 0, field: .note)
    private let trackerEditStep: Int
    private var visibleGridRangesByRow = [Int: NSRange]()
    private var currentViewportState: PatternViewportState?
    private var currentViewportLayout: PatternViewportTextLayout?
    private let theme = TrackerTheme.legacyDark
    private let metadataLoader = ModuleMetadataLoader()
    private let playbackTimingRecorder: PlaybackTimingTraceRecorder
    private let playbackEngine: PlaybackEngine
    private let noteAuditionPreviewer: EditorNoteAuditionPreviewer
    private var isSyncingScroll = false
    private var isEditModeEnabled = false
    private var isLoopPlaybackEnabled = false
    private var selectedOctave = 4
    private var lastGridViewportSize = NSSize.zero
    private var lastStableGridHorizontalOrigin: CGFloat = 0
    private var pendingHorizontalViewportOrigin: CGFloat?
    private var isLiveResizingTrackerViewport = false
    private var liveResizeHorizontalOrigin: CGFloat?
    private var debugStopTimer: Timer?
    private var debugAutoplayTimer: Timer?
    private weak var audioExportMenu: NSMenu?
    private weak var clearSongDataConfirmationWindow: NSWindow?
    private weak var documentReplacementConfirmationWindow: NSWindow?
    private var audioExportProgressSheet: AudioExportProgressSheet? {
        didSet {
            audioExportMenu?.update()
        }
    }

    private var isAudioExportInFlight: Bool {
        audioExportProgressSheet != nil
    }

    private var mainWindow: NSWindow? { windowController?.window }
    private var controlPanelView: ControlPanelView? { windowController?.controlPanelView }
    private var trackerEditorView: TrackerEditorView? { windowController?.trackerEditorView }
    private var metadataTextView: PatternTextView? { trackerEditorView?.metadataTextView }
    private var patternInfoLabel: NSTextField? { trackerEditorView?.patternInfoLabel }
    private var patternHeaderTextView: PatternTextView? { trackerEditorView?.patternHeaderTextView }
    private var patternHeaderScrollView: NSScrollView? { trackerEditorView?.patternHeaderScrollView }
    private var gridScrollView: NSScrollView? { trackerEditorView?.gridScrollView }
    private var trackerDividerUnderlayView: TrackerDividerUnderlayView? { trackerEditorView?.trackerDividerUnderlayView }
    private var trackerChromeOverlayView: TrackerChromeOverlayView? { trackerEditorView?.trackerChromeOverlayView }
    private var patternSelector: NSPopUpButton? { controlPanelView?.patternSelector }
    private var editModeCheckbox: NSButton? { controlPanelView?.editModeButton }
    private var displayedMetadata: ParsedModuleMetadata? { loadedMetadata ?? blankDocument?.metadata }

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }

    override convenience init() {
        let environment = ProcessInfo.processInfo.environment
        let noteAuditionAudioSink = EditorNoteAuditionAudioSink()
        let playbackTimingRecorder = PlaybackTimingTraceConfiguration.makeRecorder(environment: environment)
        let runtimeCMixerTraceWriter = RuntimeCMixerTraceConfiguration.makeWriter(environment: environment)
        let runtimeMixerMetricsTraceWriter = RuntimeMixerMetricsTraceConfiguration.makeWriter(environment: environment)
        let adapterPlanProfileRecorder = AdapterPlanProfileConfiguration.makeRecorder(environment: environment)
        let audioOutput = PlaybackAudioOutputFactory.make(
            environment: environment,
            runtimeCMixerTraceWriter: runtimeCMixerTraceWriter,
            runtimeMixerMetricsTraceWriter: runtimeMixerMetricsTraceWriter
        )
        let playbackEngine = PlaybackEngine(
            audioEngine: audioOutput,
            runtimeCMixerTraceWriter: runtimeCMixerTraceWriter,
            playbackTimingRecorder: playbackTimingRecorder,
            adapterPlanProfileRecorder: adapterPlanProfileRecorder,
            environment: environment
        )
        self.init(playbackEngine: playbackEngine, playbackTimingRecorder: playbackTimingRecorder, auditionSink: noteAuditionAudioSink)
    }

    init(playbackEngine: PlaybackEngine, playbackTimingRecorder: PlaybackTimingTraceRecorder,
         auditionSink: EditorNoteAuditionPreviewSink, trackerEditStep: Int = TrackerEditStep.defaultStep) {
        self.playbackEngine = playbackEngine
        self.playbackTimingRecorder = playbackTimingRecorder
        self.trackerEditStep = trackerEditStep
        noteAuditionPreviewer = EditorNoteAuditionPreviewer(sink: auditionSink)
        super.init()
        (auditionSink as? EditorNoteAuditionAudioSink)?.setPreviewInvalidationHandler { [weak self] in
            Task { @MainActor in self?.handleEditorPreviewInvalidation() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        configureMenu()
        if windowController == nil {
            let controller = TrackerWindowController(theme: theme)
            wireTrackerWindowController(controller)
            let clipView = controller.trackerEditorView.gridScrollView.contentView
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(gridClipViewGeometryDidChange(_:)),
                    name: name,
                    object: clipView
                )
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(editorWindowDidResignKey(_:)),
                name: NSWindow.didResignKeyNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(trackerWindowWillBeginSheet(_:)),
                name: NSWindow.willBeginSheetNotification,
                object: controller.window
            )
            windowController = controller
            lastGridViewportSize = clipView.bounds.size
            resetToBlankTrackerDocument()
        }
        windowController?.showWindowAndActivate()
        if let metadataTextView {
            mainWindow?.makeFirstResponder(metadataTextView)
        }
        let debugOpenPath = ProcessInfo.processInfo.environment["VTX_OPEN_PATH"] ?? ""
        if !debugOpenPath.isEmpty {
            loadModule(from: URL(fileURLWithPath: debugOpenPath))
            return
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

#if DEBUG
    var editableDocumentForTesting: BlankTrackerDocument? { blankDocument }
    var contentRevisionForTesting: UInt64 { editableContentRevision }
    var preparedPlaybackRevisionForTesting: UInt64? { preparedEditablePlaybackRevision }
    var notePreviewTokenForTesting: EditorNoteAuditionPreviewToken? { noteAuditionPreviewer.activePreviewToken }
    var trackerCursorForTesting: PatternCursor { cursor }
    var trackerWindowForTesting: TrackerWindowController? { windowController }
    var songOrderEditorForTesting: SongOrderEditorWindowController? { songOrderEditorWindowController }

    func loadModuleForTesting(from url: URL) { loadModule(from: url) }
    func installEditableCopyForTesting(_ document: BlankTrackerDocument) { applyUntitledEditableCopy(document) }
#endif

    func applicationDidResignActive(_ notification: Notification) {
        metadataTextView?.cancelFieldEntry()
        cancelNoteAuditionForDocumentTransition()
    }

    @objc private func editorWindowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === mainWindow
                || window.windowController is InstrumentEditorWindowController
                || window.windowController is SampleEditorWindowController else { return }
        if window === mainWindow { metadataTextView?.cancelFieldEntry() }
        cancelNoteAuditionForDocumentTransition()
    }

    @objc private func trackerWindowWillBeginSheet(_ notification: Notification) {
        metadataTextView?.cancelFieldEntry()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case ApplicationMenuBuilder.Actions.newTrackerDocument,
             ApplicationMenuBuilder.Actions.openModuleFile,
             ApplicationMenuBuilder.Actions.showSongOrderEditor,
             ApplicationMenuBuilder.Actions.showInstrumentEditor,
             ApplicationMenuBuilder.Actions.showSampleEditor:
            return true
        case ApplicationMenuBuilder.Actions.exportXM:
            return ExportXMCoordinator.canExport(context: currentExportXMDocumentContext())
        case ApplicationMenuBuilder.Actions.exportWAV:
            return AudioExportPresentationGate.isCommandAvailable(
                isExportInFlight: isAudioExportInFlight
            ) {
                WAVExportCoordinator.canExport(context: currentWAVExportDocumentContext())
            }
        case ApplicationMenuBuilder.Actions.exportM4A:
            return AudioExportPresentationGate.isCommandAvailable(
                isExportInFlight: isAudioExportInFlight
            ) {
                M4AExportCoordinator.canExport(context: currentWAVExportDocumentContext())
            }
        case ApplicationMenuBuilder.Actions.makeEditableCopy:
            return LoadedModuleEditableCopyCoordinator.canInvoke(
                context: currentLoadedModuleEditableCopyContext(),
                hasConflictingPresentation: hasConflictingDocumentPresentation
            )
        case ApplicationMenuBuilder.Actions.undoDocumentEdit:
            menuItem.title = editableDocumentEditCoordinator.undoMenuItemTitle
            return !hasConflictingDocumentPresentation && editableDocumentEditCoordinator.canUndo
        case ApplicationMenuBuilder.Actions.redoDocumentEdit:
            menuItem.title = editableDocumentEditCoordinator.redoMenuItemTitle
            return !hasConflictingDocumentPresentation && editableDocumentEditCoordinator.canRedo
        case ApplicationMenuBuilder.Actions.newInstrument:
            return editableDocumentEditCoordinator.canCreateInstrument
        case ApplicationMenuBuilder.Actions.duplicateSample:
            return SampleEditorDuplicateCommandAvailability.canPerform(
                displayState: currentSampleEditorDisplayState(),
                isSampleEditorActionContext: sampleEditorWindowPresenter.isActionContextActive
            )
        case ApplicationMenuBuilder.Actions.moveSample:
            return SampleEditorMoveCommandAvailability.canPerform(
                displayState: currentSampleEditorDisplayState(),
                isSampleEditorActionContext: sampleEditorWindowPresenter.isActionContextActive
            )
        case ApplicationMenuBuilder.Actions.swapSample:
            return SampleEditorSwapCommandAvailability.canPerform(
                displayState: currentSampleEditorDisplayState(),
                isSampleEditorActionContext: sampleEditorWindowPresenter.isActionContextActive
            )
        case ApplicationMenuBuilder.Actions.play:
            return displayedMetadata != nil && canStartTrackerPlayback
        case #selector(explicitStartPressed(_:)):
            return displayedMetadata?.type == "XM" && canStartTrackerPlayback
        case ApplicationMenuBuilder.Actions.playCurrentPattern:
            return TrackerTransportCommandAvailability.canPlayCurrentPattern(
                metadata: displayedMetadata,
                currentPatternIndex: currentPatternIndex,
                isPlaybackActive: !canStartTrackerPlayback
            )
        case ApplicationMenuBuilder.Actions.stop:
            return !isStoppingTrackerPlayback && (playbackEngine.state.mode != .stopped || isTrackerPlaybackPreparing)
        case ApplicationMenuBuilder.Actions.toggleLoop:
            menuItem.state = isLoopPlaybackEnabled ? .on : .off
            return true
        case ApplicationMenuBuilder.Actions.toggleEditMode:
            menuItem.state = isEditModeEnabled ? .on : .off
            return true
        case ApplicationMenuBuilder.Actions.clearCurrentPattern:
            return canEditStoppedArrangement &&
                EditorCommandAvailability.canClearCurrentPattern(
                    hasBlankDocument: blankDocument != nil,
                    sourceContext: currentEditorNoteAuditionSourceContext()
                )
        case ApplicationMenuBuilder.Actions.clearSongData:
            return clearSongDataCoordinator.canBegin
        case #selector(NSWindow.performClose(_:)):
            return mainWindow != nil
        default:
            return true
        }
    }

    // AppDelegate owns mutable tracker/module state and pushes view updates into the window-controller tree.
    private func wireTrackerWindowController(_ controller: TrackerWindowController) {
        controller.trackerEditorView.metadataTextView.navigationHandler = { [weak self] command in
            self?.handlePatternNavigation(command)
        }
        controller.trackerEditorView.metadataTextView.editInputHandler = { [weak self] input in
            self?.handlePatternEditInput(input) ?? false
        }
        controller.trackerEditorView.metadataTextView.isNoteField = { [weak self] in
            self?.cursor.field == .note
        }
        controller.trackerEditorView.metadataTextView.fieldKeyHandler = { [weak self] character, isRepeat in
            self?.handlePatternFieldKey(character, isRepeat: isRepeat) ?? false
        }
        controller.trackerEditorView.metadataTextView.notePreviewTokenProvider = { [weak self] in
            self?.noteAuditionPreviewer.activePreviewToken
        }
        controller.trackerEditorView.metadataTextView.noteKeyReleaseHandler = { [weak self] token in
            self?.handlePatternNoteKeyRelease(token) ?? false
        }
        controller.trackerEditorView.metadataTextView.transportShortcutHandler = { [weak self] isRepeat in
            self?.handleSpacebarTransportShortcut(isRepeat: isRepeat) ?? false
        }
        controller.trackerEditorView.metadataTextView.wheelNavigationHandler = { [weak self] deltaY in
            self?.handlePatternWheel(deltaY: deltaY)
        }

        controller.controlPanelView.playButton.target = self
        controller.controlPanelView.playButton.action = #selector(playPressed(_:))
        controller.controlPanelView.stopButton.target = self
        controller.controlPanelView.stopButton.action = #selector(stopPressed(_:))
        let starts = controller.controlPanelView.transportStartsMenu
        for (title, command) in [("Play from Cursor", TrackerStartCommand.cursor),
                                 ("Restart Selected Order", .selectedOrder), ("Restart Song", .song)] {
            let item = NSMenuItem(title: title, action: #selector(explicitStartPressed(_:)), keyEquivalent: "")
            item.target = self
            item.tag = command.rawValue
            starts.addItem(item)
        }
        let patternStart = NSMenuItem(title: "Play Current Pattern at 00",
                                     action: #selector(playCurrentPatternPressed(_:)), keyEquivalent: "")
        patternStart.target = self
        starts.addItem(patternStart)
        controller.controlPanelView.loopButton.target = self
        controller.controlPanelView.loopButton.action = #selector(loopToggled(_:))
        controller.controlPanelView.editModeButton.target = self
        controller.controlPanelView.editModeButton.action = #selector(editModeToggled(_:))
        controller.controlPanelView.patternSelector.target = self
        controller.controlPanelView.patternSelector.action = #selector(patternSelectionChanged(_:))
        controller.controlPanelView.instrumentSelector.target = self
        controller.controlPanelView.instrumentSelector.action = #selector(instrumentSelectionChanged(_:))
        controller.controlPanelView.songPositionStepper.target = self
        controller.controlPanelView.songPositionStepper.action = #selector(currentSongPositionStepperChanged(_:))
        controller.controlPanelView.octaveSelector.target = self
        controller.controlPanelView.octaveSelector.action = #selector(octaveSelectionChanged(_:))
        controller.controlPanelView.speedField.delegate = self
        controller.controlPanelView.tempoField.delegate = self

        playbackEngine.positionDidChange = { [weak self] position in
            guard let self else { return }
            if self.trackerPlayIntent != nil, !self.playbackEngine.state.isPlaying {
                self.pendingTrackerPosition = position
            } else {
                self.applyPlaybackPosition(position)
            }
        }
        playbackEngine.playbackTimingDidChange = { [weak self] in
            self?.syncTimingControls()
        }
        playbackEngine.playbackDidStop = { [weak self] in
            self?.reconcileTrackerPlaybackStop()
        }
        playbackEngine.playbackDidFail = { [weak self] fault in
            self?.invalidateReplayAfterPlaybackFailure()
            self?.presentRuntimeMixerAdmissionFailure(fault)
        }
        playbackEngine.playbackHostDidFail = { [weak self] _ in
            self?.invalidateReplayAfterPlaybackFailure()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Playback Stopped"
            alert.informativeText = "The audio engine could not access playback state. Press Play to retry."
            self?.presentTopLevelDocumentAlert(alert)
        }
        playbackEngine.userLoopPlaybackDidFail = { [weak self] fault in
            self?.invalidateReplayAfterPlaybackFailure()
            self?.presentUserLoopPlaybackFailure(fault)
        }
        playbackEngine.runtimeAdapterPlanDidUpdate = { [weak self] in
            self?.syncControlPanelView()
        }
        songDuration.didChange = { [weak self] in self?.syncControlPanelView() }
        playbackEngine.playbackPreparationDidChange = { [weak self] in
            self?.syncControlPanelView()
        }

        controller.liveResizeWillStartHandler = { [weak self] in
            self?.trackerWindowWillStartLiveResize()
        }
        controller.liveResizeDidEndHandler = { [weak self] in
            self?.trackerWindowDidEndLiveResize()
        }
    }

    private func configureMenu() {
        let builtMenu = ApplicationMenuBuilder.build(target: self)
        audioExportMenu = builtMenu.audioExportMenu
        NSApp.mainMenu = builtMenu.mainMenu
        NSApp.windowsMenu = builtMenu.windowMenu
    }

    @objc
    private func openModuleFile(_ sender: Any?) {
        beginDocumentReplacement(.openModule)
    }

    @objc
    private func newTrackerDocument(_ sender: Any?) {
        beginDocumentReplacement(.newDocument)
    }

    private func beginDocumentReplacement(_ action: DocumentReplacementAction) {
        metadataTextView?.cancelFieldEntry()
        cancelTimingEdit()
        guard case let .confirmationRequired(request) = documentReplacementCoordinator.begin(action) else {
            return
        }
        let alert = DocumentReplacementAlert.make(request: request)
        documentReplacementConfirmationWindow = alert.window
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if DocumentReplacementAlert.isConfirmed(response) {
                _ = self.documentReplacementCoordinator.confirm(operationToken: request.operationToken)
            } else {
                self.documentReplacementCoordinator.cancel(operationToken: request.operationToken)
            }
            self.documentReplacementConfirmationWindow = nil
        }
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                alert.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response)
                }
            },
            fallback: { completion(alert.runModal()) }
        )
    }

    private func performDocumentReplacement(_ action: DocumentReplacementAction) {
        switch action {
        case .newDocument:
            resetToBlankTrackerDocument()
        case .openModule:
            chooseModuleFileAndOpen()
        }
    }

    private func chooseModuleFileAndOpen() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.data]
        panel.message = "Choose a MOD or XM module file"

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        loadModule(from: url)
    }

    @objc private func undoDocumentEdit(_ sender: Any?) {
        metadataTextView?.cancelFieldEntry()
        guard !hasConflictingDocumentPresentation else { return }
        editableDocumentEditCoordinator.undo()
    }

    @objc private func redoDocumentEdit(_ sender: Any?) {
        metadataTextView?.cancelFieldEntry()
        guard !hasConflictingDocumentPresentation else { return }
        editableDocumentEditCoordinator.redo()
    }

    @objc
    private func newInstrument(_ sender: Any?) {
        guard editableDocumentEditCoordinator.createInstrument() else { return }
        showInstrumentEditor(nil)
    }

    @objc
    private func duplicateSample(_ sender: Any?) {
        let displayState = currentSampleEditorDisplayState()
        guard SampleEditorDuplicateCommandAvailability.canPerform(
            displayState: displayState,
            isSampleEditorActionContext: sampleEditorWindowPresenter.isActionContextActive
        ), let document = blankDocument else { return }
        _ = editableDocumentEditCoordinator.duplicateSample(
            instrumentAt: document.selection.selectedInstrument - 1,
            sampleAt: document.selection.selectedSample - 1
        )
    }

    @objc
    private func moveSample(_ sender: Any?) {
        let displayState = currentSampleEditorDisplayState()
        guard SampleEditorMoveCommandAvailability.canPerform(
            displayState: displayState,
            isSampleEditorActionContext: sampleEditorWindowPresenter.isActionContextActive
        ), let request = sampleEditorMoveCoordinator.begin() else { return }
        let sheet = SampleEditorMoveSheet(request: request)
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            guard SampleEditorMoveSheet.isConfirmed(response),
                  let destinationIndex = sheet.destinationIndex else {
                self.sampleEditorMoveCoordinator.cancel(operationToken: request.operationToken)
                return
            }
            _ = self.sampleEditorMoveCoordinator.confirm(
                operationToken: request.operationToken,
                destinationSampleIndex: destinationIndex
            )
        }
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                sheet.alert.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response)
                }
            },
            fallback: { completion(sheet.alert.runModal()) }
        )
    }

    @objc
    private func swapSample(_ sender: Any?) {
        let displayState = currentSampleEditorDisplayState()
        guard SampleEditorSwapCommandAvailability.canPerform(
            displayState: displayState,
            isSampleEditorActionContext: sampleEditorWindowPresenter.isActionContextActive
        ), let request = sampleEditorSwapCoordinator.begin() else { return }
        let sheet = SampleEditorSwapSheet(request: request)
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            guard SampleEditorSwapSheet.isConfirmed(response),
                  let destinationIndex = sheet.destinationIndex else {
                self.sampleEditorSwapCoordinator.cancel(operationToken: request.operationToken)
                return
            }
            _ = self.sampleEditorSwapCoordinator.confirm(
                operationToken: request.operationToken,
                destinationSampleIndex: destinationIndex
            )
        }
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                sheet.alert.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response)
                }
            },
            fallback: { completion(sheet.alert.runModal()) }
        )
    }

    @objc
    private func exportXM(_ sender: Any?) {
        let destinationProvider = NSSavePanelExportXMDestinationProvider()
        let coordinator = ExportXMCoordinator(destinationProvider: destinationProvider)
        handleExportXMShellResult(
            coordinator.beginExport(context: currentExportXMDocumentContext())
        )
    }

    @objc
    private func exportWAV(_ sender: Any?) {
        AudioExportPresentationGate.performIfAvailable(isExportInFlight: isAudioExportInFlight) {
            let destinationProvider = NSSavePanelWAVExportDestinationProvider()
            let coordinator = WAVExportCoordinator(destinationProvider: destinationProvider)
            handleWAVExportStartResult(
                coordinator.beginExport(context: currentWAVExportDocumentContext())
            )
        }
    }

    @objc
    private func exportM4A(_ sender: Any?) {
        AudioExportPresentationGate.performIfAvailable(isExportInFlight: isAudioExportInFlight) {
            let destinationProvider = NSSavePanelM4AExportDestinationProvider()
            let coordinator = M4AExportCoordinator(destinationProvider: destinationProvider)
            handleM4AExportStartResult(
                coordinator.beginExport(context: currentWAVExportDocumentContext())
            )
        }
    }

    @objc
    private func makeEditableCopy(_ sender: Any?) {
        LoadedModuleEditableCopyCoordinator().perform(
            contextProvider: { [weak self] in
                self?.currentLoadedModuleEditableCopyContext() ?? .none(isPlaybackActive: false)
            },
            presentationConflictProvider: { [weak self] in
                self?.hasConflictingDocumentPresentation ?? true
            }
        ) { [weak self] result in
            self?.discardHiddenSongOrderEditorController()
            self?.handleLoadedModuleEditableCopyResult(result)
        }
    }

    private func currentExportXMDocumentContext() -> ExportXMDocumentContext {
        if let document = blankDocument, loadedMetadata == nil {
            return .editable(
                document: document,
                displayName: document.title,
                isPlaybackActive: playbackEngine.state.isPlaying,
                hasValidEditableState: displayedMetadata != nil
            )
        }

        if loadedMetadata != nil {
            return .loadedReadOnly(isPlaybackActive: playbackEngine.state.isPlaying)
        }

        return .none(isPlaybackActive: playbackEngine.state.isPlaying)
    }

    private func currentWAVExportDocumentContext() -> WAVExportDocumentContext {
        if let document = blankDocument, loadedMetadata == nil {
            return .editable(
                document: document,
                displayName: document.title,
                isPlaybackActive: playbackEngine.state.isPlaying,
                hasValidDisplayState: displayedMetadata != nil
            )
        }

        if let metadata = loadedMetadata {
            return .loadedReadOnly(
                playbackSong: playbackEngine.song,
                displayName: metadata.title,
                isPlaybackActive: playbackEngine.state.isPlaying,
                hasValidDisplayState: displayedMetadata != nil
            )
        }

        return .none(isPlaybackActive: playbackEngine.state.isPlaying)
    }

    private func handleExportXMShellResult(_ result: ExportXMShellResult) {
        guard let title = result.userFacingTitle,
              let message = result.userFacingMessage else {
            return
        }

        let alert = NSAlert()
        if case .failed = result {
            alert.alertStyle = .warning
        } else {
            alert.alertStyle = .informational
        }
        alert.messageText = title
        alert.informativeText = message
        presentTopLevelDocumentAlert(alert)
    }

    private func handleWAVExportStartResult(_ result: WAVExportStartResult) {
        guard case let .ready(plan, destination) = result else {
            return
        }

        guard let export = AudioExportPresentationGate.performIfAvailable(
            isExportInFlight: isAudioExportInFlight,
            operation: {
                let cancellationToken = WAVExportCancellationToken()
                let progressSheet = AudioExportProgressSheet(title: "Export WAV") {
                    cancellationToken.cancel()
                }
                audioExportProgressSheet = progressSheet
                return (cancellationToken: cancellationToken, progressSheet: progressSheet)
            }
        ) else {
            return
        }
        let cancellationToken = export.cancellationToken
        let progressSheet = export.progressSheet
        if let mainWindow {
            progressSheet.beginSheet(for: mainWindow)
        } else {
            progressSheet.show()
        }
        refreshEditorsForCurrentDocumentState()

        DispatchQueue.global(qos: .userInitiated).async { [plan, destination, cancellationToken] in
            let completion = WAVExportCoordinator.export(
                plan: plan,
                to: destination,
                cancellationToken: cancellationToken
            ) { progress in
                Task { @MainActor [weak self] in
                    self?.audioExportProgressSheet?.update(progress)
                }
            }
            Task { @MainActor [weak self] in
                self?.finishWAVExport(completion)
            }
        }
    }

    private func finishWAVExport(_ result: WAVExportCompletionResult) {
        audioExportProgressSheet = AudioExportPresentationGate.endPresentation(audioExportProgressSheet) {
            $0.close()
        }
        refreshEditorsAfterDocumentSheetDismissal()
        WAVExportPerformanceSummaryLogger.writeIfEnabled(result)

        if case .cancelled = result {
            return
        }

        let alert = NSAlert()
        if case .failed = result {
            alert.alertStyle = .warning
        } else {
            alert.alertStyle = .informational
        }
        alert.messageText = result.userFacingTitle
        alert.informativeText = result.userFacingMessage
        presentTopLevelDocumentAlert(alert)
    }

    private func handleM4AExportStartResult(_ result: M4AExportStartResult) {
        guard case let .ready(plan, destination) = result else {
            return
        }

        guard let export = AudioExportPresentationGate.performIfAvailable(
            isExportInFlight: isAudioExportInFlight,
            operation: {
                let cancellationToken = M4AExportCancellationToken()
                let progressSheet = AudioExportProgressSheet(title: "Export M4A") {
                    cancellationToken.cancel()
                }
                audioExportProgressSheet = progressSheet
                return (cancellationToken: cancellationToken, progressSheet: progressSheet)
            }
        ) else {
            return
        }
        let cancellationToken = export.cancellationToken
        let progressSheet = export.progressSheet
        if let mainWindow {
            progressSheet.beginSheet(for: mainWindow)
        } else {
            progressSheet.show()
        }
        refreshEditorsForCurrentDocumentState()

        DispatchQueue.global(qos: .userInitiated).async { [plan, destination, cancellationToken] in
            let completion = M4AExportCoordinator.export(
                plan: plan,
                to: destination,
                cancellationToken: cancellationToken
            ) { progress in
                Task { @MainActor [weak self] in
                    self?.audioExportProgressSheet?.update(progress)
                }
            }
            Task { @MainActor [weak self] in
                self?.finishM4AExport(completion)
            }
        }
    }

    private func finishM4AExport(_ result: M4AExportCompletionResult) {
        audioExportProgressSheet = AudioExportPresentationGate.endPresentation(audioExportProgressSheet) {
            $0.close()
        }
        refreshEditorsAfterDocumentSheetDismissal()
        if case .cancelled = result {
            return
        }

        let alert = NSAlert()
        alert.alertStyle = if case .failed = result { .warning } else { .informational }
        alert.messageText = result.userFacingTitle
        alert.informativeText = result.userFacingMessage
        presentTopLevelDocumentAlert(alert)
    }

    private func currentLoadedModuleEditableCopyContext() -> LoadedModuleEditableCopyContext {
        if blankDocument != nil, loadedMetadata == nil {
            return .editable(isPlaybackActive: playbackEngine.state.isPlaying)
        }
        if loadedMetadata != nil {
            return .loadedReadOnly(
                moduleIdentity: loadedModuleIdentity,
                metadata: loadedMetadata,
                playbackSong: playbackEngine.song,
                selection: loadedModuleSelection,
                currentPatternIndex: currentPatternIndex,
                isPlaybackActive: playbackEngine.state.isPlaying
            )
        }
        return .none(isPlaybackActive: playbackEngine.state.isPlaying)
    }

    private func handleLoadedModuleEditableCopyResult(_ result: LoadedModuleEditableCopyResult) {
        let document: BlankTrackerDocument
        switch result {
        case let .copied(copy), let .normalized(copy, _):
            document = copy
        case .unavailable:
            presentLoadedModuleEditableCopyMessage(result)
            return
        }

        cancelNoteAuditionForDocumentTransition()
        playbackEngine.load(song: nil)
        applyUntitledEditableCopy(document)
        presentLoadedModuleEditableCopyMessage(result)
    }

    private func applyUntitledEditableCopy(_ document: BlankTrackerDocument) {
        cancelTimingEdit()
        resetTrackerPlaybackSession()
        editableDocumentIdentity = UUID()
        loadedModuleIdentity = nil
        blankDocument = document
        loadedMetadata = nil
        songDuration.update(document: document, identity: editableDocumentIdentity)
        editableDocumentEditCoordinator.discardUndoHistory()
        loadedModuleSelection = .default
        debugAutoplayTimer?.invalidate()
        debugAutoplayTimer = nil
        debugStopTimer?.invalidate()
        debugStopTimer = nil
        selectedSongPositionIndex = document.currentPosition
        currentPatternIndex = document.currentPatternIndex
        cursor = PatternCursor(row: 0, channel: 0, field: .note)
        visibleGridRangesByRow = [:]
        currentViewportState = nil
        currentViewportLayout = nil
        updateEditablePatternSelector(for: document)
        renderCurrentPattern(metadata: document.metadata)
        syncControlPanelView()
    }

    private func presentLoadedModuleEditableCopyMessage(_ result: LoadedModuleEditableCopyResult) {
        guard let title = result.userFacingTitle,
              let message = result.userFacingMessage else {
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        if let buttonTitle = result.acknowledgementButtonTitle {
            alert.addButton(withTitle: buttonTitle)
        }
        presentTopLevelDocumentAlert(alert)
    }

    @objc
    private func showSongOrderEditor(_ sender: Any?) {
        let controller: SongOrderEditorWindowController
        if let existingController = songOrderEditorWindowController {
            controller = existingController
        } else {
            controller = SongOrderEditorWindowController()
            controller.closeHandler = { [weak self, weak controller] in
                guard let self, let controller,
                      self.songOrderEditorWindowController === controller else {
                    return
                }
                self.songOrderEditorWindowController = nil
            }
            songOrderEditorWindowController = controller
        }
        controller.onOrderSelected = { [weak self] orderPosition in
            self?.selectSongOrderEditorOrder(orderPosition)
        }
        controller.onPatternSelected = { [weak self] patternIndex in
            self?.selectSongOrderEditorPattern(patternIndex)
        }
        controller.onPatternDoubleClickedForAssignment = { [weak self] patternIndex in
            self?.assignSongOrderEditorPattern(patternIndex)
        }
        controller.onNewPatternRequested = { [weak self] in
            self?.createSongOrderEditorNewPattern()
        }
        controller.onDuplicateCurrentPattern = { [weak self] in
            self?.duplicateSongOrderEditorCurrentPattern()
        }
        controller.onClearCurrentPattern = { [weak self] in
            self?.clearSongOrderEditorCurrentPattern()
        }
        controller.onInsertOrderAfterSelected = { [weak self] in
            self?.insertSongOrderEditorOrderAfterSelected()
        }
        controller.onDeleteSelectedOrder = { [weak self] in
            self?.deleteSongOrderEditorSelectedOrder()
        }
        controller.onDuplicateSelectedOrder = { [weak self] in
            self?.duplicateSongOrderEditorSelectedOrder()
        }
        controller.onMoveSelectedOrderUp = { [weak self] in
            self?.moveSongOrderEditorSelectedOrderUp()
        }
        controller.onMoveSelectedOrderDown = { [weak self] in
            self?.moveSongOrderEditorSelectedOrderDown()
        }
        controller.onStepSelectedOrderPattern = { [weak self] delta in
            self?.stepSongOrderEditorSelectedOrderPattern(delta: delta)
        }
        controller.onClearSongRequested = { [weak self] in
            _ = self?.beginClearSongDataConfirmation()
        }
        controller.apply(displayState: currentSongOrderEditorDisplayState())
        controller.showWindowAndActivate()
    }

    @objc
    private func showInstrumentEditor(_ sender: Any?) {
        instrumentEditorWindowPresenter.show(
            displayState: currentInstrumentEditorDisplayState(),
            instrumentSelectionHandler: { [weak self] in self?.selectInstrumentSlot($0) ?? false },
            sampleSelectionHandler: { [weak self] in self?.selectSampleSlot($0) ?? false },
            instrumentNameEditHandler: { [weak self] index, name in
                self?.editableDocumentEditCoordinator.renameInstrument(at: index, name: name) ?? false
            },
            sampleVolumeEditHandler: { [weak self] instrumentIndex, sampleIndex, volume in
                self?.editableDocumentEditCoordinator.setSampleVolume(
                    instrumentAt: instrumentIndex,
                    sampleAt: sampleIndex,
                    volume: volume
                ) ?? false
            },
            sampleRelativeNoteEditHandler: { [weak self] instrumentIndex, sampleIndex, relativeNote in
                self?.editableDocumentEditCoordinator.setSampleRelativeNote(
                    instrumentAt: instrumentIndex,
                    sampleAt: sampleIndex,
                    relativeNote: relativeNote
                ) ?? false
            },
            sampleFinetuneEditHandler: { [weak self] instrumentIndex, sampleIndex, finetune in
                self?.editableDocumentEditCoordinator.setSampleFinetune(
                    instrumentAt: instrumentIndex,
                    sampleAt: sampleIndex,
                    finetune: finetune
                ) ?? false
            },
            samplePanningEditHandler: { [weak self] instrumentIndex, sampleIndex, panning in
                self?.editableDocumentEditCoordinator.setSamplePanning(
                    instrumentAt: instrumentIndex,
                    sampleAt: sampleIndex,
                    panning: panning
                ) ?? false
            },
            keymapRangeAssignmentHandler: { [weak self] focusedNote in
                self?.beginInstrumentKeymapRangeAssignment(focusedNote: focusedNote) ?? false
            },
            onScreenNoteHandler: { [weak self] intent in
                switch intent {
                case let .press(noteValue): self?.handleInstrumentEditorOnScreenNotePress(noteValue) ?? false
                case let .release(noteValue): self?.handleInstrumentEditorOnScreenNoteRelease(noteValue) ?? false
                }
            },
            noteAuditionKeyDownHandler: { [weak self] character, isRepeat in
                self?.handleInstrumentEditorNoteAuditionKeyDown(character, isRepeat: isRepeat) ?? false
            },
            noteAuditionKeyUpHandler: { [weak self] character in
                self?.handleInstrumentEditorNoteAuditionKeyUp(character) ?? false
            },
            noteAuditionCancelHandler: { [weak self] in
                self?.cancelInstrumentEditorNoteAudition()
            }
        )
    }

    private func currentInstrumentEditorDisplayState() -> InstrumentEditorDisplayState {
        if let blankDocument {
            return .editableDocument(
                blankDocument,
                isPlaybackActive: !isStoppedForDocumentEdits,
                allowsKeymapRangeAssignment: instrumentKeymapRangeAssignmentCoordinator.canBegin
            )
        }
        if loadedMetadata != nil {
            return .loadedModule(playbackSong: playbackEngine.song, selection: loadedModuleSelection)
        }
        return .empty
    }

    private func currentInstrumentKeymapRangeAssignmentContext() -> InstrumentKeymapRangeAssignmentContext {
        InstrumentKeymapRangeAssignmentContext(
            documentIdentity: loadedMetadata == nil ? editableDocumentIdentity : nil,
            documentRevision: editableDocumentRevision,
            editContext: currentEditableDocumentEditContext(),
            hasConflictingModalSheet: hasConflictingDocumentPresentation
        )
    }

    private func beginInstrumentKeymapRangeAssignment(focusedNote: UInt8?) -> Bool {
        guard let request = instrumentKeymapRangeAssignmentCoordinator.begin(
            focusedNote: focusedNote,
            selectedOctave: selectedOctave
        ) else { return false }
        let sheet = InstrumentKeymapRangeAssignmentSheet(request: request)
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            guard response == .alertFirstButtonReturn else {
                self.instrumentKeymapRangeAssignmentCoordinator.cancel(operationToken: request.operationToken)
                return
            }
            guard let result = InstrumentKeymapRangeAssignmentConfirmationGate.perform(
                in: self.currentInstrumentKeymapRangeAssignmentContext(),
                commit: {
                    self.instrumentKeymapRangeAssignmentCoordinator.commit(
                        operationToken: request.operationToken,
                        lowerNote: sheet.firstNote,
                        upperNote: sheet.lastNote
                    )
                }
            ) else {
                self.instrumentKeymapRangeAssignmentCoordinator.cancel(
                    operationToken: request.operationToken
                )
                return
            }
            if case let .failure(failure) = result {
                self.presentInstrumentKeymapRangeAssignmentError(failure)
            }
        }
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                sheet.alert.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response)
                }
            },
            fallback: { completion(sheet.alert.runModal()) }
        )
        return true
    }

    private func presentInstrumentKeymapRangeAssignmentError(
        _ failure: SampleKeymapRangeEditFailure
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Note Range Not Mapped"
        alert.informativeText = failure.keymapRangeAssignmentMessage
        presentSampleEditorWAVAlert(alert) { _ in }
    }

    @objc
    private func showSampleEditor(_ sender: Any?) {
        sampleEditorWindowPresenter.show(
            displayState: currentSampleEditorDisplayState(),
            instrumentSelectionHandler: { [weak self] in self?.selectInstrumentSlot($0) ?? false },
            sampleSelectionHandler: { [weak self] in self?.selectSampleSlot($0) ?? false },
            sineGenerationHandler: { [weak self] in self?.generateSineFromSampleEditor() ?? false },
            wavLoadHandler: { [weak self] in self?.beginSampleEditorWAVImport() ?? false },
            clearHandler: { [weak self] in self?.beginSampleEditorClear() ?? false },
            auditionHandlers: .init(
                start: { [weak self] in self?.startSampleEditorAudition() },
                stop: { [weak self] in self?.stopSampleEditorAudition($0) ?? false }
            )
        )
    }

    private func currentSampleEditorDisplayState() -> SampleEditorDisplayState {
        if let blankDocument {
            return .editableDocument(
                blankDocument,
                isPlaybackActive: !isStoppedForDocumentEdits,
                isImportingWAV: sampleEditorWAVImportCoordinator.isImporting,
                hasConflictingLifecycleOperation: sampleEditorClearCoordinator.isActive ||
                    sampleEditorMoveCoordinator.isActive ||
                    sampleEditorSwapCoordinator.isActive ||
                    hasConflictingDocumentPresentation,
                isPreviewAvailable: noteAuditionPreviewer.isPreviewAvailable
            )
        }
        if loadedMetadata != nil {
            return .loadedModule(
                playbackSong: playbackEngine.song,
                selection: loadedModuleSelection,
                isPreviewAvailable: noteAuditionPreviewer.isPreviewAvailable
            )
        }
        return .empty
    }

    private func currentSampleEditorWAVImportContext() -> SampleEditorWAVImportContext {
        SampleEditorWAVImportContext(
            documentIdentity: loadedMetadata == nil ? editableDocumentIdentity : nil,
            documentRevision: editableDocumentRevision,
            document: loadedMetadata == nil ? blankDocument : nil,
            isPlaybackActive: !isStoppedForDocumentEdits
        )
    }

    private func beginSampleEditorWAVImport() -> Bool {
        guard !sampleEditorClearCoordinator.isActive,
              !sampleEditorMoveCoordinator.isActive,
              !sampleEditorSwapCoordinator.isActive,
              !hasConflictingDocumentPresentation else { return false }
        return sampleEditorWAVImportCoordinator.begin()
    }

    private func currentSampleEditorClearContext() -> SampleEditorClearContext {
        SampleEditorClearContext(
            documentIdentity: loadedMetadata == nil ? editableDocumentIdentity : nil,
            documentRevision: editableDocumentRevision,
            editContext: currentEditableDocumentEditContext(),
            hasConflictingLifecycleOperation: sampleEditorWAVImportCoordinator.isImporting ||
                sampleEditorMoveCoordinator.isActive ||
                sampleEditorSwapCoordinator.isActive,
            hasConflictingModalPresentation: hasConflictingDocumentPresentation
        )
    }

    private func beginSampleEditorClear() -> Bool {
        guard let request = sampleEditorClearCoordinator.begin() else { return false }
        let alert = SampleEditorClearAlert.make(request: request)
        presentSampleEditorWAVAlert(alert) { [weak self] response in
            guard let self else { return }
            if SampleEditorClearAlert.isConfirmed(response) {
                _ = self.sampleEditorClearCoordinator.confirm(
                    operationToken: request.operationToken
                )
            } else {
                self.sampleEditorClearCoordinator.cancel(
                    operationToken: request.operationToken
                )
            }
        }
        return true
    }

    private func currentSampleEditorMoveContext() -> SampleEditorMoveContext {
        SampleEditorMoveContext(
            documentIdentity: loadedMetadata == nil ? editableDocumentIdentity : nil,
            documentRevision: editableDocumentRevision,
            editContext: currentEditableDocumentEditContext(),
            hasConflictingLifecycleOperation: sampleEditorWAVImportCoordinator.isImporting ||
                sampleEditorClearCoordinator.isActive ||
                sampleEditorSwapCoordinator.isActive,
            hasConflictingModalPresentation: hasConflictingDocumentPresentation
        )
    }

    private func currentSampleEditorSwapContext() -> SampleEditorSwapContext {
        SampleEditorSwapContext(
            documentIdentity: loadedMetadata == nil ? editableDocumentIdentity : nil,
            documentRevision: editableDocumentRevision,
            editContext: currentEditableDocumentEditContext(),
            hasConflictingLifecycleOperation: sampleEditorWAVImportCoordinator.isImporting ||
                sampleEditorClearCoordinator.isActive ||
                sampleEditorMoveCoordinator.isActive,
            hasConflictingModalPresentation: hasConflictingDocumentPresentation
        )
    }

    private func chooseSampleEditorWAVFile(
        request: SampleEditorWAVFileRequest,
        completion: @escaping @MainActor (URL?) -> Void
    ) {
        let panel = SampleEditorWAVOpenPanel.make(request: request)
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                panel.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response == .OK ? panel.url : nil)
                }
            },
            fallback: { completion(panel.runModal() == .OK ? panel.url : nil) }
        )
    }

    private func chooseSampleEditorOccupiedImport(
        canAddAsNew: Bool,
        completion: @escaping @MainActor (SampleEditorOccupiedSampleImportChoice?) -> Void
    ) {
        let alert = SampleEditorOccupiedImportAlert.make(canAddAsNew: canAddAsNew)
        presentSampleEditorWAVAlert(alert) {
            completion(SampleEditorOccupiedImportAlert.choice(for: $0))
        }
    }

    private func chooseSampleEditorWAVStereoChannel(
        completion: @escaping @MainActor (SampleImportChannelMode?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Choose Stereo Channel"
        alert.informativeText = "Choose how this stereo audio file should become a mono XM sample."
        ["Mix to Mono", "Left", "Right", "Cancel"].forEach { alert.addButton(withTitle: $0) }
        presentSampleEditorWAVAlert(alert) { response in
            let mode: SampleImportChannelMode? = switch response {
            case .alertFirstButtonReturn: .mixToMono
            case .alertSecondButtonReturn: .left
            case .alertThirdButtonReturn: .right
            default: nil
            }
            completion(mode)
        }
    }

    private func commitSampleEditorWAVImport(
        _ candidate: NormalizedSampleImport,
        action: SampleEditorAudioImportAction
    ) -> Bool {
        cancelNoteAuditionForDocumentTransition()
        switch action {
        case let .fillOrReplace(destination):
            return editableDocumentEditCoordinator.importAudioSample(
                candidate,
                destination: destination
            )
        case let .addAsNew(instrumentIndex, originalSampleCount):
            return editableDocumentEditCoordinator.addAudioSample(
                candidate,
                instrumentIndex: instrumentIndex,
                originalSampleCount: originalSampleCount
            )
        }
    }

    private func presentSampleEditorWAVImportError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Sample Import Failed"
        alert.informativeText = message
        presentSampleEditorWAVAlert(alert) { _ in }
    }

    private func presentSampleEditorWAVAlert(
        _ alert: NSAlert,
        completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void
    ) {
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                alert.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response)
                }
            },
            fallback: { completion(alert.runModal()) }
        )
    }

    private func presentRuntimeMixerAdmissionFailure(_ fault: RuntimeCMixerAdmissionFault) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Playback Stopped"
        switch fault.reason {
        case .voiceCapacity:
            alert.informativeText = "The mixer reached its fixed 256-voice capacity. Restart playback to try again. If this repeats, report the module and playback position."
        case .invalidArgument:
            alert.informativeText = "The mixer rejected an invalid voice request. Restart playback to try again. If this repeats, report the module and playback position."
        }
        presentTopLevelDocumentAlert(alert)
    }

    private func presentUserLoopPlaybackFailure(_ fault: RuntimeUserLoopPlaybackFailure) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let isFiniteSong = fault.scope.transportKind == .finiteSong
        alert.messageText = isFiniteSong ? "Playback Stopped" : "Loop Playback Stopped"
        switch fault {
        case .planning(let native, _):
            if isFiniteSong {
                alert.informativeText = "The audio engine could not continue playback. Press Play to retry."
            } else {
                alert.informativeText = native.reason == .missingSuccessor
                    ? "Audio planning missed a loop boundary. Press Play to retry."
                    : "The audio engine could not continue the loop. Press Play to retry."
            }
        case .host:
            alert.informativeText = "The audio engine could not access playback state. Press Play to retry."
        case .refresh:
            alert.informativeText = "The playback settings changed. Press Play to restart the loop."
        }
        presentTopLevelDocumentAlert(alert)
    }

    private func presentTopLevelDocumentAlert(_ alert: NSAlert) {
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                alert.beginSheetModal(for: hostWindow) { _ in restoreAuxiliaryWindow() }
            },
            fallback: { alert.runModal() }
        )
    }

    private func presentDocumentSheet(
        begin: (_ hostWindow: NSWindow, _ restoreAuxiliaryWindow: @escaping @MainActor () -> Void) -> Void,
        fallback: () -> Void,
        refreshSongOrderEditor: Bool = true
    ) {
        cancelTimingEdit()
        let presentation = LoadedModuleEditableCopyAlertHostPolicy.presentation(
            keyWindow: NSApp.keyWindow,
            mainWindow: mainWindow
        )
        guard let hostWindow = presentation.hostWindow else {
            fallback()
            refreshEditorsAfterDocumentSheetDismissal(
                refreshSongOrderEditor: refreshSongOrderEditor
            )
            return
        }
        let auxiliaryWindow = presentation.auxiliaryWindowToRestore
        let auxiliaryWasFloating = (auxiliaryWindow as? NSPanel)?.isFloatingPanel
        if let auxiliaryWindow {
            (auxiliaryWindow as? NSPanel)?.isFloatingPanel = false
            auxiliaryWindow.orderBack(nil)
            hostWindow.makeKeyAndOrderFront(nil)
        }
        begin(hostWindow) { [weak self, weak auxiliaryWindow] in
            if let auxiliaryWindow {
                if let panel = auxiliaryWindow as? NSPanel, let auxiliaryWasFloating {
                    panel.isFloatingPanel = auxiliaryWasFloating
                }
                if auxiliaryWindow.isVisible, auxiliaryWindow.sheetParent == nil {
                    auxiliaryWindow.makeKeyAndOrderFront(nil)
                }
            }
            self?.refreshEditorsAfterDocumentSheetDismissal(
                refreshSongOrderEditor: refreshSongOrderEditor
            )
        }
        refreshEditorsForCurrentDocumentState(refreshSongOrderEditor: refreshSongOrderEditor)
    }

    private func refreshEditorsAfterDocumentSheetDismissal(refreshSongOrderEditor: Bool = true) {
        // AppKit can still report a just-dismissed sheet inside its completion
        // callback, so recompute dependent editor eligibility on the next turn.
        InstrumentKeymapRangeAssignmentSheetLifecycle.refreshAfterDismissal { [weak self] in
            self?.refreshEditorsForCurrentDocumentState(
                refreshSongOrderEditor: refreshSongOrderEditor
            )
        }
    }

    private func refreshEditorsForCurrentDocumentState(refreshSongOrderEditor: Bool = true) {
        syncTimingControls()
        if refreshSongOrderEditor {
            self.refreshSongOrderEditor()
        }
        refreshInstrumentEditor()
        sampleEditorWindowPresenter.refresh(displayState: currentSampleEditorDisplayState())
    }

    private func currentDocumentReplacementContext() -> DocumentReplacementContext {
        let source: DocumentReplacementSource
        if let document = blankDocument, loadedMetadata == nil {
            source = .editable(
                documentIdentity: editableDocumentIdentity,
                documentRevision: editableDocumentRevision,
                document: document
            )
        } else if blankDocument == nil, loadedMetadata != nil {
            source = .loadedReadOnly
        } else {
            source = .none
        }
        return DocumentReplacementContext(
            source: source,
            hasConflictingDocumentPresentation: hasConflictingDocumentPresentation(
                excluding: documentReplacementConfirmationWindow
            )
        )
    }

    private var hasConflictingDocumentPresentation: Bool {
        hasConflictingDocumentPresentation(excluding: nil)
    }

    private func hasConflictingDocumentPresentation(excluding allowedWindow: NSWindow?) -> Bool {
        if audioExportProgressSheet != nil {
            return true
        }
        if let attachedSheet = mainWindow?.attachedSheet,
           attachedSheet !== allowedWindow {
            return true
        }
        if let modalWindow = NSApp.modalWindow,
           modalWindow !== allowedWindow {
            return true
        }
        return false
    }

    private func refreshClearSongDataAvailability() {
        NSApp.mainMenu?.update()
        songOrderEditorWindowController?.applyClearSongAvailability(
            clearSongDataCoordinator.canBegin
        )
    }

    private func refreshInstrumentEditor() {
        instrumentEditorWindowPresenter.refresh(displayState: currentInstrumentEditorDisplayState())
    }

    private func generateSineFromSampleEditor() -> Bool {
        guard !sampleEditorWAVImportCoordinator.isImporting,
              !sampleEditorClearCoordinator.isActive,
              !sampleEditorMoveCoordinator.isActive,
              !sampleEditorSwapCoordinator.isActive,
              !hasConflictingDocumentPresentation,
              editableDocumentEditCoordinator.canGenerateSineSample else { return false }
        cancelNoteAuditionForDocumentTransition()
        return editableDocumentEditCoordinator.generateSineSample()
    }

    private func startSampleEditorAudition() -> EditorNoteAuditionPreviewToken? {
        let displayState = currentSampleEditorDisplayState()
        guard displayState.isAuditionEnabled else {
            synchronizeEditorPreviewVisuals()
            return nil
        }
        let selection = currentEditorSelection()
        let request = SampleEditorAuditionRequestFactory.request(
            selection: selection,
            sourceContext: currentEditorNoteAuditionSourceContext()
        )
        let availability: EditorNoteAuditionAvailability
        if loadedMetadata != nil {
            availability = EditorNoteAuditionAvailabilityResolver.availability(
                for: request,
                loadedPlaybackSong: playbackEngine.song
            )
        } else if let blankDocument {
            availability = blankDocument.noteAuditionAvailability(for: request)
        } else {
            availability = .unavailable(.blankDocumentMissingInstrumentSamplePayload)
        }
        instrumentEditorWindowPresenter.clearOnScreenPressedState()
        let outcome = noteAuditionPreviewer.preview(
            request: request,
            availability: availability,
            keyIdentity: .sampleEditorAudition
        )
        synchronizeEditorPreviewVisuals()
        guard outcome.didAttemptPreview,
              noteAuditionPreviewer.activePreviewToken?.keyIdentity == .sampleEditorAudition else {
            return nil
        }
        return noteAuditionPreviewer.activePreviewToken
    }

    private func stopSampleEditorAudition(_ token: EditorNoteAuditionPreviewToken) -> Bool {
        let stopped = noteAuditionPreviewer.stopPreview(for: token)
        synchronizeEditorPreviewVisuals()
        return stopped
    }

    private func cancelNoteAuditionForDocumentTransition() {
        noteAuditionPreviewer.cancelPreview()
        instrumentEditorWindowPresenter.clearOnScreenPressedState()
        synchronizeEditorPreviewVisuals()
    }

    private func synchronizeEditorPreviewVisuals() {
        let token = noteAuditionPreviewer.activePreviewToken
        instrumentEditorWindowPresenter.synchronizeActivePreviewToken(
            token?.keyIdentity == .sampleEditorAudition ? nil : token
        )
        sampleEditorWindowPresenter.synchronizeActivePreviewToken(token)
    }

    private func handleEditorPreviewInvalidation() {
        noteAuditionPreviewer.invalidatePreviewState()
        synchronizeEditorPreviewVisuals()
        sampleEditorWindowPresenter.refresh(displayState: currentSampleEditorDisplayState())
    }

    private func cancelInstrumentEditorNoteAudition() {
        noteAuditionPreviewer.cancelPreview()
        synchronizeEditorPreviewVisuals()
    }

    private func selectSongOrderEditorOrder(_ orderPosition: Int) {
        guard !playbackEngine.state.isPlaying else {
            return
        }

        if blankDocument != nil, loadedMetadata == nil {
            _ = editableDocumentNavigationCoordinator.selectOrderPosition(orderPosition)
            return
        }

        guard let metadata = loadedMetadata,
              SongOrderEditorNavigation.loadedModuleSelection(
                  selectingOrderPosition: orderPosition,
                  metadata: metadata,
                  currentOrderPosition: selectedSongPositionIndex,
                  isPlaybackActive: playbackEngine.state.isPlaying
              ) != nil else {
            return
        }

        applySongPosition(orderPosition, in: metadata)
        renderCurrentPattern(metadata: metadata)
        syncControlPanelView()
    }

    private func selectSongOrderEditorPattern(_ patternIndex: Int) {
        guard !playbackEngine.state.isPlaying else {
            return
        }

        if blankDocument != nil, loadedMetadata == nil {
            _ = editableDocumentNavigationCoordinator.selectPatternForViewing(patternIndex)
            return
        }

        guard let metadata = loadedMetadata,
              let selectedPatternIndex = SongOrderEditorNavigation.loadedModulePatternSelection(
                  selectingPatternIndex: patternIndex,
                  metadata: metadata,
                  currentPatternIndex: currentPatternIndex,
                  isPlaybackActive: playbackEngine.state.isPlaying
              ),
              selectPatternForDisplay(selectedPatternIndex, in: metadata) else {
            return
        }

        cursor = PatternCursor(row: 0, channel: 0, field: .note)
        cancelPendingTrackerPlayback()
        renderCurrentPattern(metadata: metadata)
        syncControlPanelView()
    }

    private func assignSongOrderEditorPattern(_ patternIndex: Int) {
        guard blankDocument != nil else {
            selectSongOrderEditorPattern(patternIndex)
            return
        }
        applySongOrderEdit("Assign Pattern") { $0.assignPatternToSelectedOrder(patternIndex) }
    }

    private func createSongOrderEditorNewPattern() {
        applySongOrderEdit("New Pattern") { $0.createBlankPatternAndSelectForEditing() }
    }

    private func duplicateSongOrderEditorCurrentPattern() {
        applySongOrderEdit("Duplicate Pattern") { $0.duplicateCurrentPatternForEditing() }
    }

    private func clearSongOrderEditorCurrentPattern() {
        clearCurrentEditablePatternForEditing()
    }

    private func insertSongOrderEditorOrderAfterSelected() {
        applySongOrderEdit("Insert Order") { $0.insertOrderAfterSelected() }
    }

    private func deleteSongOrderEditorSelectedOrder() {
        applySongOrderEdit("Delete Order") { $0.deleteSelectedOrder() }
    }

    private func duplicateSongOrderEditorSelectedOrder() {
        applySongOrderEdit("Duplicate Order") { $0.duplicateSelectedOrder() }
    }

    private func moveSongOrderEditorSelectedOrderUp() {
        applySongOrderEdit("Move Order Up") { $0.moveSelectedOrderUp() }
    }

    private func moveSongOrderEditorSelectedOrderDown() {
        applySongOrderEdit("Move Order Down") { $0.moveSelectedOrderDown() }
    }

    private func stepSongOrderEditorSelectedOrderPattern(delta: Int) {
        applySongOrderEdit("Assign Pattern") { $0.stepSelectedOrderPattern(delta: delta) }
    }

    private func applySongOrderEdit(_ label: String, _ edit: (inout BlankTrackerDocument) -> Bool) {
        guard canEditStoppedArrangement, let version = currentEditableDocumentEditVersion else { return }
        var selectedOrder: Int?
        let committed = editableDocumentEditCoordinator.applyEdit(label: label, application: .songOrder) { document in
            guard edit(&document) else { return false }
            selectedOrder = document.currentPosition
            return true
        }
        // Assigning the existing reference or moving equal references can still select a row.
        if !committed, let selectedOrder, canEditStoppedArrangement, currentEditableDocumentEditVersion == version {
            if !editableDocumentNavigationCoordinator.selectOrderPosition(selectedOrder), let blankDocument {
                cursor = PatternCursor(row: 0, channel: 0, field: .note)
                refreshEditableDocumentPresentation(blankDocument)
            }
        }
    }

    private var isStoppedForDocumentEdits: Bool {
        playbackEngine.state.mode == .stopped && !isTrackerPlaybackPreparing && !isStoppingTrackerPlayback
    }

    private var canEditStoppedArrangement: Bool {
        isStoppedForDocumentEdits && !hasConflictingDocumentPresentation
    }

    private var currentEditableDocumentEditVersion: EditableDocumentEditVersion? {
        editableDocumentIdentity.map { EditableDocumentEditVersion(identity: $0, revision: editableDocumentRevision) }
    }

    private var timingEditVersion: EditableDocumentEditVersion? {
        guard canEditStoppedArrangement, blankDocument != nil, loadedMetadata == nil else { return nil }
        return currentEditableDocumentEditVersion
    }

    private func cancelTimingEdit() {
        timingEdit = nil
        controlPanelView?.cancelTimingEditing()
    }

    func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
        guard let version = timingEditVersion else { return false }
        timingEdit = (control, version)
        return true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        cancelTimingEdit()
        syncTimingControls()
        restoreTrackerEditorFocus()
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let panel = controlPanelView else { return }
        let edit = timingEdit
        timingEdit = nil
        let movement = notification.userInfo?[NSText.movementUserInfoKey] as? Int
        let commit = movement == NSTextMovement.return.rawValue ||
            movement == NSTextMovement.tab.rawValue || movement == NSTextMovement.backtab.rawValue
        let isSpeed = field === panel.speedField
        let range = isSpeed ? 1...31 : 32...255
        if commit, edit?.field === field, edit?.version == timingEditVersion,
           let value = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), range.contains(value) {
            editableDocumentEditCoordinator.applyEdit(label: isSpeed ? "Change Speed" : "Change BPM") { document in
                document.changeInitialTiming(.init(speed: isSpeed ? value : document.speed,
                                                   bpm: isSpeed ? document.tempo : value))
            }
        }
        syncTimingControls(endingEdit: field)
    }

    private func currentEditableDocumentEditContext() -> EditableDocumentEditContext {
        editableDocumentContext(isPlaybackActive: !isStoppedForDocumentEdits)
    }

    private func editableDocumentContext(isPlaybackActive: Bool) -> EditableDocumentEditContext {
        if let blankDocument, loadedMetadata == nil {
            return .editable(document: blankDocument, isPlaybackActive: isPlaybackActive)
        }
        return loadedMetadata == nil ? .none : .loadedReadOnly
    }

    private func applyEditableDocumentSnapshot(
        _ document: BlankTrackerDocument, application: EditableDocumentEditApplication
    ) {
        if case .captured = spaceReplay, let before = blankDocument {
            let samePatternGeometry = before.patterns.count == document.patterns.count &&
                zip(before.patterns, document.patterns).allSatisfy { old, new in
                    old.index == new.index && old.rowCount == new.rowCount && old.channels == new.channels
                }
            if case .clearSong = application {
                discardReplayAfterArrangementEdit()
            } else if before.orderTable != document.orderTable || before.songLength != document.songLength || !samePatternGeometry {
                discardReplayAfterArrangementEdit()
            }
        }
        let selectionChanged = blankDocument?.selection != document.selection
        blankDocument = document
        editableContentRevision &+= 1
        songDuration.update(document: document, identity: editableDocumentIdentity)
        if selectionChanged { cancelPreviewForSelectionChange() }
        switch application {
        case .content:
            break
        case .songOrder:
            cursor = PatternCursor(row: 0, channel: 0, field: .note)
        case .clearSong:
            cursor = .clearSongDataResetPosition
            visibleGridRangesByRow = [:]
            currentViewportState = nil
            currentViewportLayout = nil
        case let .trackerEntry(nextCursor, livePatternIndex):
            cursor = nextCursor
            if let livePatternIndex, let editedPattern = document.pattern(for: livePatternIndex),
               let identity = editableDocumentIdentity {
                playbackEngine.requestEditablePatternLoopRefresh(pattern: editedPattern, identity: identity)
            }
            renderCurrentPattern(metadata: document.metadata)
            syncControlPanelView()
            return
        }
        refreshEditableDocumentPresentation(document)
    }

    private func applyEditableNavigationSnapshot(
        _ document: BlankTrackerDocument,
        application: EditableDocumentNavigationApplication
    ) {
        switch application {
        case .userSelection:
            cancelPendingTrackerPlayback()
            cursor = PatternCursor(row: 0, channel: 0, field: .note)
        case let .playbackStopped(rowIndex):
            cursor.row = rowIndex
        }
        blankDocument = document
        refreshEditableDocumentPresentation(document)
    }

    private func refreshEditableDocumentPresentation(_ document: BlankTrackerDocument) {
        selectedSongPositionIndex = document.currentPosition
        currentPatternIndex = document.currentPatternIndex
        let metadata = document.metadata
        updateEditablePatternSelector(for: document)
        _ = selectPatternForDisplay(document.currentPatternIndex, in: metadata)
        renderCurrentPattern(metadata: metadata)
        syncControlPanelView()
    }

    private func currentSongOrderEditorDisplayState() -> SongOrderEditorDisplayState {
        if let blankDocument {
            return SongOrderEditorDisplayState.editableDocument(
                blankDocument,
                isOrderMutationEnabled: canEditStoppedArrangement,
                isClearSongEnabled: clearSongDataCoordinator.canBegin
            )
        }
        if let loadedMetadata {
            return SongOrderEditorDisplayState.loadedModule(
                metadata: loadedMetadata,
                selectedOrderPosition: selectedSongPositionIndex,
                currentPatternIndex: currentPatternIndex,
                isClearSongEnabled: clearSongDataCoordinator.canBegin
            )
        }
        return .empty
    }

    private func refreshSongOrderEditor() {
        guard let controller = songOrderEditorWindowController else { return }
        guard SongOrderEditorRefreshPolicy.shouldRefresh(
            isWindowVisible: controller.isVisibleForRefresh,
            isPlaybackActive: playbackEngine.state.isPlaying
        ) else {
            if controller.isVisibleForRefresh, playbackEngine.state.isPlaying {
                // Preserve the panel's playback-refresh policy while ensuring
                // this destructive control never looks spuriously available.
                controller.applyClearSongAvailability(false)
            }
            return
        }
        controller.applyIfVisible(displayState: currentSongOrderEditorDisplayState())
    }

    private func discardHiddenSongOrderEditorController() {
        guard let controller = songOrderEditorWindowController,
              !controller.isVisibleForRefresh else {
            return
        }
        controller.closeHandler = nil
        controller.close()
        songOrderEditorWindowController = nil
    }

    @objc
    private func clearCurrentPattern(_ sender: Any?) {
        clearCurrentEditablePatternForEditing()
    }

    @discardableResult
    private func clearCurrentEditablePatternForEditing() -> Bool {
        guard canEditStoppedArrangement else { return false }
        return editableDocumentEditCoordinator.applyEdit(label: "Clear Current Pattern") {
            $0.clearCurrentPattern()
        }
    }

    @objc
    private func clearSongData(_ sender: Any?) {
        _ = beginClearSongDataConfirmation()
    }

    @discardableResult
    private func beginClearSongDataConfirmation() -> Bool {
        guard let request = clearSongDataCoordinator.begin() else { return false }
        let alert = ClearSongDataAlert.make(request: request)
        clearSongDataConfirmationWindow = alert.window
        let completion: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if ClearSongDataAlert.isConfirmed(response) {
                _ = self.clearSongDataCoordinator.confirm(operationToken: request.operationToken)
            } else {
                self.clearSongDataCoordinator.cancel(operationToken: request.operationToken)
            }
            self.clearSongDataConfirmationWindow = nil
        }
        presentDocumentSheet(
            begin: { hostWindow, restoreAuxiliaryWindow in
                alert.beginSheetModal(for: hostWindow) { response in
                    restoreAuxiliaryWindow()
                    completion(response)
                }
            },
            fallback: { completion(alert.runModal()) },
            refreshSongOrderEditor: false
        )
        return true
    }

    private func currentClearSongDataContext() -> ClearSongDataContext {
        let hasConflict = hasConflictingDocumentPresentation(
            excluding: clearSongDataConfirmationWindow
        )
        if let document = blankDocument, loadedMetadata == nil {
            return ClearSongDataContext(
                source: .editable(
                    documentIdentity: editableDocumentIdentity,
                    documentRevision: editableDocumentRevision,
                    document: document
                ),
                isPlaybackActive: !isStoppedForDocumentEdits,
                hasConflictingDocumentPresentation: hasConflict
            )
        }
        if blankDocument == nil,
           let metadata = loadedMetadata,
           let playbackSong = playbackEngine.song {
            return ClearSongDataContext(
                source: .loadedReadOnly(
                    moduleIdentity: loadedModuleIdentity,
                    metadata: metadata,
                    playbackSong: playbackSong,
                    selection: loadedModuleSelection,
                    sourcePatternIndex: currentPatternIndex,
                    bridgeEligible: loadedModuleCanClearSongData()
                ),
                isPlaybackActive: !isStoppedForDocumentEdits,
                hasConflictingDocumentPresentation: hasConflict
            )
        }
        return ClearSongDataContext(
            source: .none,
            isPlaybackActive: !isStoppedForDocumentEdits,
            hasConflictingDocumentPresentation: hasConflict
        )
    }

    private func commitClearSongData(_ target: ClearSongDataCommitTarget) -> Bool {
        // Revalidate again at the write boundary; coordinator confirmation and
        // mutation therefore both reject a stale document or active transport.
        guard target.isCurrent(in: currentClearSongDataContext()) else { return false }
        switch target {
        case .editable:
            return editableDocumentEditCoordinator.clearSongData()
        case let .loadedReadOnly(_, metadata, playbackSong, selection, sourcePatternIndex):
            guard let document = BlankTrackerDocument.makeEditableCopyClearingSongData(
                from: metadata,
                playbackSong: playbackSong,
                selection: selection,
                sourcePatternIndex: sourcePatternIndex
            ) else { return false }
            cancelNoteAuditionForDocumentTransition()
            playbackEngine.load(song: nil)
            applyUntitledEditableCopy(document)
            return true
        }
    }

    private func loadModule(from url: URL) {
        let timingSession = playbackTimingRecorder.beginLifecycle("load")
        var timingMetadata: ParsedModuleMetadata?
        var timingPlaybackSong: PlaybackSong?
        do {
            discardHiddenSongOrderEditorController()
            let metadataStart = timingSession?.beginPhase()
            let metadata = try metadataLoader.load(fromPath: url.path)
            timingMetadata = metadata
            timingSession?.recordPhase(
                "module_metadata_loader_load",
                startedAt: metadataStart,
                fields: PlaybackTimingTraceFields.moduleMetadata(metadata)
            )

            let stateUpdateStart = timingSession?.beginPhase()
            cancelTimingEdit()
            cancelNoteAuditionForDocumentTransition()
            resetTrackerPlaybackSession()
            editableDocumentIdentity = nil
            loadedModuleIdentity = UUID()
            blankDocument = nil
            loadedMetadata = metadata
            editableDocumentEditCoordinator.discardUndoHistory()
            timingSession?.recordPhase("app_module_state_update", startedAt: stateUpdateStart)

            let playbackSongBuildStart = timingSession?.beginPhase()
            let playbackSong = try? PlaybackSongBuilder.build(from: metadata, modulePath: url.path)
            timingPlaybackSong = playbackSong
            songDuration.load(song: playbackSong, identity: loadedModuleIdentity)
            timingSession?.recordPhase(
                "playback_song_builder_build",
                startedAt: playbackSongBuildStart,
                fields: PlaybackTimingTraceFields.playbackSong(playbackSong, buildSucceeded: playbackSong != nil)
            )

            let engineLoadStart = timingSession?.beginPhase()
            let launchContext = playbackEngine.startContext(
                for: PlaybackDebugLaunchConfiguration.parse().startRequest, in: playbackSong)
            playbackEngine.load(song: playbackSong, startContext: launchContext, timingSession: timingSession)
            timingSession?.recordPhase(
                "playback_engine_load",
                startedAt: engineLoadStart,
                fields: PlaybackTimingTraceFields.playbackSong(playbackSong)
            )

            let selectionResetStart = timingSession?.beginPhase()
            selectedPatternSelectionIndex = 0
            selectedSongPositionIndex = 0
            currentPatternIndex = 0
            loadedModuleSelection = clampedLoadedModuleSelection(.default, song: playbackSong)
            cursor = PatternCursor(row: 0, channel: 0, field: .note)
            isEditModeEnabled = false
            isLoopPlaybackEnabled = false
            editModeCheckbox?.state = .off
            timingSession?.recordPhase("app_selection_reset", startedAt: selectionResetStart)

            let trackerRefreshStart = timingSession?.beginPhase()
            if metadata.type == "XM", !metadata.xmPatterns.isEmpty {
                patternInfoLabel?.isHidden = true
                patternHeaderScrollView?.isHidden = false
                trackerDividerUnderlayView?.isHidden = false
                trackerChromeOverlayView?.isHidden = false
                updatePatternSelector(for: metadata, keepPattern: nil)
                applySongPosition(selectedSongPositionIndex, in: metadata, resetCursor: false, preparePlayback: false)
                renderCurrentPattern(metadata: metadata)
            } else {
                metadataTextView?.activeFieldRange = nil
                metadataTextView?.dividerCharacterIndices = []
                metadataTextView?.dividerTopCharacterIndex = nil
                visibleGridRangesByRow = [:]
                currentViewportState = nil
                currentViewportLayout = nil
                trackerDividerUnderlayView?.isHidden = true
                trackerChromeOverlayView?.viewportState = nil
                trackerChromeOverlayView?.isHidden = true
                patternInfoLabel?.stringValue = ""
                patternInfoLabel?.isHidden = true
                patternHeaderTextView?.string = ""
                patternHeaderTextView?.dividerCharacterIndices = []
                patternSelector?.removeAllItems()
                patternHeaderScrollView?.isHidden = true
                metadataTextView?.string = """
                File: \(url.lastPathComponent)
                Path: \(url.path)

                \(metadata.displayText)
                """
            }
            timingSession?.recordPhase("tracker_ui_refresh", startedAt: trackerRefreshStart)

            let controlPanelStart = timingSession?.beginPhase()
            syncControlPanelView()
            timingSession?.recordPhase("control_panel_sync", startedAt: controlPanelStart)

            finishLoadTimingSession(timingSession, succeeded: true, metadata: timingMetadata, playbackSong: timingPlaybackSong)
            applyDebugLaunchConfigurationIfNeeded()
        } catch {
            finishLoadTimingSession(timingSession, succeeded: false, metadata: timingMetadata, playbackSong: timingPlaybackSong)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Unable to Open Module"
            alert.informativeText = error.localizedDescription
            presentTopLevelDocumentAlert(alert)
        }
    }

    private func resetToBlankTrackerDocument() {
        cancelTimingEdit()
        discardHiddenSongOrderEditorController()
        cancelNoteAuditionForDocumentTransition()
        let document = BlankTrackerDocument.makeDefault()
        resetTrackerPlaybackSession()
        editableDocumentIdentity = UUID()
        loadedModuleIdentity = nil
        blankDocument = document
        loadedMetadata = nil
        songDuration.update(document: document, identity: editableDocumentIdentity)
        editableDocumentEditCoordinator.discardUndoHistory()
        playbackEngine.load(song: nil)
        loadedModuleSelection = .default
        debugAutoplayTimer?.invalidate()
        debugAutoplayTimer = nil
        debugStopTimer?.invalidate()
        debugStopTimer = nil
        displayedPatternEntries = [
            ModuleMetadataLoader.PatternSelectionEntry(
                patternIndex: document.currentPatternIndex,
                isUsed: true,
                rowCount: document.pattern.rowCount
            )
        ]
        invalidReferencedPatternIndices = []
        selectedPatternSelectionIndex = 0
        selectedSongPositionIndex = document.currentPosition
        currentPatternIndex = document.currentPatternIndex
        cursor = PatternCursor(row: 0, channel: 0, field: .note)
        visibleGridRangesByRow = [:]
        currentViewportState = nil
        currentViewportLayout = nil
        isEditModeEnabled = false
        isLoopPlaybackEnabled = false

        patternInfoLabel?.isHidden = true
        patternHeaderScrollView?.isHidden = false
        trackerDividerUnderlayView?.isHidden = false
        trackerChromeOverlayView?.isHidden = false
        patternSelector?.removeAllItems()
        patternSelector?.addItem(withTitle: formattedPatternSelectorTitle(patternIndex: document.currentPatternIndex, rowCount: document.pattern.rowCount))
        patternSelector?.selectItem(at: 0)
        renderCurrentPattern(metadata: document.metadata)
        syncControlPanelView()
    }

    @objc
    private func patternSelectionChanged(_ sender: NSPopUpButton) {
        guard let metadata = displayedMetadata else {
            return
        }
        selectedPatternSelectionIndex = max(0, sender.indexOfSelectedItem)
        guard displayedPatternEntries.indices.contains(selectedPatternSelectionIndex) else {
            return
        }
        let selectedPatternIndex = displayedPatternEntries[selectedPatternSelectionIndex].patternIndex
        if blankDocument != nil, loadedMetadata == nil, !playbackEngine.state.isPlaying {
            if !editableDocumentNavigationCoordinator.selectPatternForViewing(selectedPatternIndex) {
                syncControlPanelView()
            }
            return
        }
        if currentPatternIndex != selectedPatternIndex { cancelPendingTrackerPlayback() }
        currentPatternIndex = selectedPatternIndex
        cursor = PatternCursor(row: 0, channel: 0, field: .note)
        renderCurrentPattern(metadata: metadata)
        syncControlPanelView()
    }

    @objc
    private func instrumentSelectionChanged(_ sender: NSPopUpButton) {
        let selectedInstrument = selectedPopupSlot(sender) ?? sender.indexOfSelectedItem + 1
        _ = selectInstrumentSlot(selectedInstrument)
        restoreTrackerEditorFocus()
    }

    @discardableResult
    private func selectInstrumentSlot(_ selectedInstrument: Int) -> Bool {
        if var document = blankDocument, loadedMetadata == nil,
           document.instrument(forInstrument: selectedInstrument) != nil {
            let previousSelection = document.selection
            document.selectInstrument(selectedInstrument)
            guard document.selection != previousSelection else { return false }
            cancelPreviewForSelectionChange()
            blankDocument = document
            syncControlPanelView()
            return true
        }

        guard let metadata = loadedMetadata,
              metadata.type == "XM",
              metadata.instruments > 0,
              (1...metadata.instruments).contains(selectedInstrument) else { return false }
        let proposedSelection = clampedLoadedModuleSelection(TrackerEditorSelection(
            selectedInstrument: selectedInstrument,
            selectedSample: loadedModuleSelection.selectedSample
        ))
        guard proposedSelection != loadedModuleSelection else { return false }
        cancelPreviewForSelectionChange()
        loadedModuleSelection = proposedSelection
        syncControlPanelView()
        return true
    }

    @discardableResult
    private func selectSampleSlot(_ selectedSample: Int) -> Bool {
        if var document = blankDocument, loadedMetadata == nil,
           document.sampleSlotPresentationRows(forInstrument: document.selection.selectedInstrument)
           .contains(where: { $0.sampleSlot == selectedSample }) {
            let previousSelection = document.selection
            document.selectSample(selectedSample)
            guard document.selection != previousSelection else { return false }
            cancelPreviewForSelectionChange()
            blankDocument = document
            syncControlPanelView()
            return true
        }

        guard loadedMetadata?.type == "XM",
              playbackEngine.song?
              .sampleSlotPresentationRows(forInstrument: loadedModuleSelection.selectedInstrument)
              .contains(where: { $0.sampleSlot == selectedSample }) == true else { return false }
        let proposedSelection = loadedModuleSelection.withSelectedSample(selectedSample)
        guard proposedSelection != loadedModuleSelection else { return false }
        cancelPreviewForSelectionChange()
        loadedModuleSelection = proposedSelection
        syncControlPanelView()
        return true
    }

    private func cancelPreviewForSelectionChange() {
        InstrumentEditorPreviewLifecycle.cancelForSelectionChange(
            cancelOnScreenNote: { [instrumentEditorWindowPresenter] in instrumentEditorWindowPresenter.cancelOnScreenNoteAudition() },
            cancelPreview: { [noteAuditionPreviewer] in noteAuditionPreviewer.cancelPreview() }
        )
        synchronizeEditorPreviewVisuals()
    }

    @objc
    private func currentSongPositionStepperChanged(_ sender: NSStepper) {
        guard let metadata = displayedMetadata else {
            return
        }
        if blankDocument != nil, loadedMetadata == nil, !playbackEngine.state.isPlaying {
            if !editableDocumentNavigationCoordinator.selectOrderPosition(sender.integerValue) {
                syncControlPanelView()
            }
            return
        }
        applySongPosition(sender.integerValue, in: metadata)
        renderCurrentPattern(metadata: metadata)
        syncControlPanelView()
    }

    @objc
    private func editModeToggled(_ sender: Any?) {
        if let button = sender as? NSButton {
            isEditModeEnabled = button.state == .on
        } else {
            isEditModeEnabled.toggle()
        }
        syncControlPanelView()
    }

    private var trackerPlaybackIdentity: UUID? { loadedModuleIdentity ?? editableDocumentIdentity }
    private var isStoppingTrackerPlayback: Bool { trackerStop != nil }

    private var isTrackerPlaybackPreparing: Bool {
        trackerPlayIntent != nil || playbackEngine.isPreparingPlayback
    }

    private var canStartTrackerPlayback: Bool {
        !playbackEngine.state.isPlaying && !isTrackerPlaybackPreparing && !isStoppingTrackerPlayback
    }

    @objc private func playPressed(_ sender: Any?) { startTrackerPlayback(.play) }

    @objc private func playCurrentPatternPressed(_ sender: Any?) { startTrackerPlayback(.currentPattern) }

    @objc private func explicitStartPressed(_ sender: NSMenuItem) {
        guard let command = TrackerStartCommand(rawValue: sender.tag) else { return }
        startTrackerPlayback(command)
    }

    private func startTrackerPlayback(_ command: TrackerStartCommand) {
        guard canStartTrackerPlayback, let identity = trackerPlaybackIdentity else { return }
        let heartbeat = command == .currentPattern ? nil : PlaybackMainThreadHeartbeatProbe.begin()
        let timingSession = beginPlayTimingSession()
        cancelTimingEdit()
        let resolutionStart = timingSession?.beginPhase()
        guard let origin = resolveTrackerPlaybackOrigin(command) else {
            presentUnavailableTrackerStart(command)
            recordPlayHeartbeat(heartbeat, timingSession: timingSession)
            finishPlayTimingSession(timingSession, context: nil)
            return
        }
        let context = origin.context
        timingSession?.recordPhase(
            origin.isolated ? "app_play_current_pattern_context_resolution" : "app_play_start_context_resolution",
            startedAt: resolutionStart, fields: PlaybackTimingTraceFields.playbackStartContext(context)
        )
        let intent = TrackerPlayIntent(command: command, origin: origin,
            snapshotContext: origin.isolated ? currentPlaybackStartContext() ?? context : context, identity: identity,
            contentRevision: loadedMetadata == nil ? editableContentRevision : nil, loopEnabled: isLoopPlaybackEnabled)
        // Own the request before any engine callback can reenter the app. A cold
        // synchronous Loop can run the main loop with isPreparingPlayback false.
        trackerPlayIntent = intent
        pendingTrackerPosition = nil
        syncControlPanelView(reloadInstrumentControls: false)
        prepareEditablePlaybackSnapshotForPlayIfNeeded(intent, timingSession: timingSession)
        if trackerPlayIntent?.id == intent.id { cancelNoteAuditionForDocumentTransition() }
        guard trackerPlayIsCurrent(intent) else {
            finishTrackerPlay(intent, started: false)
            recordPlayHeartbeat(heartbeat, timingSession: timingSession)
            finishPlayTimingSession(timingSession, context: context)
            syncControlPanelView()
            return
        }
        if origin.isolated {
            let enginePlayStart = timingSession?.beginPhase()
            playbackEngine.playCurrentPatternLoop(from: context, timingSession: timingSession)
            finishTrackerPlay(intent, started: playbackEngine.state.isPlaying)
            timingSession?.recordPhase("app_delegate_play_current_pattern_to_playback_engine",
                startedAt: enginePlayStart, fields: [.init("is_playing_after", playbackEngine.state.isPlaying)])
            let controlPanelStart = timingSession?.beginPhase()
            syncControlPanelView()
            timingSession?.recordPhase("control_panel_sync_after_play_current_pattern", startedAt: controlPanelStart)
            finishPlayTimingSession(timingSession, context: context)
        } else {
            requestPreparedPlayback(intent, timingSession: timingSession, heartbeat: heartbeat)
        }
    }

    private func trackerPlayIsCurrent(_ intent: TrackerPlayIntent) -> Bool {
        guard trackerPlayIntent?.id == intent.id, trackerPlaybackIdentity == intent.identity,
              isLoopPlaybackEnabled == intent.loopEnabled else { return false }
        if let revision = intent.contentRevision {
            guard revision == editableContentRevision, preparedEditablePlaybackRevision == revision,
                  preparedEditablePlaybackIdentity == intent.identity else { return false }
        }
        switch intent.command {
        case .play: return currentPlaybackStartContext() == intent.origin.context
        case .currentPattern: return currentPatternLoopStartContext() == intent.origin.context
        default:
            return validatedTrackerOrigin(intent.origin.context, isolated: intent.origin.isolated,
                                          checkingPlaybackSong: true) != nil
        }
    }

    private func finishTrackerPlay(_ intent: TrackerPlayIntent, started: Bool) {
        guard trackerPlayIntent?.id == intent.id else { return }
        let position = pendingTrackerPosition
        pendingTrackerPosition = nil
        trackerPlayIntent = nil
        if started {
            admittedTrackerPlay = (intent, playbackEngine.timingTransportEpoch)
            spaceReplay = .firstStart
            if let position { applyPlaybackPosition(position) }
        }
    }

    private func requestPreparedPlayback(_ intent: TrackerPlayIntent, timingSession: PlaybackTimingTraceSession?,
                                         heartbeat: PlaybackMainThreadHeartbeatProbe?) {
        let context = intent.origin.context
        let requestStart = timingSession?.beginPhase()
        playbackEngine.requestPlay(from: context, loopEnabled: intent.loopEnabled,
            timingSession: timingSession, admissionIsCurrent: { [weak self] in
                self?.trackerPlayIsCurrent(intent) == true
            }, completion: { [weak self] started in
                guard let self else { return }
                self.finishTrackerPlay(intent, started: started)
                let epoch = self.playbackEngine.timingTransportEpoch
                timingSession?.recordMilestone("play_admission", at: DispatchTime.now().uptimeNanoseconds,
                    fields: [.init("started", started)])
                // Keep request-return before total, including an already-ready cache.
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.syncControlPanelView()
                    if started, let timingSession {
                        var observed = false
                        for _ in 0..<100 {
                            guard self.playbackEngine.timingTransportEpoch == epoch,
                                  self.playbackEngine.state.isPlaying else { break }
                            if let output = self.playbackEngine.firstHostOutputObservation(),
                               let requestStart, output.completedUptimeNanoseconds >= requestStart {
                                timingSession.recordMilestone("first_actual_host_output",
                                    at: output.completedUptimeNanoseconds,
                                    fields: [.init("host_generation", output.generation),
                                             .init("runtime_end_frame", output.runtimeEndFrame)])
                                observed = true
                                break
                            }
                            try? await Task.sleep(nanoseconds: 10_000_000)
                        }
                        timingSession.recordPhase("host_output_observation", startedAt: nil,
                            fields: [.init("observed", observed)])
                    }
                    self.recordPlayHeartbeat(heartbeat, timingSession: timingSession)
                    self.finishPlayTimingSession(timingSession, context: context)
                }
            })
        timingSession?.recordPhase("app_delegate_play_request_return", startedAt: requestStart,
            fields: [.init("preparing", playbackEngine.isPreparingPlayback),
                     .init("request_start_uptime_ns", requestStart ?? 0),
                     .init("is_playing_after", playbackEngine.state.isPlaying)])
        syncControlPanelView()
    }

    @objc
    private func stopPressed(_ sender: Any?) {
        guard !isStoppingTrackerPlayback else { return }
        let epoch = playbackEngine.timingTransportEpoch
        let run = playbackEngine.state.isPlaying ? admittedTrackerPlay : nil
        if playbackEngine.state.mode != .stopped {
            spaceReplay = .unavailable("Replay unavailable", help: "No current native Stop row. Choose a start from this menu.")
        }
        trackerStop = (playbackEngine.state.mode != .stopped, nil)
        trackerPlayIntent = nil
        pendingTrackerPosition = nil
        defer {
            trackerStop = nil
            syncControlPanelView()
        }
        cancelNoteAuditionForDocumentTransition()
        guard playbackEngine.timingTransportEpoch == epoch else { return }
        playbackEngine.stop()
        guard let run, run.epoch == epoch, playbackEngine.timingTransportEpoch == epoch + 1,
              playbackEngine.state.mode == .stopped, run.intent.identity == trackerPlaybackIdentity,
              let position = trackerStop?.capture else { return }
        let context = PlaybackStartContext(moduleTitle: run.intent.origin.context.moduleTitle,
            songPosition: position.orderIndex, patternIndex: position.patternIndex, row: position.rowIndex)
        let isolated = run.intent.origin.isolated
        guard let origin = validatedTrackerOrigin(context, isolated: isolated, checkingPlaybackSong: true) else { return }
        if isolated && position.rowIndex != 0 {
            spaceReplay = .unavailable("Isolated replay: 00 only",
                help: "Exact replay at \(trackerOriginDescription(origin, loopEnabled: true)) is unavailable. Choose Play Current Pattern at 00.")
        } else {
            spaceReplay = .captured(origin)
        }
    }

    private func reconcileTrackerPlaybackStop() {
        let position = playbackEngine.currentPosition
        if let trackerStop {
            guard trackerStop.wasActive else { return }
            // This observation already belongs to the quiesced host. An in-range
            // coordinate identifies a row, independent of retired fault records.
            if let follow = playbackEngine.currentPublishedFollowPosition,
               follow.source == .cMixerSampleTime, follow.sampleTimeStatus == "in_range",
               let frame = follow.sampleTimeFrame, frame >= 0, follow.position == position,
               min(follow.position.orderIndex, follow.position.patternIndex, follow.position.rowIndex) >= 0 {
                self.trackerStop?.capture = follow.position
            }
        } else {
            spaceReplay = .firstStart
        }
        admittedTrackerPlay = nil
        if let position { applyStoppedPlaybackPosition(position) } else { syncControlPanelView() }
    }

    private func invalidateReplayAfterPlaybackFailure() {
        resetTrackerPlaybackSession()
        spaceReplay = .unavailable("Replay unavailable", help: "Playback failed. Choose a start to try again.")
        syncControlPanelView()
    }

    private func resetTrackerPlaybackSession() {
        trackerPlayIntent = nil
        pendingTrackerPosition = nil
        admittedTrackerPlay = nil
        trackerStop?.capture = nil
        spaceReplay = .firstStart
    }

    private func discardReplayAfterArrangementEdit() {
        spaceReplay = .unavailable("Arrangement changed", help: "The replay destination was cleared. Choose a start.")
    }

    private func cancelPendingTrackerPlayback() {
        if isTrackerPlaybackPreparing, !playbackEngine.state.isPlaying {
            stopPressed(nil)
        }
    }

    private func handleSpacebarTransportShortcut(isRepeat: Bool) -> Bool {
        guard displayedMetadata?.type == "XM" else { return false }
        if !isRepeat && !isStoppingTrackerPlayback {
            if playbackEngine.state.mode != .stopped || isTrackerPlaybackPreparing {
                stopPressed(nil)
            } else {
                startTrackerPlayback(.space)
            }
        }
        return true
    }

    @objc
    private func loopToggled(_ sender: Any?) {
        cancelPendingTrackerPlayback()
        if let button = sender as? NSButton {
            isLoopPlaybackEnabled = button.state == .on
        } else {
            isLoopPlaybackEnabled.toggle()
        }
        syncControlPanelView()
    }

    @objc
    private func octaveSelectionChanged(_ sender: NSPopUpButton) {
        selectedOctave = max(0, sender.indexOfSelectedItem)
        syncControlPanelView()
        restoreTrackerEditorFocus()
    }

    @objc
    private func debugJumpToNextOrder(_ sender: Any?) {
        debugJumpOrder(delta: 1)
    }

    @objc
    private func debugJumpToPreviousOrder(_ sender: Any?) {
        debugJumpOrder(delta: -1)
    }

    @objc
    private func debugRestartCurrentOrder(_ sender: Any?) {
        debugSeekToOrder(currentPlaybackOrderIndex(), rowIndex: 0)
    }

    private func applyDebugLaunchConfigurationIfNeeded() {
        let configuration = PlaybackDebugLaunchConfiguration.parse()
        debugAutoplayTimer?.invalidate()
        debugAutoplayTimer = nil
        guard configuration.autoplay else {
            if let request = configuration.startRequest {
                playbackEngine.seek(to: request, autoplay: false)
            }
            syncControlPanelView()
            return
        }
        guard let delay = configuration.prePlayDelaySeconds,
              delay > 0 else {
            performDebugAutoplay(configuration)
            return
        }
        debugAutoplayTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else {
                    return
                }
                self.debugAutoplayTimer = nil
                self.performDebugAutoplay(configuration)
            }
        }
        syncControlPanelView()
    }

    private func performDebugAutoplay(_ configuration: PlaybackDebugLaunchConfiguration) {
        let timingSession = beginPlayTimingSession()
        if let request = configuration.startRequest {
            playbackEngine.seek(to: request, autoplay: true, timingSession: timingSession)
        } else {
            let context = measuredPlaybackStartContext(timingSession: timingSession)
            playbackEngine.play(from: context, loopEnabled: isLoopPlaybackEnabled, timingSession: timingSession)
        }
        scheduleDebugStop(after: configuration.stopAfterSeconds, replayAfterStop: configuration.replayAfterStop)
        syncControlPanelView()
        finishPlayTimingSession(timingSession, context: currentPlaybackStartContext())
    }

    private func scheduleDebugStop(after seconds: TimeInterval?, replayAfterStop: Bool = false) {
        debugStopTimer?.invalidate()
        debugStopTimer = nil
        guard let seconds else {
            return
        }
        debugStopTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else {
                    return
                }
                self.playbackEngine.stopFromDebugTimer()
                self.syncControlPanelView()
                if replayAfterStop {
                    self.playDebugReplayAfterStop(stopAfterSeconds: seconds)
                }
            }
        }
    }

    private func playDebugReplayAfterStop(stopAfterSeconds seconds: TimeInterval?) {
        let timingSession = beginPlayTimingSession()
        let context = measuredPlaybackStartContext(timingSession: timingSession)
        playbackEngine.play(from: context, loopEnabled: isLoopPlaybackEnabled, timingSession: timingSession)
        syncControlPanelView()
        finishPlayTimingSession(timingSession, context: context)
        scheduleDebugStop(after: seconds, replayAfterStop: false)
    }

    private func debugJumpOrder(delta: Int) {
        guard let song = playbackEngine.song,
              !song.orders.isEmpty else {
            return
        }
        let proposedOrderIndex = currentPlaybackOrderIndex() + delta
        let clampedOrderIndex = min(max(0, proposedOrderIndex), song.orders.count - 1)
        debugSeekToOrder(clampedOrderIndex, rowIndex: 0)
    }

    private func debugSeekToOrder(_ orderIndex: Int, rowIndex: Int) {
        let shouldAutoplay = playbackEngine.state.isPlaying
        playbackEngine.seek(
            to: PlaybackDebugStartRequest(orderIndex: orderIndex, rowIndex: rowIndex),
            autoplay: shouldAutoplay
        )
        syncControlPanelView()
    }

    private func currentPlaybackOrderIndex() -> Int {
        playbackEngine.currentPosition?.orderIndex ?? selectedSongPositionIndex
    }

    private var interactionMode: TrackerInteractionMode {
        if isEditModeEnabled {
            return .edit
        }
        if playbackEngine.state.isPlaying {
            return .playOnly
        }
        return .navigation
    }

    private func prepareEditablePlaybackSnapshotForPlayIfNeeded(
        _ intent: TrackerPlayIntent, timingSession: PlaybackTimingTraceSession?
    ) {
        guard trackerPlayIntent?.id == intent.id, let revision = intent.contentRevision,
              let document = blankDocument else { return }
        if preparedEditablePlaybackIdentity == intent.identity,
           preparedEditablePlaybackRevision == revision, playbackEngine.song != nil { return }

        let buildStart = timingSession?.beginPhase()
        let song = EditablePlaybackSongBuilder.build(from: document)
        timingSession?.recordPhase(
            "editable_playback_song_builder_build",
            startedAt: buildStart,
            fields: PlaybackTimingTraceFields.playbackSong(song, buildSucceeded: true)
        )

        let loadStart = timingSession?.beginPhase()
        playbackEngine.loadEditableSnapshot(song: song, identity: intent.identity,
            startContext: intent.snapshotContext, loopEnabled: intent.loopEnabled, timingSession: timingSession)
        if trackerPlayIntent?.id == intent.id {
            preparedEditablePlaybackIdentity = intent.identity
            preparedEditablePlaybackRevision = revision
        }
        timingSession?.recordPhase(
            "editable_playback_engine_load_snapshot",
            startedAt: loadStart,
            fields: PlaybackTimingTraceFields.playbackSong(song)
        )
    }

    private func currentPlaybackStartContext() -> PlaybackStartContext? {
        if let blankDocument, loadedMetadata == nil, !playbackEngine.state.isPlaying {
            return TrackerPlaybackStartContextResolver.normalPlayContext(
                editableDocument: blankDocument,
                row: 0
            )
        }
        guard let metadata = displayedMetadata else {
            return nil
        }
        return TrackerPlaybackStartContextResolver.normalPlayContext(
            metadata: metadata,
            selectedSongPositionIndex: selectedSongPositionIndex,
            displayedPatternIndex: currentPatternIndex,
            row: cursor.row
        )
    }

    private func currentPatternLoopStartContext() -> PlaybackStartContext? {
        if let blankDocument, loadedMetadata == nil {
            return TrackerPlaybackStartContextResolver.currentPatternLoopContext(
                editableDocument: blankDocument
            )
        }
        guard let metadata = displayedMetadata else {
            return nil
        }
        return TrackerPlaybackStartContextResolver.currentPatternLoopContext(
            metadata: metadata,
            selectedSongPositionIndex: selectedSongPositionIndex,
            displayedPatternIndex: currentPatternIndex
        )
    }

    private var trackerSelectedOrder: Int { blankDocument?.currentPosition ?? selectedSongPositionIndex }

    private func resolveTrackerPlaybackOrigin(_ command: TrackerStartCommand) -> TrackerPlaybackOrigin? {
        if command == .play {
            return currentPlaybackStartContext().map { .init(context: $0, isolated: false) }
        }
        if command == .currentPattern {
            return currentPatternLoopStartContext().map { .init(context: $0, isolated: true) }
        }
        if command == .space {
            switch spaceReplay {
            case let .captured(origin):
                return validatedTrackerOrigin(origin.context, isolated: origin.isolated, checkingPlaybackSong: false)
            case .unavailable: return nil
            case .firstStart: break
            }
        }
        let order = command == .song ? 0 : trackerSelectedOrder
        guard let metadata = displayedMetadata, metadata.orderTable.indices.contains(order) else { return nil }
        let pattern = metadata.orderTable[order]
        guard command != .cursor || currentPatternIndex == pattern else { return nil }
        let position = PlaybackPosition(orderIndex: order, patternIndex: pattern, rowIndex: command == .cursor ? cursor.row : 0)
        return TrackerPlaybackStartContextResolver.exactContext(metadata: metadata, position: position, isolated: false)
            .map { .init(context: $0, isolated: false) }
    }

    private func validatedTrackerOrigin(
        _ context: PlaybackStartContext, isolated: Bool, checkingPlaybackSong: Bool
    ) -> TrackerPlaybackOrigin? {
        let position = PlaybackPosition(orderIndex: context.songPosition, patternIndex: context.patternIndex, rowIndex: context.row)
        guard let metadata = displayedMetadata,
              let exact = TrackerPlaybackStartContextResolver.exactContext(metadata: metadata, position: position, isolated: isolated)
        else { return nil }
        if checkingPlaybackSong {
            guard let song = playbackEngine.song else { return nil }
            if isolated {
                guard song.patternsByIndex[position.patternIndex]?.rows.indices.contains(position.rowIndex) == true else { return nil }
            } else {
                guard song.position(orderIndex: position.orderIndex, rowIndex: position.rowIndex) == position else { return nil }
            }
        }
        return .init(context: exact, isolated: isolated)
    }

    private func presentUnavailableTrackerStart(_ command: TrackerStartCommand) {
        if command == .space {
            if case .captured = spaceReplay { discardReplayAfterArrangementEdit() }
            syncControlPanelView()
            return
        }
        guard command != .play && command != .currentPattern else { return }
        let alert = NSAlert()
        alert.messageText = command == .cursor ? "Play from Cursor Unavailable" : "Start Unavailable"
        if command == .cursor, let metadata = displayedMetadata, metadata.orderTable.indices.contains(trackerSelectedOrder),
           metadata.orderTable[trackerSelectedOrder] != currentPatternIndex {
            alert.informativeText = String(format: "POS %02ld uses PTN %03ld. Select that pattern or use Play Current Pattern at 00.",
                                           trackerSelectedOrder, metadata.orderTable[trackerSelectedOrder])
        } else {
            alert.informativeText = "Select a playable order and use Restart Selected Order."
        }
        presentTopLevelDocumentAlert(alert)
    }

    private func trackerOriginDescription(_ origin: TrackerPlaybackOrigin, loopEnabled: Bool) -> String {
        let context = origin.context
        let scope = origin.isolated ? "Pattern" : loopEnabled ? "Loop" : "Song"
        return String(format: "%@ %02ld/%03ld/%02lX", scope, context.songPosition, context.patternIndex, context.row)
    }

    private func syncTrackerTransportDestination() {
        guard let panel = controlPanelView else { return }
        let coordinateHelp = "Playback origin. Order / pattern / hexadecimal row."
        let canChooseStart = canStartTrackerPlayback && displayedMetadata?.type == "XM"
        let title: String
        let help: String
        if let intent = trackerPlayIntent {
            title = "Starting " + trackerOriginDescription(intent.origin, loopEnabled: intent.loopEnabled)
            help = coordinateHelp
        } else if playbackEngine.state.isPlaying, let run = admittedTrackerPlay {
            title = "From " + trackerOriginDescription(run.intent.origin, loopEnabled: run.intent.loopEnabled)
            help = coordinateHelp
        } else if case let .unavailable(message, detail) = spaceReplay {
            title = message
            help = detail
        } else if let origin = resolveTrackerPlaybackOrigin(.space) {
            title = "Space " + trackerOriginDescription(origin, loopEnabled: isLoopPlaybackEnabled)
            help = "Space starts here. " + coordinateHelp
        } else {
            title = canChooseStart ? "Choose a start" : "Play options"
            help = "Choose an explicit playback start."
        }
        panel.applyTransportDestination(title, help: help, canChooseStart: canChooseStart)
    }

    private func measuredPlaybackStartContext(timingSession: PlaybackTimingTraceSession?) -> PlaybackStartContext? {
        let start = timingSession?.beginPhase()
        let context = currentPlaybackStartContext()
        timingSession?.recordPhase(
            "app_play_start_context_resolution",
            startedAt: start,
            fields: PlaybackTimingTraceFields.playbackStartContext(context)
        )
        return context
    }

    private func finishLoadTimingSession(
        _ timingSession: PlaybackTimingTraceSession?,
        succeeded: Bool,
        metadata: ParsedModuleMetadata?,
        playbackSong: PlaybackSong?
    ) {
        guard let timingSession else {
            return
        }
        var fields = [PlaybackTimingTraceField("load_succeeded", succeeded)]
        if let metadata {
            fields.append(contentsOf: PlaybackTimingTraceFields.moduleMetadata(metadata))
        }
        fields.append(contentsOf: PlaybackTimingTraceFields.playbackSong(playbackSong))
        timingSession.finish(fields: fields)
    }

    private func beginPlayTimingSession() -> PlaybackTimingTraceSession? {
        let session = playbackTimingRecorder.beginLifecycle("play")
        if let session {
            session.recordPhase("ui_play_handler_entry", startedAt: nil,
                fields: [.init("ui_handler_entry_uptime_ns", session.startUptimeNanoseconds)])
        }
        return session
    }

    private func recordPlayHeartbeat(_ heartbeat: PlaybackMainThreadHeartbeatProbe?,
                                     timingSession: PlaybackTimingTraceSession?) {
        guard let measurement = heartbeat?.finish() else { return }
        timingSession?.recordMeasuredPhase("main_dispatch_delay", elapsedMS: measurement.maximumDispatchDelayMS,
            fields: measurement.fields)
    }

    private func finishPlayTimingSession(_ timingSession: PlaybackTimingTraceSession?, context: PlaybackStartContext?) {
        guard let timingSession else {
            return
        }
        var fields = PlaybackTimingTraceFields.playbackStartContext(context)
        fields.append(contentsOf: PlaybackTimingTraceFields.playbackSong(playbackEngine.song))
        fields.append(PlaybackTimingTraceField("is_playing_after", playbackEngine.state.isPlaying))
        timingSession.finish(fields: fields)
    }

    private func applyPlaybackPosition(_ position: PlaybackPosition) {
        guard let metadata = displayedMetadata,
              metadata.type == "XM",
              metadata.xmPatterns.indices.contains(position.patternIndex) else {
            syncControlPanelView()
            return
        }

        if let blankDocument, loadedMetadata == nil {
            guard case let .transientPresentation(orderPosition, patternIndex)? = EditablePlaybackNavigationPolicy.update(
                document: blankDocument,
                position: position,
                phase: .activeFollow
            ) else {
                syncControlPanelView()
                return
            }
            applyPlaybackPresentation(
                orderPosition: orderPosition,
                patternIndex: patternIndex,
                rowIndex: position.rowIndex,
                metadata: metadata
            )
            return
        }

        applyPlaybackPresentation(
            orderPosition: position.orderIndex,
            patternIndex: position.patternIndex,
            rowIndex: position.rowIndex,
            metadata: metadata
        )
    }

    private func applyStoppedPlaybackPosition(_ position: PlaybackPosition) {
        guard let document = blankDocument, loadedMetadata == nil else {
            applyPlaybackPosition(position)
            return
        }
        guard case let .canonicalDocument(updatedDocument, didChange)? =
            editableDocumentNavigationCoordinator.reconcilePlaybackStop(at: position) else {
            refreshEditableDocumentPresentation(document)
            return
        }

        if !didChange {
            cursor.row = position.rowIndex
            refreshEditableDocumentPresentation(updatedDocument)
        }
    }

    private func applyPlaybackPresentation(
        orderPosition: Int,
        patternIndex: Int,
        rowIndex: Int,
        metadata: ParsedModuleMetadata
    ) {
        selectedSongPositionIndex = clampedSongPosition(orderPosition, songLength: metadata.songLength)
        currentPatternIndex = patternIndex
        if let selectorIndex = displayedPatternEntries.firstIndex(where: { $0.patternIndex == patternIndex }) {
            selectedPatternSelectionIndex = selectorIndex
            patternSelector?.selectItem(at: selectorIndex)
        }
        cursor.row = rowIndex
        renderCurrentPattern(metadata: metadata, restoreEditorFocus: false)
        syncControlPanelView(reloadInstrumentControls: false)
    }

    private func updatePatternSelector(for metadata: ParsedModuleMetadata, keepPattern: Int?) {
        guard let selector = patternSelector else {
            return
        }
        let referencedPatterns = Set(
            metadata.orderTable.filter { $0 >= 0 && $0 < metadata.xmPatterns.count }
        )
        let nonEmptyPatterns = Set(
            metadata.xmPatterns.compactMap { pattern in
                let hasData = pattern.rows.contains { row in
                    row.contains { $0 != .empty }
                }
                return hasData ? pattern.index : nil
            }
        )
        let intersectedUsed = referencedPatterns.intersection(nonEmptyPatterns)
        let effectiveUsedPatterns: Set<Int> = intersectedUsed.isEmpty ? referencedPatterns : intersectedUsed
        let rowCounts = metadata.xmPatterns.map(\.rowCount)
        let selection = ModuleMetadataLoader.buildPatternSelection(
            orderTable: metadata.orderTable,
            patternCount: metadata.xmPatterns.count,
            rowCounts: rowCounts,
            showAllPatterns: false,
            usedPatternIndices: effectiveUsedPatterns
        )
        displayedPatternEntries = selection.entries
        invalidReferencedPatternIndices = selection.invalidReferencedPatterns

        selector.removeAllItems()
        for entry in displayedPatternEntries {
            selector.addItem(withTitle: formattedPatternSelectorTitle(patternIndex: entry.patternIndex, rowCount: entry.rowCount))
        }
        guard !displayedPatternEntries.isEmpty else {
            selector.isEnabled = false
            return
        }

        if let keepPattern, let index = displayedPatternEntries.firstIndex(where: { $0.patternIndex == keepPattern }) {
            selectedPatternSelectionIndex = index
        } else {
            selectedPatternSelectionIndex = 0
        }
        currentPatternIndex = displayedPatternEntries[selectedPatternSelectionIndex].patternIndex
        selector.selectItem(at: selectedPatternSelectionIndex)
        selector.isEnabled = true
    }

    private func updateEditablePatternSelector(for document: BlankTrackerDocument) {
        guard let selector = patternSelector else {
            return
        }
        let projection = EditableMainPatternSelectorProjection(document: document)
        displayedPatternEntries = projection.entries
        invalidReferencedPatternIndices = projection.invalidReferencedPatterns

        selector.removeAllItems()
        for entry in displayedPatternEntries {
            selector.addItem(
                withTitle: formattedPatternSelectorTitle(
                    patternIndex: entry.patternIndex,
                    rowCount: entry.rowCount
                )
            )
        }
        guard !displayedPatternEntries.isEmpty else {
            selector.isEnabled = false
            return
        }

        if let selectedEntryIndex = projection.selectedEntryIndex {
            selectedPatternSelectionIndex = selectedEntryIndex
            selector.selectItem(at: selectedEntryIndex)
        } else {
            selectedPatternSelectionIndex = 0
            selector.select(nil)
        }
        selector.isEnabled = true
    }

    private func applySongPosition(_ proposedPosition: Int, in metadata: ParsedModuleMetadata,
                                   resetCursor: Bool = true, preparePlayback: Bool = true) {
        if preparePlayback { cancelPendingTrackerPlayback() }
        let clampedPosition = clampedSongPosition(proposedPosition, songLength: metadata.songLength)
        selectedSongPositionIndex = clampedPosition
        if let patternIndex = displayedPatternIndex(in: metadata, songPosition: clampedPosition) {
            currentPatternIndex = patternIndex
            if let selectorIndex = displayedPatternEntries.firstIndex(where: { $0.patternIndex == patternIndex }) {
                selectedPatternSelectionIndex = selectorIndex
                patternSelector?.selectItem(at: selectorIndex)
            }
        }
        if resetCursor {
            cursor = PatternCursor(row: 0, channel: 0, field: .note)
        }
        // Initial presentation reset must not replace a known debug-launch origin.
        if preparePlayback {
            playbackEngine.prepare(from: currentPlaybackStartContext(), loopEnabled: isLoopPlaybackEnabled)
        }
    }

    private func displayedPatternIndex(in metadata: ParsedModuleMetadata, songPosition: Int) -> Int? {
        let safeSongLength = min(metadata.songLength, metadata.orderTable.count)
        guard safeSongLength > 0 else { return nil }
        let clampedPosition = min(max(0, songPosition), safeSongLength - 1)
        let patternIndex = metadata.orderTable[clampedPosition]
        guard metadata.xmPattern(index: patternIndex) != nil else {
            return nil
        }
        return patternIndex
    }

    private func selectPatternForDisplay(_ patternIndex: Int, in metadata: ParsedModuleMetadata) -> Bool {
        guard let pattern = metadata.xmPattern(index: patternIndex) else {
            return false
        }

        currentPatternIndex = pattern.index
        if let selectorIndex = displayedPatternEntries.firstIndex(where: { $0.patternIndex == pattern.index }) {
            selectedPatternSelectionIndex = selectorIndex
            patternSelector?.selectItem(at: selectorIndex)
            return true
        }

        let entry = ModuleMetadataLoader.PatternSelectionEntry(
            patternIndex: pattern.index,
            isUsed: false,
            rowCount: pattern.rowCount
        )
        let insertionIndex = displayedPatternEntries.firstIndex { $0.patternIndex > pattern.index }
            ?? displayedPatternEntries.endIndex
        displayedPatternEntries.insert(entry, at: insertionIndex)
        selectedPatternSelectionIndex = insertionIndex

        if let patternSelector {
            patternSelector.insertItem(
                withTitle: formattedPatternSelectorTitle(patternIndex: pattern.index, rowCount: pattern.rowCount),
                at: insertionIndex
            )
            patternSelector.selectItem(at: insertionIndex)
            patternSelector.isEnabled = true
        }
        return true
    }

    private func formattedPatternSelectorTitle(patternIndex: Int, rowCount: Int) -> String {
        ControlPanelDisplayState.patternDisplayTitle(patternIndex: patternIndex)
    }

    private func clampedSongPosition(_ proposedPosition: Int, songLength: Int) -> Int {
        guard songLength > 0 else { return 0 }
        return min(max(0, proposedPosition), songLength - 1)
    }

    private func renderCurrentPattern(
        metadata: ParsedModuleMetadata,
        isViewportResizeRerender: Bool = false,
        restoreEditorFocus: Bool = true
    ) {
        guard let pattern = metadata.xmPattern(index: currentPatternIndex) else {
            return
        }
        if pattern.rowCount == 0 {
            metadataTextView?.string = "Pattern \(pattern.index) is empty."
            return
        }

        cursor.clamp(rowCount: pattern.rowCount, channelCount: pattern.channels)
        discardStaleTrackerFieldEntry()
        patternInfoLabel?.stringValue = ""
        patternInfoLabel?.isHidden = true
        let channelHeader = ModuleMetadataLoader.renderXMChannelHeader(channels: pattern.channels)
        let metrics = viewportMetrics()
        let viewportState = PatternViewportState(currentRow: cursor.row, rowCount: pattern.rowCount, metrics: metrics)
        let viewportLayout = PatternViewportTextLayout(pattern: pattern, state: viewportState)
        currentViewportState = viewportState
        currentViewportLayout = viewportLayout
        visibleGridRangesByRow = viewportLayout.gridRangesByRow

        updatePatternHeader(channelHeader, channels: pattern.channels)
        updatePatternDividerIndices(channels: pattern.channels, layout: viewportLayout)

        let attributed = NSMutableAttributedString(string: viewportLayout.renderedText)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byClipping
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: TrackerThemeFonts.trackerBody,
            .ligature: 0,
            .paragraphStyle: paragraphStyle,
            .foregroundColor: theme.text
        ]
        attributed.addAttributes(baseAttributes, range: NSRange(location: 0, length: attributed.length))
        applyBeatAccentStyling(attributed, layout: viewportLayout)
        if let range = viewportLayout.fullRangesByRow[cursor.row] {
            attributed.addAttribute(.backgroundColor, value: theme.rowHighlight, range: range)
        }
        metadataTextView?.textStorage?.setAttributedString(attributed)
        updateActiveFieldRange()
        updateMetadataTextViewDocumentSize(renderedRowCount: viewportState.visibleRowCount)
        syncTrackerViewport()
        if restoreEditorFocus, let textView = metadataTextView {
            mainWindow?.makeFirstResponder(textView)
        }
        if TrackerViewportResizeBehavior.shouldRevealCursorHorizontally(
            isViewportResizeRerender: isViewportResizeRerender
        ) {
            scrollCursorFieldHorizontallyIntoView(offset: 0)
        }
        refreshTrackerChromeOverlay()
    }

    private func handlePatternNavigation(_ command: PatternNavigationCommand) {
        metadataTextView?.cancelFieldEntry()
        guard let metadata = displayedMetadata,
              let pattern = metadata.xmPattern(index: currentPatternIndex) else {
            return
        }

        let oldRow = cursor.row
        cursor.move(command, rowCount: pattern.rowCount, channelCount: pattern.channels)
        if cursor.row != oldRow { cancelPendingTrackerPlayback() }
        renderCurrentPattern(metadata: metadata)
    }

    private func currentEditableTrackerEditTarget() -> EditableTrackerEditTarget? {
        guard isEditModeEnabled, !isTrackerPlaybackPreparing, !isStoppingTrackerPlayback,
              loadedMetadata == nil, let blankDocument,
              let version = currentEditableDocumentEditVersion,
              !hasConflictingDocumentPresentation else { return nil }
        let loopEpoch: UInt64?
        if isStoppedForDocumentEdits {
            guard blankDocument.currentPatternIndex == currentPatternIndex else { return nil }
            loopEpoch = nil
        } else {
            guard playbackEngine.editableLoopPatternIndex(for: version.identity) == currentPatternIndex else { return nil }
            loopEpoch = playbackEngine.timingTransportEpoch
        }
        return EditableTrackerEditTarget(version: version, patternIndex: currentPatternIndex,
                                         cursor: cursor, octave: selectedOctave, liveLoopEpoch: loopEpoch)
    }

    private func handlePatternEditInput(_ input: PatternEditInput) -> Bool {
        let sourceContext = currentEditorNoteAuditionSourceContext()
        let route = EditorNoteAuditionInputPolicy.route(
            input: noteAuditionInputKind(for: input),
            editModeEnabled: isEditModeEnabled,
            sourceContext: sourceContext,
            isNoteField: cursor.field == .note
        )
        let target = route.shouldMutatePattern ? currentEditableTrackerEditTarget() : nil
        let previewOutcome = route.shouldAttemptPreview
            ? attemptEditorNoteAuditionPreview(for: input, sourceContext: sourceContext)
            : .skipped(.missingRequest)

        guard let target else {
            return route.shouldConsumeNonMutatingInput(previewOutcome: previewOutcome)
        }
        if input == .clearField { metadataTextView?.cancelFieldEntry() }
        return applyPatternEdit(.key(input), at: target)
    }

    private func handlePatternFieldKey(_ character: Character, isRepeat: Bool) -> Bool {
        guard let textView = metadataTextView, let target = currentEditableTrackerEditTarget(),
              target.cursor.field != .note else { return false }

        if target.cursor.field == .effectType {
            guard let command = PatternEditEngine.effectCommand(from: character) else { return false }
            if isRepeat { return true }
            guard applyPatternEdit(.fieldByte(command), at: target) else { return false }
            // A changed command installs a new revision before advancing to the parameter.
            if let nextTarget = currentEditableTrackerEditTarget(),
               nextTarget.version.identity == target.version.identity,
               nextTarget.patternIndex == target.patternIndex,
               nextTarget.liveLoopEpoch == target.liveLoopEpoch,
               nextTarget.octave == target.octave,
               nextTarget.cursor == PatternCursor(row: target.cursor.row, channel: target.cursor.channel, field: .effectParam) {
                textView.effectCompletionTarget = nextTarget
            }
            return true
        }

        guard let nibble = PatternEditEngine.hexNibble(from: character) else { return false }
        if isRepeat { return true }
        guard let pending = textView.pendingFieldEntry else {
            if textView.effectCompletionTarget != target { textView.effectCompletionTarget = nil }
            textView.pendingFieldEntry = PendingTrackerFieldEntry(target: target, highNibble: nibble)
            return true
        }
        let completesEffectEntry = textView.effectCompletionTarget == target
        textView.cancelFieldEntry()
        guard pending.target == target else { return false }
        return applyPatternEdit(.fieldByte((pending.highNibble << 4) | nibble, completesEffectEntry: completesEffectEntry), at: target)
    }

    private func discardStaleTrackerFieldEntry() {
        if let textView = metadataTextView,
           let entryTarget = textView.pendingFieldEntry?.target ?? textView.effectCompletionTarget,
           entryTarget != currentEditableTrackerEditTarget() {
            textView.cancelFieldEntry()
        }
    }

    private func applyPatternEdit(_ edit: EditableTrackerCellEdit, at target: EditableTrackerEditTarget) -> Bool {
        switch editableDocumentEditCoordinator.applyEdit(edit, at: target, editStep: trackerEditStep) {
        case .committed:
            return true
        case let .unchanged(nextCursor):
            cursor = nextCursor
            if let metadata = displayedMetadata { renderCurrentPattern(metadata: metadata) }
            return true
        case .rejected:
            return false
        }
    }

    private func handlePatternNoteKeyRelease(_ token: EditorNoteAuditionPreviewToken) -> Bool {
        let didStopPreview = noteAuditionPreviewer.stopPreview(for: token)
        return EditorNoteAuditionInputPolicy.shouldConsumeNoteKeyRelease(
            didStopPreview: didStopPreview,
            editModeEnabled: isEditModeEnabled,
            isNoteField: cursor.field == .note
        )
    }

    private func handleInstrumentEditorNoteAuditionKeyDown(_ character: Character, isRepeat: Bool) -> Bool {
        let sourceContext = currentEditorNoteAuditionSourceContext()
        let route = EditorNoteAuditionInputPolicy.route(
            input: .noteKey(isRepeat: isRepeat),
            editModeEnabled: false,
            sourceContext: sourceContext,
            isNoteField: true
        )
        let previewOutcome = route.shouldAttemptPreview
            ? attemptEditorNoteAuditionPreview(
                for: .noteKey(character, isRepeat: isRepeat),
                sourceContext: sourceContext,
                resolvesInstrumentKeymap: true
            )
            : .skipped(.missingRequest)
        synchronizeEditorPreviewVisuals()
        return route.shouldConsumeNonMutatingInput(previewOutcome: previewOutcome)
    }

    private func handleInstrumentEditorNoteAuditionKeyUp(_ character: Character) -> Bool {
        guard let keyIdentity = EditorNoteAuditionKeyIdentity(trackerKey: character) else {
            return false
        }
        let stopped = noteAuditionPreviewer.stopPreview(for: keyIdentity)
        synchronizeEditorPreviewVisuals()
        return stopped
    }

    private func handleInstrumentEditorOnScreenNotePress(_ noteValue: UInt8) -> Bool {
        let selection = currentEditorSelection()
        guard let request = InstrumentEditorAuditionRequestFactory.request(
            noteValue: noteValue,
            selection: selection,
            sourceContext: currentEditorNoteAuditionSourceContext(),
            channelIndex: cursor.channel,
            rowIndex: cursor.row
        ) else {
            return false
        }
        let availability: EditorNoteAuditionAvailability
        if loadedMetadata != nil {
            availability = EditorNoteAuditionAvailabilityResolver.availability(
                for: request,
                loadedPlaybackSong: playbackEngine.song
            )
        } else if let document = blankDocument {
            availability = document.noteAuditionAvailability(for: request)
        } else {
            availability = .unavailable(.blankDocumentMissingInstrumentSamplePayload)
        }
        let outcome = noteAuditionPreviewer.preview(
            request: request,
            availability: availability,
            keyIdentity: .instrumentEditorKeyboard
        )
        synchronizeEditorPreviewVisuals()
        return outcome.didAttemptPreview
    }

    private func handleInstrumentEditorOnScreenNoteRelease(_ noteValue: UInt8) -> Bool {
        guard let token = noteAuditionPreviewer.activePreviewToken,
              token.keyIdentity == .instrumentEditorKeyboard,
              token.noteValue == noteValue else {
            return false
        }
        let stopped = noteAuditionPreviewer.stopPreview(for: token)
        synchronizeEditorPreviewVisuals()
        return stopped
    }

    private func noteAuditionInputKind(for input: PatternEditInput) -> EditorNoteAuditionInputKind {
        switch input {
        case let .noteKey(_, isRepeat):
            return .noteKey(isRepeat: isRepeat)
        case .keyOff:
            return .keyOff
        case .repeatedKeyOff:
            return .repeatedKeyOff
        case .clearField:
            return .clearField
        case .repeatedClearField:
            return .repeatedClearField
        case .hexDigit:
            return .other
        }
    }

    private func currentEditorNoteAuditionSourceContext() -> EditorNoteAuditionSourceContext {
        loadedMetadata != nil
            ? .loadedModule(patternIndex: currentPatternIndex)
            : blankDocument?.noteAuditionSourceContext ?? .blankDocument
    }

    private func attemptEditorNoteAuditionPreview(
        for input: PatternEditInput,
        sourceContext: EditorNoteAuditionSourceContext,
        resolvesInstrumentKeymap: Bool = false
    ) -> EditorNoteAuditionPreviewOutcome {
        guard case let .noteKey(character, isRepeat) = input else {
            return noteAuditionPreviewer.preview(
                request: nil,
                availability: .unavailable(.selectedInstrumentSampleNotPlayable)
            )
        }
        let selection = currentEditorSelection()
        let request: EditorNoteAuditionRequest?
        if resolvesInstrumentKeymap {
            request = InstrumentEditorAuditionRequestFactory.request(
                trackerKey: character,
                selectedOctave: selectedOctave,
                selection: selection,
                sourceContext: sourceContext,
                channelIndex: cursor.channel,
                rowIndex: cursor.row,
                isRepeatedKeyDown: isRepeat
            )
        } else {
            request = PatternNoteAuditionRequestFactory.request(
                trackerKey: character,
                selectedOctave: selectedOctave,
                selection: selection,
                sourceContext: sourceContext,
                channelIndex: cursor.channel,
                rowIndex: cursor.row,
                isRepeatedKeyDown: isRepeat
            )
        }
        let keyIdentity = EditorNoteAuditionKeyIdentity(trackerKey: character)
        let availability: EditorNoteAuditionAvailability
        if loadedMetadata != nil {
            availability = request.map {
                EditorNoteAuditionAvailabilityResolver.availability(
                    for: $0,
                    loadedPlaybackSong: playbackEngine.song
                )
            } ?? .unavailable(.selectedInstrumentSampleNotPlayable)
        } else if let document = blankDocument {
            availability = request.map(document.noteAuditionAvailability(for:))
                ?? .unavailable(.selectedInstrumentSampleNotPlayable)
        } else {
            availability = .unavailable(.blankDocumentMissingInstrumentSamplePayload)
        }
        return noteAuditionPreviewer.preview(
            request: request,
            availability: availability,
            keyIdentity: keyIdentity
        )
    }

    private func handlePatternWheel(deltaY: CGFloat) {
        guard let metadata = displayedMetadata,
              metadata.xmPattern(index: currentPatternIndex) != nil else {
            return
        }

        let command: PatternNavigationCommand = deltaY < 0 ? .down : .up
        handlePatternNavigation(command)
    }

    private func scrollCursorFieldHorizontallyIntoView(offset: Int) {
        guard let rowRange = visibleGridRangesByRow[cursor.row],
              let textView = metadataTextView,
              let scrollView = gridScrollView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }
        let clampedChannel = max(0, cursor.channel)
        let channelOffset = clampedChannel * (ModuleMetadataLoader.xmRenderedCellWidth + ModuleMetadataLoader.xmRenderedCellSeparatorWidth)
        let fieldOffset = cursor.field.textOffset
        let fieldLength = cursor.field.textLength
        let maxLocation = rowRange.location + max(0, rowRange.length - 1)
        let targetLocation = min(maxLocation, rowRange.location + channelOffset + fieldOffset)
        let range = NSRange(location: targetLocation + offset, length: max(1, fieldLength))
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphRange.length > 0 else {
            return
        }
        var cursorRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        cursorRect.origin.x += textView.textContainerOrigin.x
        cursorRect.origin.y += textView.textContainerOrigin.y
        let visibleRect = scrollView.contentView.bounds
        let horizontalMargin = PatternCursorOutlineGeometry.scrollMargin.width
        let targetMinX = cursorRect.minX - horizontalMargin
        let targetMaxX = cursorRect.maxX + horizontalMargin
        let leftObstructionWidth = trackerChromeOverlayView?.dividerX ?? 0
        var targetOrigin = visibleRect.origin
        let visibleMinX = visibleRect.minX + leftObstructionWidth
        if targetMinX < visibleMinX {
            targetOrigin.x = max(0, targetMinX - leftObstructionWidth)
        } else if targetMaxX > visibleRect.maxX {
            let maxOriginX = max(0, textView.frame.width - visibleRect.width)
            targetOrigin.x = min(maxOriginX, targetMaxX - visibleRect.width)
        }
        scrollView.contentView.scroll(to: targetOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        syncStickyPanesToGrid()
    }

    private func updateActiveFieldRange() {
        guard let rowRange = visibleGridRangesByRow[cursor.row],
              let textView = metadataTextView else {
            return
        }

        let channelOffset = cursor.channel * (ModuleMetadataLoader.xmRenderedCellWidth + ModuleMetadataLoader.xmRenderedCellSeparatorWidth)
        let fieldOffset = cursor.field.textOffset
        let location = rowRange.location + channelOffset + fieldOffset
        let maxLocation = rowRange.location + max(0, rowRange.length - 1)
        let clampedLocation = min(location, maxLocation)
        textView.activeFieldRange = NSRange(location: clampedLocation, length: max(1, cursor.field.textLength))
    }

    private func updateMetadataTextViewDocumentSize(renderedRowCount: Int) {
        guard let textView = metadataTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer).integral
        let inset = textView.textContainerInset
        let contentWidth = usedRect.width + inset.width * 2 + 2 + PatternViewportMetrics.trailingContentPadding
        let viewport = textView.enclosingScrollView?.contentView.bounds.size ?? .zero
        let metrics = viewportMetrics()
        let contentHeight = metrics.contentHeight(forRenderedRowCount: renderedRowCount, insetHeight: inset.height)

        let targetSize = NSSize(
            width: max(viewport.width, contentWidth),
            height: max(viewport.height, contentHeight)
        )
        textView.setFrameSize(targetSize)
    }

    private func viewportMetrics() -> PatternViewportMetrics {
        PatternViewportMetrics(
            rowHeight: Self.patternGridRowHeight,
            viewportHeight: gridScrollView?.contentView.bounds.height ?? 0
        )
    }

    private func syncTrackerViewport() {
        guard let scrollView = gridScrollView,
              let documentView = scrollView.documentView else { return }
        let currentOrigin = scrollView.contentView.bounds.origin
        let preferredOriginX = pendingHorizontalViewportOrigin ?? currentOrigin.x
        let clampedOriginX = TrackerViewportScrollGeometry.clampedHorizontalOrigin(
            preferredOriginX: preferredOriginX,
            contentWidth: documentView.frame.width,
            viewportWidth: scrollView.contentView.bounds.width
        )
        pendingHorizontalViewportOrigin = nil
        scrollView.contentView.scroll(to: NSPoint(x: clampedOriginX, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        syncStickyPanesToGrid()
    }

    private func syncStickyPanesToGrid() {
        guard let gridClipView = gridScrollView?.contentView else { return }
        let origin = gridClipView.bounds.origin
        let isLiveResize = isLiveResizingTrackerViewport || (mainWindow?.inLiveResize ?? false)
        if TrackerViewportResizeBehavior.shouldCaptureStableHorizontalOrigin(isLiveResize: isLiveResize) {
            lastStableGridHorizontalOrigin = origin.x
        }
        if let patternHeaderScrollView {
            patternHeaderScrollView.contentView.scroll(to: NSPoint(x: origin.x, y: 0))
            patternHeaderScrollView.reflectScrolledClipView(patternHeaderScrollView.contentView)
        }
        refreshTrackerChromeOverlay()
        trackerChromeOverlayView?.needsDisplay = true
    }

    private func updatePatternDividerIndices(channels: Int, layout: PatternViewportTextLayout) {
        guard let textView = metadataTextView,
              channels > 0,
              let firstVisibleRowRange = layout.slotGridRanges.first else {
            metadataTextView?.dividerCharacterIndices = []
            metadataTextView?.dividerTopCharacterIndex = nil
            return
        }

        let rowStart = firstVisibleRowRange.location
        let separatorMidOffset = ModuleMetadataLoader.xmRenderedCellSeparatorWidth / 2
        var indices = [Int]()
        indices.reserveCapacity(max(0, channels - 1))

        for divider in 1..<channels {
            let separatorStart = rowStart + (divider * ModuleMetadataLoader.xmRenderedCellWidth) +
                ((divider - 1) * ModuleMetadataLoader.xmRenderedCellSeparatorWidth)
            indices.append(separatorStart + separatorMidOffset)
        }
        textView.dividerCharacterIndices = indices
        textView.dividerTopCharacterIndex = nil
    }

    private func updatePatternHeader(_ headerText: String, channels: Int) {
        guard let headerTextView = patternHeaderTextView else {
            return
        }
        let headerPrefixLength = PatternViewportTextLayout.rowNumberPrefixLength
        let headerLeadingPadding = String(repeating: " ", count: PatternViewportTextLayout.leadingChannelPaddingLength)
        let attributed = NSMutableAttributedString(
            string: String(repeating: " ", count: headerPrefixLength) + headerLeadingPadding + headerText
        )
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byClipping
        attributed.addAttributes(
            [
                .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold),
                .ligature: 0,
                .paragraphStyle: paragraphStyle,
                .foregroundColor: theme.accent
            ],
            range: NSRange(location: 0, length: attributed.length)
        )
        headerTextView.textStorage?.setAttributedString(attributed)
        let viewportWidth = patternHeaderScrollView?.contentView.bounds.width ?? 0
        headerTextView.setFrameSize(NSSize(width: max(viewportWidth, attributed.size().width + 16), height: 24))
        let separatorMidOffset = ModuleMetadataLoader.xmRenderedCellSeparatorWidth / 2
        var indices = [Int]()
        indices.reserveCapacity(max(0, channels - 1))
        for divider in 1..<channels {
            let separatorStart = headerPrefixLength + PatternViewportTextLayout.leadingChannelPaddingLength +
                (divider * ModuleMetadataLoader.xmRenderedCellWidth) +
                ((divider - 1) * ModuleMetadataLoader.xmRenderedCellSeparatorWidth)
            indices.append(separatorStart + separatorMidOffset)
        }
        headerTextView.dividerCharacterIndices = indices
        headerTextView.dividerTopCharacterIndex = nil
    }

    private func applyBeatAccentStyling(_ attributed: NSMutableAttributedString, layout: PatternViewportTextLayout) {
        let interval = PatternGridPreferences.beatAccentInterval
        guard interval > 0 else { return }

        for rowIndex in layout.slotRows.compactMap({ $0 }) where rowIndex % interval == 0 {
            guard let rowRange = layout.fullRangesByRow[rowIndex] else { continue }
            guard rowRange.location + rowRange.length <= attributed.length else {
                continue
            }
            attributed.addAttribute(.backgroundColor, value: theme.beatAccent, range: rowRange)
            attributed.addAttribute(.foregroundColor, value: theme.text, range: rowRange)
        }
    }

    @objc
    private func gridClipViewGeometryDidChange(_ notification: Notification) {
        guard !isSyncingScroll,
              let clipView = notification.object as? NSClipView,
              clipView === gridScrollView?.contentView else {
            return
        }
        isSyncingScroll = true
        defer { isSyncingScroll = false }
        let viewportSize = clipView.bounds.size
        if viewportSize != lastGridViewportSize,
           let metadata = displayedMetadata,
           metadata.xmPattern(index: currentPatternIndex) != nil {
            pendingHorizontalViewportOrigin = liveResizeHorizontalOrigin ?? lastStableGridHorizontalOrigin
            lastGridViewportSize = viewportSize
            renderCurrentPattern(metadata: metadata, isViewportResizeRerender: true)
            return
        }
        syncStickyPanesToGrid()
    }

    private func trackerWindowWillStartLiveResize() {
        guard let scrollView = gridScrollView else { return }
        isLiveResizingTrackerViewport = true
        liveResizeHorizontalOrigin = scrollView.contentView.bounds.origin.x
        pendingHorizontalViewportOrigin = liveResizeHorizontalOrigin
    }

    private func trackerWindowDidEndLiveResize() {
        isLiveResizingTrackerViewport = false
        if let scrollView = gridScrollView {
            lastGridViewportSize = scrollView.contentView.bounds.size
            lastStableGridHorizontalOrigin = scrollView.contentView.bounds.origin.x
        }
        liveResizeHorizontalOrigin = nil
    }

    private func updateTrackerChromeOverlay(layout: PatternViewportTextLayout, viewportState: PatternViewportState) {
        guard let trackerChromeOverlayView,
              let textView = metadataTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let firstGridRange = layout.slotGridRanges.first else {
            return
        }

        layoutManager.ensureLayout(for: textContainer)
        textView.layoutSubtreeIfNeeded()
        let gridGlyphRange = layoutManager.glyphRange(forCharacterRange: firstGridRange, actualCharacterRange: nil)
        let firstGridGlyphIndex = gridGlyphRange.location
        let firstGridGlyphLocation = layoutManager.location(forGlyphAt: firstGridGlyphIndex)
        let leadingChannelPaddingWidth = NSString(
            string: String(repeating: " ", count: PatternViewportTextLayout.leadingChannelPaddingLength)
        ).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]).width
        let gutterBoundaryX = floor(textView.textContainerOrigin.x + firstGridGlyphLocation.x - leadingChannelPaddingWidth)
        let rowNumberWidth = NSString(string: "00").size(
            withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]
        ).width
        let visibleDividerX = TrackerPinnedGutterGeometry.visibleWidth(for: gutterBoundaryX, rowNumberWidth: rowNumberWidth)

        trackerChromeOverlayView.viewportState = viewportState
        trackerChromeOverlayView.currentRow = cursor.row
        trackerChromeOverlayView.gutterWidth = visibleDividerX
        trackerChromeOverlayView.dividerX = gutterBoundaryX
        trackerDividerUnderlayView?.gutterWidth = visibleDividerX
        trackerDividerUnderlayView?.dividerX = gutterBoundaryX
        trackerChromeOverlayView.beatInterval = PatternGridPreferences.beatAccentInterval
        trackerChromeOverlayView.bodyRowEntries = layout.slotRows.enumerated().compactMap { slotIndex, rowIndex in
            let characterRange = layout.slotFullRanges[slotIndex]
            let glyphRange = layoutManager.glyphRange(forCharacterRange: characterRange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return nil }

            var lineRect = layoutManager.lineFragmentUsedRect(
                forGlyphAt: glyphRange.location,
                effectiveRange: nil,
                withoutAdditionalLayout: true
            )
            lineRect.origin.x += textView.textContainerOrigin.x
            lineRect.origin.y += textView.textContainerOrigin.y
            return TrackerChromeOverlayView.RowEntry(rowIndex: rowIndex, rect: lineRect)
        }
        trackerChromeOverlayView.isHidden = false
        trackerChromeOverlayView.needsDisplay = true
    }

    private func refreshTrackerChromeOverlay() {
        guard let layout = currentViewportLayout,
              let viewportState = currentViewportState else {
            return
        }
        updateTrackerChromeOverlay(layout: layout, viewportState: viewportState)
    }

    private func syncControlPanelView(reloadInstrumentControls shouldReloadInstrumentControls: Bool = true) {
        discardStaleTrackerFieldEntry()
        if playbackEngine.state.isPlaying {
            clearSongDataCoordinator.invalidateActiveConfirmationForPlaybackStart()
        }
        defer {
            refreshSongOrderEditor()
            instrumentEditorWindowPresenter.refresh(displayState: currentInstrumentEditorDisplayState())
            sampleEditorWindowPresenter.refresh(displayState: currentSampleEditorDisplayState())
        }

        var content: ControlPanelContent
        if let blankDocument {
            if shouldReloadInstrumentControls {
                reloadInstrumentControls(for: blankDocument)
            }
            content = ControlPanelDisplayState.blankDocumentContent(
                for: blankDocument,
                selectedSongPositionIndex: selectedSongPositionIndex,
                selectedOctave: selectedOctave,
                isLoopEnabled: isLoopPlaybackEnabled,
                isEditModeEnabled: isEditModeEnabled,
                isPlaybackActive: playbackEngine.state.isPlaying
            )
            content.songTime = ControlPanelDisplayState.songTimeDisplay(durationSeconds: songDuration.durationSeconds)
        } else if let metadata = loadedMetadata {
            if shouldReloadInstrumentControls {
                reloadInstrumentControls(for: metadata, selection: loadedModuleSelection)
            }
            let selectedInstrument = playbackEngine.song?.instrument(forInstrument: loadedModuleSelection.selectedInstrument)
            content = ControlPanelDisplayState.loadedModuleContent(
                metadata: metadata,
                selection: loadedModuleSelection,
                selectedSongPositionIndex: selectedSongPositionIndex,
                currentPatternIndex: currentPatternIndex,
                selectedOctave: selectedOctave,
                isLoopEnabled: isLoopPlaybackEnabled,
                isEditModeEnabled: isEditModeEnabled,
                isPlaybackActive: playbackEngine.state.isPlaying,
                songTime: ControlPanelDisplayState.songTimeDisplay(
                    durationSeconds: songDuration.durationSeconds
                ),
                selectedInstrumentName: selectedInstrument?.name
            )
        } else {
            if shouldReloadInstrumentControls {
                reloadInstrumentControls(for: nil, selection: .default)
            }
            content = ControlPanelContent()
        }
        content.isPlaybackPreparing = isTrackerPlaybackPreparing
        content.songTimeTooltip = songDuration.tooltip
        content.timing = timingPresentation(initial: content.timing.initial)
        controlPanelView?.apply(content)
        if isStoppingTrackerPlayback { controlPanelView?.playButton.isEnabled = false }
        syncTrackerTransportDestination()
    }

    private func syncTimingControls(endingEdit: NSTextField? = nil) {
        let initial = blankDocument?.initialTiming ?? loadedMetadata?.initialPlaybackTiming ?? .xmDefault
        controlPanelView?.applyTiming(timingPresentation(initial: initial), endingEdit: endingEdit)
    }

    private func timingPresentation(initial: PlaybackTiming) -> ControlPanelTimingContent {
        let version = timingEditVersion
        if let timingEdit, timingEdit.version != version { cancelTimingEdit() }
        return .init(initial: initial, effective: playbackEngine.observedPlaybackTiming, isEditable: version != nil)
    }

    private func restoreTrackerEditorFocus() {
        guard let metadataTextView else {
            return
        }
        mainWindow?.makeFirstResponder(metadataTextView)
    }

    private func reloadInstrumentControls(for metadata: ParsedModuleMetadata?, selection: TrackerEditorSelection) {
        controlPanelView?.reloadInstruments(
            palette: metadata?.type == "XM" ? playbackEngine.song?.instrumentsByIndex ?? [:] : [:],
            selection: selection
        )
    }

    private func reloadInstrumentControls(for document: BlankTrackerDocument) {
        controlPanelView?.reloadInstruments(palette: document.instrumentPalette, selection: document.selection)
    }

    private func currentEditorSelection() -> TrackerEditorSelection {
        if loadedMetadata != nil {
            return loadedModuleSelection
        }
        return blankDocument?.selection ?? .default
    }

    private func loadedModuleCanClearSongData() -> Bool {
        guard blankDocument == nil,
              loadedMetadata != nil,
              let song = playbackEngine.song else {
            return false
        }
        return BlankTrackerDocument.canMakeEditableCopyClearingSongData(
            instrumentPalette: song.instrumentsByIndex
        )
    }

    private func clampedLoadedModuleSelection(
        _ selection: TrackerEditorSelection,
        song: PlaybackSong? = nil
    ) -> TrackerEditorSelection {
        let playbackSong = song ?? playbackEngine.song
        let sampleSlots = playbackSong?
            .sampleSlotPresentationRows(forInstrument: selection.selectedInstrument)
            .map(\.sampleSlot) ?? []
        return selection.clampedToAvailableSampleSlots(sampleSlots)
    }

    private func selectedPopupSlot(_ sender: NSPopUpButton) -> Int? {
        sender.selectedItem?.representedObject as? Int
    }

}

@MainActor
private final class AudioExportProgressSheet: NSObject {
    private let panel: NSPanel
    private let statusLabel: NSTextField
    private let progressIndicator: NSProgressIndicator
    private let cancelButton: NSButton
    private let cancellationHandler: () -> Void
    private weak var sheetParent: NSWindow?
    private var isCancelling = false

    init(title: String, cancellationHandler: @escaping () -> Void) {
        self.cancellationHandler = cancellationHandler
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 124),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        self.panel = panel
        let statusLabel = NSTextField(labelWithString: "Preparing render...")
        self.statusLabel = statusLabel
        let progressIndicator = NSProgressIndicator()
        self.progressIndicator = progressIndicator
        let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
        self.cancelButton = cancelButton
        super.init()

        panel.title = title
        panel.isReleasedWhenClosed = false

        statusLabel.lineBreakMode = .byTruncatingTail

        progressIndicator.isIndeterminate = true
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.doubleValue = 0
        progressIndicator.controlSize = .regular
        progressIndicator.startAnimation(nil)

        cancelButton.keyEquivalent = "\u{1b}"
        let buttonRow = NSView()
        buttonRow.addSubview(cancelButton)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cancelButton.centerXAnchor.constraint(equalTo: buttonRow.centerXAnchor),
            cancelButton.topAnchor.constraint(equalTo: buttonRow.topAnchor),
            cancelButton.bottomAnchor.constraint(equalTo: buttonRow.bottomAnchor),
            cancelButton.leadingAnchor.constraint(greaterThanOrEqualTo: buttonRow.leadingAnchor),
            cancelButton.trailingAnchor.constraint(lessThanOrEqualTo: buttonRow.trailingAnchor),
        ])

        let stack = NSStackView(views: [statusLabel, progressIndicator, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let contentView = NSView()
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            progressIndicator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        panel.contentView = contentView
        cancelButton.target = self
        cancelButton.action = #selector(cancelExport)
    }

    func beginSheet(for parent: NSWindow) {
        sheetParent = parent
        parent.beginSheet(panel)
    }

    func show() {
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func update(_ progress: WAVExportProgress) {
        let status: String
        switch progress.stage {
        case .preparingRender:
            status = "Indexing render windows..."
        case .rendering:
            let percent = Int((progress.fractionCompleted * 100).rounded(.down))
            if progress.totalWindows > 0 {
                status = "Rendering audio... \(percent)% (\(progress.completedWindows)/\(progress.totalWindows))"
            } else {
                status = "Rendering audio... \(percent)%"
            }
        case .applyingHeadroom:
            let percent = Int((progress.fractionCompleted * 100).rounded(.down))
            status = "Applying headroom... \(percent)%"
        case .writingFile:
            status = "Writing 32-bit float WAV..."
        case .completed:
            status = "Export complete."
        }
        applyProgress(
            isIndeterminate: progress.isIndeterminate,
            fractionCompleted: progress.fractionCompleted,
            status: status,
            completed: progress.stage == .completed
        )
    }

    func update(_ progress: M4AExportProgress) {
        let status: String
        switch progress.stage {
        case .preparingRender:
            status = "Indexing render windows..."
        case .rendering:
            let percent = Int((progress.fractionCompleted * 100).rounded(.down))
            status = progress.totalWindows > 0
                ? "Rendering audio... \(percent)% (\(progress.completedWindows)/\(progress.totalWindows))"
                : "Rendering audio... \(percent)%"
        case .applyingHeadroom:
            status = "Applying headroom... \(Int((progress.fractionCompleted * 100).rounded(.down)))%"
        case .encoding:
            status = "Encoding AAC audio... \(Int((progress.fractionCompleted * 100).rounded(.down)))%"
        case .writingFile:
            status = "Writing M4A..."
        case .completed:
            status = "Export complete."
        }
        applyProgress(
            isIndeterminate: progress.isIndeterminate,
            fractionCompleted: progress.fractionCompleted,
            status: status,
            completed: progress.stage == .completed
        )
    }

    private func applyProgress(
        isIndeterminate: Bool,
        fractionCompleted: Double,
        status: String,
        completed: Bool
    ) {
        guard !isCancelling else {
            return
        }
        if progressIndicator.isIndeterminate != isIndeterminate {
            if isIndeterminate {
                progressIndicator.isIndeterminate = true
                progressIndicator.startAnimation(nil)
            } else {
                progressIndicator.stopAnimation(nil)
                progressIndicator.isIndeterminate = false
            }
        }
        if !isIndeterminate {
            progressIndicator.doubleValue = completed ? 1 : fractionCompleted
        }
        statusLabel.stringValue = status
    }

    @objc
    private func cancelExport() {
        guard !isCancelling else {
            return
        }
        isCancelling = true
        cancelButton.isEnabled = false
        statusLabel.stringValue = "Cancelling export..."
        cancellationHandler()
    }

    func close() {
        if let sheetParent {
            sheetParent.endSheet(panel)
        }
        panel.orderOut(nil)
    }
}
