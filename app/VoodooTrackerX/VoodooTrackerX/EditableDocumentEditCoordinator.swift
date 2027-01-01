import Foundation

struct EditableDocumentEditVersion: Equatable {
    let identity: UUID
    let revision: UInt64
}

struct EditableTrackerEditTarget: Equatable {
    let version: EditableDocumentEditVersion
    let patternIndex: Int
    let cursor: PatternCursor
    let octave: Int
    let liveLoopEpoch: UInt64?
}

enum EditableTrackerCellEdit {
    case key(PatternEditInput)
    case fieldByte(UInt8, completesEffectEntry: Bool = false)
}

enum EditableTrackerEditResult {
    case rejected
    case unchanged(PatternCursor)
    case committed
}

enum EditableDocumentEditApplication {
    case content
    case songOrder
    case clearSong
    case trackerEntry(cursor: PatternCursor, livePatternIndex: Int?)
}

/// Loaded modules carry no editable value or source-path ownership into this boundary.
enum EditableDocumentEditContext: Equatable {
    case none
    case loadedReadOnly
    case editable(document: BlankTrackerDocument, isPlaybackActive: Bool)

    var editableDocument: BlankTrackerDocument? {
        if case let .editable(document, _) = self { return document }
        return nil
    }

    fileprivate var documentAvailableForMutation: BlankTrackerDocument? {
        if case let .editable(document, false) = self { return document }
        return nil
    }
}

/// Applies only validated, non-undoable editable song-navigation changes.
@MainActor
final class EditableDocumentNavigationCoordinator {
    private let contextProvider: () -> EditableDocumentEditContext
    private let documentApplyHandler: (BlankTrackerDocument, EditableDocumentNavigationApplication) -> Void

    init(
        contextProvider: @escaping () -> EditableDocumentEditContext,
        documentApplyHandler: @escaping (BlankTrackerDocument, EditableDocumentNavigationApplication) -> Void
    ) {
        self.contextProvider = contextProvider
        self.documentApplyHandler = documentApplyHandler
    }

    @discardableResult
    func selectOrderPosition(_ orderPosition: Int) -> Bool {
        apply(application: .userSelection) { document in
            document.selectOrderPositionForNavigation(orderPosition)
        }
    }

    @discardableResult
    func selectPatternForViewing(_ patternIndex: Int) -> Bool {
        apply(application: .userSelection) { document in
            document.selectPatternForViewing(patternIndex)
        }
    }

    @discardableResult
    func reconcilePlaybackStop(
        at position: PlaybackPosition
    ) -> EditablePlaybackNavigationUpdate? {
        guard let document = contextProvider().documentAvailableForMutation,
              let update = EditablePlaybackNavigationPolicy.update(
                  document: document,
                  position: position,
                  phase: .playbackStopped
              ) else {
            return nil
        }
        if case let .canonicalDocument(updatedDocument, true) = update {
            documentApplyHandler(updatedDocument, .playbackStopped(rowIndex: position.rowIndex))
        }
        return update
    }

    private func apply(
        application: EditableDocumentNavigationApplication,
        _ navigation: (inout BlankTrackerDocument) -> Bool
    ) -> Bool {
        guard var document = contextProvider().documentAvailableForMutation,
              navigation(&document) else {
            return false
        }
        documentApplyHandler(document, application)
        return true
    }
}

enum EditableDocumentNavigationApplication: Equatable {
    case userSelection
    case playbackStopped(rowIndex: Int)
}

enum EditablePlaybackNavigationPhase: Equatable {
    case activeFollow
    case playbackStopped
}

enum EditablePlaybackNavigationUpdate: Equatable {
    case transientPresentation(orderPosition: Int, patternIndex: Int)
    case canonicalDocument(BlankTrackerDocument, didChange: Bool)
}

/// Separates active playback-follow presentation from one-time stopped reconciliation.
enum EditablePlaybackNavigationPolicy {
    static func update(
        document: BlankTrackerDocument,
        position: PlaybackPosition,
        phase: EditablePlaybackNavigationPhase
    ) -> EditablePlaybackNavigationUpdate? {
        let effectiveOrderCount = min(max(0, document.songLength), document.orderTable.count)
        guard position.orderIndex >= 0,
              position.orderIndex < effectiveOrderCount,
              document.pattern(for: document.orderTable[position.orderIndex]) != nil,
              document.pattern(for: position.patternIndex) != nil else {
            return nil
        }

        switch phase {
        case .activeFollow:
            return .transientPresentation(
                orderPosition: position.orderIndex,
                patternIndex: position.patternIndex
            )
        case .playbackStopped:
            var updatedDocument = document
            let didChange = updatedDocument.reconcileNavigationAfterPlaybackStop(
                orderPosition: position.orderIndex,
                patternIndex: position.patternIndex
            )
            return .canonicalDocument(updatedDocument, didChange: didChange)
        }
    }
}

/// Applies whole editable-document values and registers reciprocal snapshot undo operations.
@MainActor
final class EditableDocumentEditCoordinator {
    static let defaultLevelsOfUndo = 20

    let undoManager: UndoManager
    private let contextProvider: () -> EditableDocumentEditContext
    private let versionProvider: () -> EditableDocumentEditVersion?
    private let trackerTargetProvider: () -> EditableTrackerEditTarget?
    private let documentApplyHandler: (BlankTrackerDocument, EditableDocumentEditApplication) -> Void
    private var isApplyingSnapshot = false

    init(
        undoManager: UndoManager = UndoManager(),
        levelsOfUndo: Int = defaultLevelsOfUndo,
        contextProvider: @escaping () -> EditableDocumentEditContext,
        versionProvider: @escaping () -> EditableDocumentEditVersion?,
        trackerTargetProvider: @escaping () -> EditableTrackerEditTarget?,
        documentApplyHandler: @escaping (BlankTrackerDocument, EditableDocumentEditApplication) -> Void
    ) {
        self.undoManager = undoManager
        self.contextProvider = contextProvider
        self.versionProvider = versionProvider
        self.trackerTargetProvider = trackerTargetProvider
        self.documentApplyHandler = documentApplyHandler
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = max(1, levelsOfUndo)
    }

    convenience init(
        undoManager: UndoManager = UndoManager(),
        levelsOfUndo: Int = defaultLevelsOfUndo,
        contextProvider: @escaping () -> EditableDocumentEditContext,
        documentApplyHandler: @escaping (BlankTrackerDocument) -> Void
    ) {
        self.init(undoManager: undoManager, levelsOfUndo: levelsOfUndo,
                  contextProvider: contextProvider, versionProvider: { nil },
                  trackerTargetProvider: { nil }, documentApplyHandler: { document, _ in
            documentApplyHandler(document)
        })
    }

    var canUndo: Bool { contextProvider().documentAvailableForMutation != nil && undoManager.canUndo }
    var canRedo: Bool { contextProvider().documentAvailableForMutation != nil && undoManager.canRedo }
    var undoMenuItemTitle: String { undoManager.undoMenuItemTitle }
    var redoMenuItemTitle: String { undoManager.redoMenuItemTitle }
    var canCreateInstrument: Bool {
        contextProvider().documentAvailableForMutation?.canAddEmptyInstrument == true
    }
    var canGenerateSineSample: Bool {
        contextProvider().documentAvailableForMutation?.canGenerateSineInSelectedEmptySample == true
    }
    var canImportAudioSample: Bool {
        contextProvider().documentAvailableForMutation?.selectedSampleImportDestination != nil
    }
    var canClearSelectedSample: Bool {
        guard let document = contextProvider().documentAvailableForMutation else { return false }
        return document.representedSampleForClear(
            instrumentAt: document.selection.selectedInstrument - 1,
            sampleAt: document.selection.selectedSample - 1
        ) != nil
    }
    var canDuplicateSelectedSample: Bool {
        contextProvider().documentAvailableForMutation?.canDuplicateSelectedSample == true
    }

    @discardableResult
    func applyEdit(
        label: String,
        application: EditableDocumentEditApplication = .content,
        _ edit: (inout BlankTrackerDocument) -> Bool
    ) -> Bool {
        let version = versionProvider()
        guard !isApplyingSnapshot,
              let before = contextProvider().documentAvailableForMutation else { return false }
        var updated = before
        guard edit(&updated),
              contextProvider().documentAvailableForMutation == before else { return false }
        return applyEdit(label: label, from: before, to: updated, version: version, application: application)
    }

    /// Validates the current tracker target and applies one complete cell edit.
    /// A handled, unchanged cell returns the next cursor without entering the Undo transaction.
    @discardableResult
    func applyEdit(
        _ edit: EditableTrackerCellEdit, at target: EditableTrackerEditTarget, editStep: Int = TrackerEditStep.defaultStep
    ) -> EditableTrackerEditResult {
        let context = contextProvider()
        guard !isApplyingSnapshot, trackerTargetProvider() == target, versionProvider() == target.version,
              (target.liveLoopEpoch == nil) == (context.documentAvailableForMutation != nil),
              let before = context.editableDocument,
              let pattern = before.pattern(for: target.patternIndex) else { return .rejected }
        let (row, channel) = (target.cursor.row, target.cursor.channel)
        var updated = before
        var nextCursor = target.cursor
        let actionName: String
        let accepted: Bool
        switch edit {
        case let .key(.noteKey(key, false)) where target.cursor.field == .note:
            actionName = "Enter Note"
            accepted = updated.enterNote(trackerKey: key, octave: target.octave, row: row,
                                         channel: channel, patternIndex: target.patternIndex)
        case .key(.keyOff) where target.cursor.field == .note:
            actionName = "Enter Key-Off"
            accepted = updated.enterKeyOff(row: row, channel: channel, patternIndex: target.patternIndex)
        case .key(.clearField):
            actionName = "Clear Field"
            accepted = updated.clearField(target.cursor.field.editableCellField, row: row,
                                          channel: channel, patternIndex: target.patternIndex)
        case let .fieldByte(value, _):
            switch target.cursor.field {
            case .note: return .rejected
            case .instrument: actionName = "Enter Instrument Number"
            case .volume: actionName = "Enter Volume Byte"
            case .effectParam: actionName = "Enter Effect Parameter"
            case .effectType:
                guard XMEffectCommandDisplay.commandLetter(forEffectType: value) != nil else { return .rejected }
                actionName = "Enter Effect Command"
                nextCursor.field = .effectParam
            }
            accepted = updated.editField(target.cursor.field.editableCellField, byte: value, row: row,
                                         channel: channel, patternIndex: target.patternIndex)
        default:
            return .rejected
        }
        guard accepted else { return .rejected }
        if nextCursor.field == target.cursor.field {
            nextCursor.row = TrackerEditStep.advancedRow(after: row, rowCount: pattern.rowCount, editStep: editStep)
            if target.cursor.field == .effectParam, case .fieldByte(_, completesEffectEntry: true) = edit {
                nextCursor.field = .effectType
            }
        }
        let committed = applyEdit(
            label: actionName, from: before, to: updated, version: target.version,
            application: .trackerEntry(
                cursor: nextCursor,
                livePatternIndex: target.liveLoopEpoch == nil ? nil : target.patternIndex
            )
        )
        return committed ? .committed : .unchanged(nextCursor)
    }

    private func applyEdit(
        label: String, from before: BlankTrackerDocument, to updated: BlankTrackerDocument,
        version: EditableDocumentEditVersion?, application: EditableDocumentEditApplication
    ) -> Bool {
        let actionName = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isApplyingSnapshot, !actionName.isEmpty, versionProvider() == version else { return false }
        guard !before.hasSameContent(as: updated) else { return false }
        install(updated, replacing: before, identity: version?.identity,
                actionName: actionName, application: application)
        return true
    }

    @discardableResult
    func createInstrument() -> Bool {
        applyEdit(label: "New Instrument") { $0.addEmptyInstrument() != nil }
    }

    @discardableResult
    func generateSineSample() -> Bool {
        applyEdit(label: "Generate Sine Sample") { $0.generateSineInSelectedEmptySample() }
    }

    @discardableResult
    func importAudioSample(
        _ candidate: NormalizedSampleImport,
        destination: SampleImportDestination
    ) -> Bool {
        let label = destination.requiresReplacementConfirmation
            ? "Replace Audio Sample"
            : "Import Audio Sample"
        return applyEdit(label: label) { $0.importAudioSample(candidate, destination: destination) }
    }

    @discardableResult
    func addAudioSample(
        _ candidate: NormalizedSampleImport,
        instrumentIndex: Int,
        originalSampleCount: Int
    ) -> Bool {
        applyEdit(label: "Add Audio Sample") { document in
            guard candidate.isValidDocumentSample,
                  case let .represented(selectedInstrumentIndex, _) = document.selectedSampleImportDestination,
                  selectedInstrumentIndex == instrumentIndex,
                  document.instrument(forInstrument: instrumentIndex)?.samples.count == originalSampleCount,
                  let sampleIndex = document.nextAppendSampleIndex(forInstrument: instrumentIndex) else { return false }
            return document.appendSample(
                instrumentIndex: instrumentIndex,
                sample: candidate.playbackSample(instrumentIndex: instrumentIndex, sampleIndex: sampleIndex)
            ) == sampleIndex
        }
    }

    /// Clears one exact selected stable sample identity as a single undoable edit.
    @discardableResult
    func clearSample(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> Bool {
        applyEdit(label: "Clear Sample") {
            $0.clearSample(instrumentAt: zeroBasedInstrumentIndex, sampleAt: zeroBasedSampleIndex)
        }
    }

    /// Clears the editable song/order state as one whole-document undoable edit.
    @discardableResult
    func clearSongData() -> Bool {
        applyEdit(label: "Clear Song Data", application: .clearSong) { document in
            document.clearSongData()
            return true
        }
    }

    /// Duplicates one exact selected sample as a single undoable tail append.
    @discardableResult
    func duplicateSample(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> Bool {
        applyEdit(label: "Duplicate Sample") {
            $0.duplicateSample(instrumentAt: zeroBasedInstrumentIndex, sampleAt: zeroBasedSampleIndex) != nil
        }
    }

    /// Applies one canonical sample-slot identity permutation as a whole-document edit.
    @discardableResult
    func applySampleSlotPermutation(
        _ permutation: SampleSlotPermutation,
        instrumentAt zeroBasedInstrumentIndex: Int
    ) -> Bool {
        applyEdit(label: "Reorder Samples") {
            $0.applySampleSlotPermutation(permutation, instrumentAt: zeroBasedInstrumentIndex)
        }
    }

    @discardableResult
    func renameInstrument(at zeroBasedIndex: Int, name: String) -> Bool {
        applyEdit(label: "Rename Instrument") { $0.renameInstrument(at: zeroBasedIndex, name: name) }
    }

    @discardableResult
    func setSampleVolume(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, volume: UInt8) -> Bool {
        applyEdit(label: "Change Sample Volume") { document in
            guard document.selection.selectedInstrument == zeroBasedInstrumentIndex + 1,
                  document.selection.selectedSample == zeroBasedSampleIndex + 1 else { return false }
            return document.setSampleVolume(
                instrumentAt: zeroBasedInstrumentIndex, sampleAt: zeroBasedSampleIndex, volume: volume
            )
        }
    }

    @discardableResult
    func setSampleRelativeNote(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, relativeNote: Int) -> Bool {
        applyEdit(label: "Change Sample Relative Note") { document in
            guard document.selection.selectedInstrument == zeroBasedInstrumentIndex + 1,
                  document.selection.selectedSample == zeroBasedSampleIndex + 1 else { return false }
            return document.setSampleRelativeNote(
                instrumentAt: zeroBasedInstrumentIndex, sampleAt: zeroBasedSampleIndex, relativeNote: relativeNote
            )
        }
    }

    @discardableResult
    func setSampleFinetune(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, finetune: Int) -> Bool {
        applyEdit(label: "Change Sample Finetune") { document in
            guard document.selection.selectedInstrument == zeroBasedInstrumentIndex + 1,
                  document.selection.selectedSample == zeroBasedSampleIndex + 1 else { return false }
            return document.setSampleFinetune(
                instrumentAt: zeroBasedInstrumentIndex, sampleAt: zeroBasedSampleIndex, finetune: finetune
            )
        }
    }

    @discardableResult
    func setSamplePanning(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, panning: UInt8) -> Bool {
        applyEdit(label: "Change Sample Panning") { document in
            guard document.selection.selectedInstrument == zeroBasedInstrumentIndex + 1,
                  document.selection.selectedSample == zeroBasedSampleIndex + 1 else { return false }
            return document.setSamplePanning(
                instrumentAt: zeroBasedInstrumentIndex, sampleAt: zeroBasedSampleIndex, panning: panning
            )
        }
    }

    /// Maps one represented sample to an inclusive zero-based XM note range in one undoable edit.
    @discardableResult
    func mapSampleToNoteRange(
        instrumentIndex: Int,
        sampleIndex: Int,
        lowerNote: Int,
        upperNote: Int
    ) -> Result<SampleKeymapRangeAssignmentOutcome, SampleKeymapRangeEditFailure> {
        switch contextProvider() {
        case .none:
            return .failure(.noEditableDocument)
        case .loadedReadOnly:
            return .failure(.readOnlyDocument)
        case .editable(_, true):
            return .failure(.playbackActive)
        case .editable(_, false):
            var result: Result<SampleKeymapRangeAssignmentOutcome, SampleKeymapRangeEditFailure> =
                .failure(.editApplicationRejected)
            let applied = applyEdit(label: "Map Sample to Note Range") { document in
                result = document.assignSample(instrumentIndex: instrumentIndex, sampleIndex: sampleIndex,
                                               lowerNote: lowerNote, upperNote: upperNote)
                if case let .success(outcome) = result { return !outcome.isNoOp }
                return false
            }
            if case let .success(outcome) = result, !outcome.isNoOp, !applied {
                return .failure(.editApplicationRejected)
            }
            return result
        }
    }

    @discardableResult
    func undo() -> Bool {
        guard !isApplyingSnapshot, canUndo else { return false }
        let before = contextProvider().editableDocument
        undoManager.undo()
        return contextProvider().editableDocument != before
    }

    @discardableResult
    func redo() -> Bool {
        guard !isApplyingSnapshot, canRedo else { return false }
        let before = contextProvider().editableDocument
        undoManager.redo()
        return contextProvider().editableDocument != before
    }

    func discardUndoHistory() { undoManager.removeAllActions() }

    private func restore(
        _ snapshot: BlankTrackerDocument, replacing expected: BlankTrackerDocument,
        identity: UUID?, actionName: String
    ) {
        guard !isApplyingSnapshot, versionProvider()?.identity == identity,
              let current = contextProvider().documentAvailableForMutation,
              current.hasSameContent(as: expected) else { return }
        // Content commands may intentionally change navigation (for example Clear Song).
        // Carry it forward only when it changed after the captured content snapshot.
        var restored = snapshot
        if current.currentPosition != expected.currentPosition || current.currentPatternIndex != expected.currentPatternIndex {
            restored = restored.preservingValidNavigation(from: current)
        }
        if current.selection != expected.selection {
            restored.preserveValidSelection(from: current)
        }
        install(restored, replacing: current, identity: identity, actionName: actionName, application: .content)
    }

    private func install(
        _ snapshot: BlankTrackerDocument, replacing previous: BlankTrackerDocument,
        identity: UUID?, actionName: String, application: EditableDocumentEditApplication
    ) {
        isApplyingSnapshot = true
        defer { isApplyingSnapshot = false }
        let opensUndoGroup = !undoManager.isUndoing &&
            !undoManager.isRedoing &&
            undoManager.groupingLevel == 0
        if opensUndoGroup {
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { coordinator in
            coordinator.restore(previous, replacing: snapshot, identity: identity, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        documentApplyHandler(snapshot, application)
        if opensUndoGroup {
            undoManager.endUndoGrouping()
        }
    }
}
