import Foundation

enum TrackerNoteKeyMap {
    private struct NoteKeyEntry {
        let semitone: UInt8
        let octaveOffset: Int
    }

    static let keyOffNoteValue = XMPatternEventCell.keyOffNoteValue
    // Backtick is the Mac-friendly FT2/MilkyTracker-style key-below-Escape default.
    static let keyOffKey: Character = "`"
    static let maximumNoteValue = 96
    static let maximumOctave = 7

    private static let noteEntriesByKey: [Character: NoteKeyEntry] = [
        "z": NoteKeyEntry(semitone: 0, octaveOffset: 0),
        "s": NoteKeyEntry(semitone: 1, octaveOffset: 0),
        "x": NoteKeyEntry(semitone: 2, octaveOffset: 0),
        "d": NoteKeyEntry(semitone: 3, octaveOffset: 0),
        "c": NoteKeyEntry(semitone: 4, octaveOffset: 0),
        "v": NoteKeyEntry(semitone: 5, octaveOffset: 0),
        "g": NoteKeyEntry(semitone: 6, octaveOffset: 0),
        "b": NoteKeyEntry(semitone: 7, octaveOffset: 0),
        "h": NoteKeyEntry(semitone: 8, octaveOffset: 0),
        "n": NoteKeyEntry(semitone: 9, octaveOffset: 0),
        "j": NoteKeyEntry(semitone: 10, octaveOffset: 0),
        "m": NoteKeyEntry(semitone: 11, octaveOffset: 0),
        "q": NoteKeyEntry(semitone: 0, octaveOffset: 1),
        "2": NoteKeyEntry(semitone: 1, octaveOffset: 1),
        "w": NoteKeyEntry(semitone: 2, octaveOffset: 1),
        "3": NoteKeyEntry(semitone: 3, octaveOffset: 1),
        "e": NoteKeyEntry(semitone: 4, octaveOffset: 1),
        "r": NoteKeyEntry(semitone: 5, octaveOffset: 1),
        "5": NoteKeyEntry(semitone: 6, octaveOffset: 1),
        "t": NoteKeyEntry(semitone: 7, octaveOffset: 1),
        "6": NoteKeyEntry(semitone: 8, octaveOffset: 1),
        "y": NoteKeyEntry(semitone: 9, octaveOffset: 1),
        "7": NoteKeyEntry(semitone: 10, octaveOffset: 1),
        "u": NoteKeyEntry(semitone: 11, octaveOffset: 1)
    ]

    static func isTrackerNoteKey(_ character: Character) -> Bool {
        noteEntry(forTrackerKey: character) != nil
    }

    static func isKeyOffKey(_ character: Character) -> Bool {
        character == keyOffKey
    }

    static func noteValue(forTrackerKey character: Character, octave: Int) -> UInt8? {
        guard let entry = noteEntry(forTrackerKey: character) else {
            return nil
        }
        let targetOctave = octave + entry.octaveOffset
        let clampedOctave = entry.octaveOffset > 0 ? min(targetOctave, maximumOctave) : targetOctave
        let noteValue = clampedOctave * 12 + Int(entry.semitone) + 1
        guard (1...maximumNoteValue).contains(noteValue) else {
            return nil
        }
        return UInt8(noteValue)
    }

    private static func noteEntry(forTrackerKey character: Character) -> NoteKeyEntry? {
        guard let lowercased = String(character).lowercased().first else {
            return nil
        }
        return noteEntriesByKey[lowercased]
    }
}

typealias TrackerNaturalNoteKeyMap = TrackerNoteKeyMap

enum TrackerEditStep {
    static let defaultStep = 1

    static func advancedRow(after row: Int, rowCount: Int, editStep: Int = defaultStep) -> Int {
        guard rowCount > 0 else {
            return 0
        }
        return min(rowCount - 1, max(0, row) + max(0, editStep))
    }
}

struct EditorClearSongDataResetPosition: Equatable {
    static let start = EditorClearSongDataResetPosition(row: 0, channel: 0, fieldRawValue: 0)

    let row: Int
    let channel: Int
    let fieldRawValue: Int
}

struct TrackerEditorSelection: Equatable {
    static let defaultInstrument = 1
    static let defaultSample = 1
    static let `default` = TrackerEditorSelection()

    let selectedInstrument: Int
    let selectedSample: Int

    init(
        selectedInstrument: Int = Self.defaultInstrument,
        selectedSample: Int = Self.defaultSample
    ) {
        self.selectedInstrument = Self.clampedTrackerIndex(selectedInstrument)
        self.selectedSample = Self.clampedTrackerIndex(selectedSample)
    }

    func withSelectedInstrument(_ selectedInstrument: Int, availableSampleSlots: [Int] = []) -> TrackerEditorSelection {
        TrackerEditorSelection(
            selectedInstrument: selectedInstrument,
            selectedSample: selectedSample
        ).clampedToAvailableSampleSlots(availableSampleSlots)
    }

    func withSelectedSample(_ selectedSample: Int) -> TrackerEditorSelection {
        TrackerEditorSelection(
            selectedInstrument: selectedInstrument,
            selectedSample: selectedSample
        )
    }

    func clampedToAvailableSampleSlots(_ availableSampleSlots: [Int]) -> TrackerEditorSelection {
        let sampleSlots = Self.normalizedSampleSlots(availableSampleSlots)
        guard !sampleSlots.isEmpty else {
            return TrackerEditorSelection(selectedInstrument: selectedInstrument, selectedSample: Self.defaultSample)
        }
        let sample = sampleSlots.contains(selectedSample) ? selectedSample : sampleSlots[0]
        return TrackerEditorSelection(selectedInstrument: selectedInstrument, selectedSample: sample)
    }

    var instrumentDisplayTitle: String {
        String(format: "I%02X", selectedInstrument)
    }

    var sampleDisplayTitle: String {
        String(format: "S%02X", selectedSample)
    }

    private static func clampedTrackerIndex(_ value: Int) -> Int {
        min(255, max(1, value))
    }

    private static func normalizedSampleSlots(_ sampleSlots: [Int]) -> [Int] {
        Array(Set(sampleSlots.map(clampedTrackerIndex))).sorted()
    }
}

enum EditorNoteAuditionSourceContext: Equatable {
    case blankDocument
    case loadedModule(patternIndex: Int?)
}

enum EditorNoteAuditionRequestKind: Equatable {
    case noteOn(noteValue: UInt8, selectedOctave: Int)
    case previewKeyOff
}

enum EditorNoteAuditionSampleResolution: Equatable {
    case instrumentKeymap
    case directSelectedSample
}

struct EditorNoteAuditionRequest: Equatable {
    let kind: EditorNoteAuditionRequestKind
    let selectedInstrumentIndex: Int
    let selectedSampleIndex: Int
    let sampleResolution: EditorNoteAuditionSampleResolution
    let sourceContext: EditorNoteAuditionSourceContext
    let channelIndex: Int?
    let rowIndex: Int?
    let isRepeatedKeyDown: Bool

    init(
        kind: EditorNoteAuditionRequestKind,
        selection: TrackerEditorSelection,
        sampleResolution: EditorNoteAuditionSampleResolution = .directSelectedSample,
        sourceContext: EditorNoteAuditionSourceContext,
        channelIndex: Int? = nil,
        rowIndex: Int? = nil,
        isRepeatedKeyDown: Bool = false
    ) {
        self.kind = kind
        selectedInstrumentIndex = selection.selectedInstrument
        selectedSampleIndex = selection.selectedSample
        self.sampleResolution = sampleResolution
        self.sourceContext = sourceContext
        self.channelIndex = channelIndex.map { max(0, $0) }
        self.rowIndex = rowIndex.map { max(0, $0) }
        self.isRepeatedKeyDown = isRepeatedKeyDown
    }

    static func noteOn(
        trackerKey: Character,
        selectedOctave: Int,
        selection: TrackerEditorSelection,
        sampleResolution: EditorNoteAuditionSampleResolution = .directSelectedSample,
        sourceContext: EditorNoteAuditionSourceContext,
        channelIndex: Int? = nil,
        rowIndex: Int? = nil,
        isRepeatedKeyDown: Bool = false
    ) -> EditorNoteAuditionRequest? {
        guard let noteValue = TrackerNoteKeyMap.noteValue(forTrackerKey: trackerKey, octave: selectedOctave) else {
            return nil
        }
        return EditorNoteAuditionRequest(
            kind: .noteOn(noteValue: noteValue, selectedOctave: selectedOctave),
            selection: selection,
            sampleResolution: sampleResolution,
            sourceContext: sourceContext,
            channelIndex: channelIndex,
            rowIndex: rowIndex,
            isRepeatedKeyDown: isRepeatedKeyDown
        )
    }

    static func previewKeyOff(
        selection: TrackerEditorSelection,
        sourceContext: EditorNoteAuditionSourceContext,
        channelIndex: Int? = nil,
        rowIndex: Int? = nil
    ) -> EditorNoteAuditionRequest {
        EditorNoteAuditionRequest(
            kind: .previewKeyOff,
            selection: selection,
            sourceContext: sourceContext,
            channelIndex: channelIndex,
            rowIndex: rowIndex
        )
    }
}

enum PatternNoteAuditionRequestFactory {
    static func request(
        trackerKey: Character,
        selectedOctave: Int,
        selection: TrackerEditorSelection,
        sourceContext: EditorNoteAuditionSourceContext,
        channelIndex: Int? = nil,
        rowIndex: Int? = nil,
        isRepeatedKeyDown: Bool = false
    ) -> EditorNoteAuditionRequest? {
        EditorNoteAuditionRequest.noteOn(
            trackerKey: trackerKey,
            selectedOctave: selectedOctave,
            selection: selection,
            sampleResolution: .instrumentKeymap,
            sourceContext: sourceContext,
            channelIndex: channelIndex,
            rowIndex: rowIndex,
            isRepeatedKeyDown: isRepeatedKeyDown
        )
    }
}

enum EditorPatternMutationPolicy {
    static func canMutatePattern(sourceContext: EditorNoteAuditionSourceContext) -> Bool {
        switch sourceContext {
        case .blankDocument:
            return true
        case .loadedModule:
            return false
        }
    }

    static func canClearCurrentPattern(sourceContext: EditorNoteAuditionSourceContext) -> Bool {
        canMutatePattern(sourceContext: sourceContext)
    }

    static func canClearSongData(sourceContext: EditorNoteAuditionSourceContext) -> Bool {
        canMutatePattern(sourceContext: sourceContext)
    }
}

enum EditorCommandAvailability {
    static func canClearCurrentPattern(
        hasBlankDocument: Bool,
        sourceContext: EditorNoteAuditionSourceContext
    ) -> Bool {
        hasBlankDocument && EditorPatternMutationPolicy.canClearCurrentPattern(sourceContext: sourceContext)
    }

    static func canClearSongData(
        hasBlankDocument: Bool,
        sourceContext: EditorNoteAuditionSourceContext,
        loadedModuleCanMakeEditableCopy: Bool = false,
        isPlaybackActive: Bool,
        hasConflictingDocumentPresentation: Bool,
        isConfirmationActive: Bool
    ) -> Bool {
        guard !isPlaybackActive,
              !hasConflictingDocumentPresentation,
              !isConfirmationActive else { return false }
        switch sourceContext {
        case .blankDocument:
            return hasBlankDocument && EditorPatternMutationPolicy.canClearSongData(sourceContext: sourceContext)
        case .loadedModule:
            return !hasBlankDocument && loadedModuleCanMakeEditableCopy
        }
    }
}

struct EditorNoteAuditionInputRoute: Equatable {
    let shouldAttemptPreview: Bool
    let shouldMutatePattern: Bool
    let shouldConsumeRepeatedNoteKey: Bool
    let shouldSuppressRepeatedMutation: Bool

    func shouldConsumeNonMutatingInput(previewOutcome: EditorNoteAuditionPreviewOutcome) -> Bool {
        shouldConsumeRepeatedNoteKey || shouldSuppressRepeatedMutation || previewOutcome.didAttemptPreview
    }
}

enum EditorNoteAuditionInputKind: Equatable {
    case noteKey(isRepeat: Bool)
    case keyOff
    case repeatedKeyOff
    case clearField
    case repeatedClearField
    case other
}

enum EditablePatternCellField {
    case note
    case instrument
    case volume
    case effectType
    case effectParam
}

enum EditorNoteAuditionInputPolicy {
    static func route(
        input: EditorNoteAuditionInputKind,
        editModeEnabled: Bool,
        sourceContext: EditorNoteAuditionSourceContext,
        isNoteField: Bool
    ) -> EditorNoteAuditionInputRoute {
        let canMutateSource = EditorPatternMutationPolicy.canMutatePattern(sourceContext: sourceContext)
        let shouldConsumeRepeatedNoteKey = isNoteField && isRepeatedNoteKey(input)
        let shouldSuppressRepeatedMutation = isRepeatedInput(input) &&
            isMutationInput(input, isNoteField: isNoteField)
        return EditorNoteAuditionInputRoute(
            shouldAttemptPreview: isNoteField && isNoteKey(input) && !shouldConsumeRepeatedNoteKey,
            shouldMutatePattern: editModeEnabled &&
                canMutateSource &&
                isMutationInput(input, isNoteField: isNoteField) &&
                !shouldSuppressRepeatedMutation,
            shouldConsumeRepeatedNoteKey: shouldConsumeRepeatedNoteKey,
            shouldSuppressRepeatedMutation: shouldSuppressRepeatedMutation
        )
    }

    static func shouldConsumeNoteKeyRelease(
        didStopPreview: Bool,
        editModeEnabled: Bool,
        isNoteField: Bool
    ) -> Bool {
        didStopPreview || (editModeEnabled && isNoteField)
    }

    private static func isNoteKey(_ input: EditorNoteAuditionInputKind) -> Bool {
        if case .noteKey = input {
            return true
        }
        return false
    }

    private static func isRepeatedNoteKey(_ input: EditorNoteAuditionInputKind) -> Bool {
        if case let .noteKey(isRepeat) = input {
            return isRepeat
        }
        return false
    }

    private static func isRepeatedInput(_ input: EditorNoteAuditionInputKind) -> Bool {
        switch input {
        case let .noteKey(isRepeat):
            return isRepeat
        case .repeatedKeyOff, .repeatedClearField:
            return true
        case .keyOff, .clearField, .other:
            return false
        }
    }

    private static func isMutationInput(_ input: EditorNoteAuditionInputKind, isNoteField: Bool) -> Bool {
        switch input {
        case .clearField, .repeatedClearField:
            return true
        case .keyOff, .repeatedKeyOff, .noteKey:
            return isNoteField
        case .other:
            return false
        }
    }
}

enum EditorNoteAuditionUnavailableReason: Equatable {
    case blankDocumentMissingInstrumentSamplePayload
    case loadedModuleMissingPlaybackSong
    case selectedInstrumentUnavailable
    case selectedSampleUnavailable
    case selectedSampleMissingPayload
    case selectedInstrumentSampleNotPlayable
    case instrumentKeymapUnavailable
}

struct EditorNoteAuditionSampleDescriptor: Equatable {
    let instrumentIndex: Int
    let sampleIndex: Int
    let sampleFrameCount: Int
    let hasSamplePayload: Bool
    let hasLoopMetadata: Bool
    let previewLoop: MixerSampleLoop
    let sourceContext: EditorNoteAuditionSourceContext
    let previewPCM: [Float]
    let previewVolume: Float
    let previewPanning: UInt8
    let previewBaseSampleRate: Double
    let previewRelativeNote: Int
    let previewFinetune: Int

    init(
        instrumentIndex: Int,
        sampleIndex: Int,
        sampleFrameCount: Int,
        hasSamplePayload: Bool,
        hasLoopMetadata: Bool,
        previewLoop: MixerSampleLoop = .none,
        sourceContext: EditorNoteAuditionSourceContext,
        previewPCM: [Float] = [],
        previewVolume: Float = 1,
        previewPanning: UInt8 = PlaybackSample.xmCenterPanning,
        previewBaseSampleRate: Double = 8_363,
        previewRelativeNote: Int = 0,
        previewFinetune: Int = 0
    ) {
        let sanitizedFrameCount = max(0, sampleFrameCount)
        let sanitizedLoop = previewLoop.sanitized(sampleFrameCount: sanitizedFrameCount)
        self.instrumentIndex = max(1, instrumentIndex)
        self.sampleIndex = max(0, sampleIndex)
        self.sampleFrameCount = sanitizedFrameCount
        self.hasSamplePayload = hasSamplePayload
        self.hasLoopMetadata = hasLoopMetadata || sanitizedLoop.mode != .none
        self.previewLoop = sanitizedLoop
        self.sourceContext = sourceContext
        self.previewPCM = previewPCM.map { $0.isFinite ? $0 : 0 }
        self.previewVolume = previewVolume.isFinite ? min(1, max(0, previewVolume)) : 1
        self.previewPanning = previewPanning
        self.previewBaseSampleRate = previewBaseSampleRate.isFinite && previewBaseSampleRate > 0
            ? previewBaseSampleRate
            : 8_363
        self.previewRelativeNote = min(96, max(-96, previewRelativeNote))
        self.previewFinetune = PlaybackSongSyntheticAdapter.clampedFinetune(previewFinetune)
    }
}

enum EditorNoteAuditionAvailability: Equatable {
    case potentiallyAvailable(EditorNoteAuditionSampleDescriptor)
    case unavailable(EditorNoteAuditionUnavailableReason)
}

struct EditorNoteAuditionPreviewEvent: Equatable {
    let request: EditorNoteAuditionRequest
    let sampleDescriptor: EditorNoteAuditionSampleDescriptor
    let noteValue: UInt8
    let selectedOctave: Int
}

struct EditorNoteAuditionKeyIdentity: Equatable {
    private enum Owner: Equatable {
        case trackerKey
        case instrumentEditorKeyboard
        case sampleEditorAudition
    }

    let trackerKey: Character?
    private let owner: Owner

    init?(trackerKey character: Character) {
        guard let normalized = String(character).lowercased().first,
              TrackerNoteKeyMap.isTrackerNoteKey(normalized) else {
            return nil
        }
        trackerKey = normalized
        owner = .trackerKey
    }

    static let instrumentEditorKeyboard = EditorNoteAuditionKeyIdentity(owner: .instrumentEditorKeyboard)
    static let sampleEditorAudition = EditorNoteAuditionKeyIdentity(owner: .sampleEditorAudition)

    private init(owner: Owner) {
        trackerKey = nil
        self.owner = owner
    }
}

struct EditorNoteAuditionPreviewToken: Equatable {
    let generation: UInt64
    let keyIdentity: EditorNoteAuditionKeyIdentity
    let noteValue: UInt8
    let selectedOctave: Int
}

enum EditorNoteAuditionPreviewSkipReason: Equatable {
    case missingRequest
    case nonNoteRequest
    case repeatedKeyDown
    case unavailable(EditorNoteAuditionUnavailableReason)
    case loadedModulePayloadRequired
    case previewSinkRejected
}

enum EditorNoteAuditionPreviewOutcome: Equatable {
    case attempted(EditorNoteAuditionPreviewEvent)
    case skipped(EditorNoteAuditionPreviewSkipReason)

    var didAttemptPreview: Bool {
        if case .attempted = self {
            return true
        }
        return false
    }
}

protocol EditorNoteAuditionPreviewSink: AnyObject {
    var isPreviewAvailable: Bool { get }
    func preview(_ event: EditorNoteAuditionPreviewEvent) -> Bool
    func releasePreview()
    func cancelPreview()
}

extension EditorNoteAuditionPreviewSink {
    var isPreviewAvailable: Bool { true }
    func releasePreview() {
        cancelPreview()
    }
}

final class NoopEditorNoteAuditionPreviewSink: EditorNoteAuditionPreviewSink {
    func preview(_ event: EditorNoteAuditionPreviewEvent) -> Bool { false }
    func cancelPreview() {}
}

final class EditorNoteAuditionPreviewer {
    private let sink: EditorNoteAuditionPreviewSink
    private(set) var activePreviewToken: EditorNoteAuditionPreviewToken?
    private var previewGeneration: UInt64 = 0

    init(sink: EditorNoteAuditionPreviewSink = NoopEditorNoteAuditionPreviewSink()) {
        self.sink = sink
    }

    var isPreviewAvailable: Bool { sink.isPreviewAvailable }

    @discardableResult
    func preview(
        request: EditorNoteAuditionRequest?,
        availability: EditorNoteAuditionAvailability,
        keyIdentity: EditorNoteAuditionKeyIdentity? = nil
    ) -> EditorNoteAuditionPreviewOutcome {
        guard let request else {
            return .skipped(.missingRequest)
        }
        guard !request.isRepeatedKeyDown else {
            return .skipped(.repeatedKeyDown)
        }
        guard case let .noteOn(noteValue, selectedOctave) = request.kind else {
            return .skipped(.nonNoteRequest)
        }
        guard case let .potentiallyAvailable(descriptor) = availability else {
            if case let .unavailable(reason) = availability {
                return .skipped(.unavailable(reason))
            }
            return .skipped(.loadedModulePayloadRequired)
        }
        guard descriptor.hasSamplePayload,
              descriptor.sampleFrameCount > 0,
              !descriptor.previewPCM.isEmpty else {
            return .skipped(.loadedModulePayloadRequired)
        }

        let event = EditorNoteAuditionPreviewEvent(
            request: request,
            sampleDescriptor: descriptor,
            noteValue: noteValue,
            selectedOctave: selectedOctave
        )
        guard sink.isPreviewAvailable, sink.preview(event) else {
            return .skipped(.previewSinkRejected)
        }
        activePreviewToken = keyIdentity.map {
            nextPreviewToken(keyIdentity: $0, noteValue: noteValue, selectedOctave: selectedOctave)
        }
        return .attempted(event)
    }

    @discardableResult
    func stopPreview(for keyIdentity: EditorNoteAuditionKeyIdentity) -> Bool {
        guard let token = activePreviewToken,
              token.keyIdentity == keyIdentity else {
            return false
        }
        return stopPreview(for: token)
    }

    @discardableResult
    func stopPreview(for token: EditorNoteAuditionPreviewToken) -> Bool {
        guard activePreviewToken == token else {
            return false
        }
        activePreviewToken = nil
        sink.releasePreview()
        return true
    }

    func cancelPreview() {
        activePreviewToken = nil
        sink.cancelPreview()
    }

    func invalidatePreviewState() {
        activePreviewToken = nil
    }

    private func nextPreviewToken(
        keyIdentity: EditorNoteAuditionKeyIdentity,
        noteValue: UInt8,
        selectedOctave: Int
    ) -> EditorNoteAuditionPreviewToken {
        previewGeneration &+= 1
        return EditorNoteAuditionPreviewToken(
            generation: previewGeneration,
            keyIdentity: keyIdentity,
            noteValue: noteValue,
            selectedOctave: selectedOctave
        )
    }
}

enum EditorNoteAuditionAvailabilityResolver {
    static func availability(
        for request: EditorNoteAuditionRequest,
        hasRealInstrumentSamplePayload: Bool,
        selectedInstrumentSampleIsPlayable: Bool
    ) -> EditorNoteAuditionAvailability {
        if request.sourceContext == .blankDocument && !hasRealInstrumentSamplePayload {
            return .unavailable(.blankDocumentMissingInstrumentSamplePayload)
        }
        if !selectedInstrumentSampleIsPlayable {
            return .unavailable(.selectedInstrumentSampleNotPlayable)
        }
        return .potentiallyAvailable(EditorNoteAuditionSampleDescriptor(
            instrumentIndex: request.selectedInstrumentIndex,
            sampleIndex: max(0, request.selectedSampleIndex - 1),
            sampleFrameCount: 0,
            hasSamplePayload: hasRealInstrumentSamplePayload,
            hasLoopMetadata: false,
            sourceContext: request.sourceContext
        ))
    }

    static func availability(
        for request: EditorNoteAuditionRequest,
        loadedPlaybackSong song: PlaybackSong?
    ) -> EditorNoteAuditionAvailability {
        guard case .loadedModule = request.sourceContext else {
            return availability(
                for: request,
                hasRealInstrumentSamplePayload: false,
                selectedInstrumentSampleIsPlayable: false
            )
        }
        guard let song else {
            return .unavailable(.loadedModuleMissingPlaybackSong)
        }
        return availability(for: request, instrumentsByIndex: song.instrumentsByIndex)
    }

    static func availability(
        for request: EditorNoteAuditionRequest,
        instrumentsByIndex: [Int: PlaybackInstrument]
    ) -> EditorNoteAuditionAvailability {
        guard let instrument = instrumentsByIndex[request.selectedInstrumentIndex],
              instrument.index == request.selectedInstrumentIndex else {
            return .unavailable(.selectedInstrumentUnavailable)
        }
        guard case let .noteOn(noteValue, _) = request.kind else {
            return .unavailable(.selectedSampleUnavailable)
        }

        let sample: PlaybackSample
        switch request.sampleResolution {
        case .instrumentKeymap:
            guard let resolved = PlaybackInstrumentSampleResolver.resolveSample(
                instrumentIndex: request.selectedInstrumentIndex,
                note: noteValue,
                instrumentsByIndex: instrumentsByIndex
            ) else {
                return .unavailable(.instrumentKeymapUnavailable)
            }
            sample = resolved.sample
        case .directSelectedSample:
            guard let directSample = instrument.sample(selectedSampleSlot: request.selectedSampleIndex) else {
                return .unavailable(.selectedSampleUnavailable)
            }
            sample = directSample
        }

        let frameCount = min(max(0, sample.sampleLength), sample.pcm.count)
        guard frameCount > 0 else {
            return .unavailable(.selectedSampleMissingPayload)
        }
        guard sample.isPlayable else {
            return .unavailable(.selectedInstrumentSampleNotPlayable)
        }

        return .potentiallyAvailable(EditorNoteAuditionSampleDescriptor(
            instrumentIndex: instrument.index,
            sampleIndex: sample.sampleIndex,
            sampleFrameCount: frameCount,
            hasSamplePayload: true,
            hasLoopMetadata: sample.loopRegion.isEnabled,
            previewLoop: PlaybackSongSyntheticAdapter.mixerLoop(from: sample),
            sourceContext: request.sourceContext,
            previewPCM: Array(sample.pcm.prefix(frameCount)),
            previewVolume: sample.volume,
            previewPanning: sample.panning,
            previewBaseSampleRate: sample.baseSampleRate,
            previewRelativeNote: sample.relativeNote,
            previewFinetune: sample.finetune
        ))
    }
}

/// Builds project-owned PCM using a precomputed sine table and the fixture's integer scaling policy.
enum DeterministicSampleGenerator {
    private static let sineTable = [
        0, 6_393, 12_539, 18_204, 23_170, 27_245, 30_273, 32_137, 32_767, 32_137, 30_273, 27_245, 23_170, 18_204, 12_539, 6_393,
        0, -6_393, -12_539, -18_204, -23_170, -27_245, -30_273, -32_137, -32_767, -32_137, -30_273, -27_245, -23_170, -18_204, -12_539, -6_393,
    ]
    private static let amplitude = 12_000
    private static let frameCount = 16_384
    private static let xmBaseSampleRate = PlaybackSample.xmNeutralSampleRate

    static func sine(instrumentIndex: Int, sampleIndex: Int = 0) -> PlaybackSample? {
        guard instrumentIndex > 0,
              (0..<SampleSlotPresentationProjection.maximumSampleCount).contains(sampleIndex) else { return nil }
        var pcm = [Float]()
        pcm.reserveCapacity(frameCount)
        for frame in 0..<frameCount {
            let unit = sineTable[frame % sineTable.count]
            let magnitude = ((abs(unit) * amplitude) + 16_383) / 32_767
            let signedValue = unit < 0 ? -magnitude : magnitude
            pcm.append(Float(signedValue) / 32_768)
        }
        let sample = PlaybackSample(
            instrumentIndex: instrumentIndex,
            sampleIndex: sampleIndex,
            name: "Sine",
            pcm: pcm,
            volume: 1,
            panning: PlaybackSample.xmCenterPanning,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: xmBaseSampleRate,
            loopStart: 0,
            loopLength: frameCount,
            loopType: 1,
            sourceBitDepthBits: 16,
            sourceIsSignedPCM: true,
            sourceIsDeltaEncoded: true
        )
        guard sample.sampleLength == frameCount,
              sample.loopRegion == PlaybackSampleLoopRegion.clamped(
                  sampleFrameCount: frameCount, loopStart: 0, loopLength: frameCount, loopType: 1
              ),
              sample.pcm.allSatisfy({ $0.isFinite && (-1...1).contains($0) }) else {
            return nil
        }
        return sample
    }
}

enum SampleImportDestination: Equatable, Sendable {
    case emptyDestination(instrumentIndex: Int, sampleIndex: Int)
    case represented(instrumentIndex: Int, sampleIndex: Int)

    var instrumentIndex: Int {
        switch self {
        case let .emptyDestination(instrumentIndex, _), let .represented(instrumentIndex, _): instrumentIndex
        }
    }

    var sampleIndex: Int {
        switch self {
        case let .emptyDestination(_, sampleIndex), let .represented(_, sampleIndex): sampleIndex
        }
    }

    var requiresReplacementConfirmation: Bool {
        if case .represented = self { return true }
        return false
    }
}

/// Exact selected canonical empty identity eligible for in-place population.
struct SamplePopulationDestination: Equatable, Sendable {
    let instrumentIndex: Int
    let sampleIndex: Int
}

/// Exact result of assigning one represented sample to zero-based XM keymap entries.
struct SampleKeymapRangeAssignmentOutcome: Equatable {
    let instrumentIndex: Int
    let sampleIndex: Int
    let noteRange: ClosedRange<Int>
    let changedNoteCount: Int

    var isNoOp: Bool { changedNoteCount == 0 }
}

/// Typed rejection reasons shared by the editable-document model and its edit coordinator.
enum SampleKeymapRangeEditFailure: Error, Equatable {
    case noEditableDocument
    case readOnlyDocument
    case playbackActive
    case invalidInstrumentIndex(Int)
    case instrumentNotSelected(Int)
    case instrumentNotRepresented(Int)
    case invalidSampleIndex(Int)
    case sampleNotRepresented(instrumentIndex: Int, sampleIndex: Int)
    case emptySampleDestination(instrumentIndex: Int, sampleIndex: Int)
    case invalidNoteRange(lowerBound: Int, upperBound: Int)
    case malformedKeymap(expectedCount: Int, actualCount: Int?)
    case editApplicationRejected
}

struct BlankTrackerDocument: Equatable {
    static let maximumInstrumentCount = 255
    static let maximumSampleCountPerInstrument = SampleSlotPresentationProjection.maximumSampleCount
    static let defaultTitle = "Untitled"
    static let defaultSongLength = 1
    static let defaultCurrentPosition = 0
    static let defaultRestartPosition = 0
    static let defaultPatternIndex = 0
    static let defaultRowCount = 64
    static let defaultChannelCount = 8
    static let defaultTempo = 125
    static let defaultSpeed = 6

    let title: String
    let songLength: Int
    let currentPosition: Int
    let restartPosition: Int
    let currentPatternIndex: Int
    private(set) var tempo: Int
    private(set) var speed: Int
    let orderTable: [Int]
    var selection: TrackerEditorSelection
    let instrumentPalette: [Int: PlaybackInstrument]
    var patterns: [XMPatternData]

    var initialTiming: PlaybackTiming { .init(speed: speed, bpm: tempo) }

    /// Changes the authored header timing within an editable document transaction.
    mutating func changeInitialTiming(_ timing: PlaybackTiming) -> Bool {
        guard timing.speed > 0, timing.bpm > 0, timing != initialTiming else { return false }
        speed = timing.speed
        tempo = timing.bpm
        return true
    }

    /// Compares the authored value independently of browser navigation and editor focus.
    func hasSameContent(as other: BlankTrackerDocument) -> Bool {
        title == other.title && songLength == other.songLength && restartPosition == other.restartPosition &&
            tempo == other.tempo && speed == other.speed && orderTable == other.orderTable &&
            patterns == other.patterns && instrumentPalette == other.instrumentPalette
    }

    var pattern: XMPatternData {
        get {
            pattern(for: currentPatternIndex)
                ?? Self.makeEmptyPattern(index: currentPatternIndex)
        }
        set {
            replacePattern(newValue)
        }
    }

    static func makeDefault() -> BlankTrackerDocument {
        let pattern = makeEmptyPattern(
            index: defaultPatternIndex,
            rowCount: defaultRowCount,
            channels: defaultChannelCount
        )
        let instrument = PlaybackInstrument(index: TrackerEditorSelection.defaultInstrument, samples: [])
        return BlankTrackerDocument(
            title: defaultTitle,
            songLength: defaultSongLength,
            currentPosition: defaultCurrentPosition,
            restartPosition: defaultRestartPosition,
            currentPatternIndex: defaultPatternIndex,
            tempo: defaultTempo,
            speed: defaultSpeed,
            orderTable: [defaultPatternIndex],
            selection: .default,
            instrumentPalette: [instrument.index: instrument],
            patterns: [pattern]
        )
    }

    /// Preserves the existing PCM requirement while refusing any retained nil-map PCM.
    static func canMakeEditableCopyClearingSongData(instrumentPalette: [Int: PlaybackInstrument]) -> Bool {
        hasUsableInstrumentSamplePalette(instrumentPalette) && instrumentPalette.values.allSatisfy {
            $0.noteSampleMap != nil || $0.samples.allSatisfy { $0.pcm.isEmpty }
        }
    }

    static func makeEditableCopyClearingSongData(
        from metadata: ParsedModuleMetadata,
        playbackSong: PlaybackSong,
        selection: TrackerEditorSelection,
        sourcePatternIndex: Int = defaultPatternIndex
    ) -> BlankTrackerDocument? {
        guard canMakeEditableCopyClearingSongData(instrumentPalette: playbackSong.instrumentsByIndex) else {
            return nil
        }

        let sourcePattern = metadata.xmPatterns.first { $0.index == sourcePatternIndex }
            ?? metadata.xmPatterns.first
        let rowCount = max(1, sourcePattern?.rowCount ?? defaultRowCount)
        let channelCount = max(1, metadata.channels > 0 ? metadata.channels : sourcePattern?.channels ?? defaultChannelCount)
        let pattern = makeEmptyPattern(
            index: defaultPatternIndex,
            rowCount: rowCount,
            channels: channelCount
        )
        let palette = playbackSong.instrumentsByIndex
        return BlankTrackerDocument(
            title: defaultTitle,
            songLength: defaultSongLength,
            currentPosition: defaultCurrentPosition,
            restartPosition: defaultRestartPosition,
            currentPatternIndex: defaultPatternIndex,
            tempo: metadata.defaultBPM > 0 ? metadata.defaultBPM : defaultTempo,
            speed: metadata.defaultTempo > 0 ? metadata.defaultTempo : defaultSpeed,
            orderTable: [defaultPatternIndex],
            selection: clampedSelection(selection, instrumentPalette: palette),
            instrumentPalette: palette,
            patterns: [pattern]
        )
    }

    static func makeEditableCopy(
        from metadata: ParsedModuleMetadata,
        playbackSong: PlaybackSong,
        selection: TrackerEditorSelection,
        sourcePatternIndex: Int = defaultPatternIndex
    ) -> BlankTrackerDocument? {
        guard let copiedPatterns = copiedEditablePatterns(from: metadata) else {
            return nil
        }

        let safeOrderTable = copiedOrderTable(from: metadata, availablePatterns: copiedPatterns)
        let selectedPosition = min(max(0, sourceOrderPosition(for: sourcePatternIndex, in: safeOrderTable)), safeOrderTable.count - 1)
        let selectedPatternIndex = safeOrderTable[selectedPosition]
        let palette = playbackSong.instrumentsByIndex
        return BlankTrackerDocument(
            title: defaultTitle,
            songLength: safeOrderTable.count,
            currentPosition: selectedPosition,
            restartPosition: clampedRestartPosition(metadata.restartPosition, songLength: safeOrderTable.count),
            currentPatternIndex: selectedPatternIndex,
            tempo: metadata.defaultBPM > 0 ? metadata.defaultBPM : defaultTempo,
            speed: metadata.defaultTempo > 0 ? metadata.defaultTempo : defaultSpeed,
            orderTable: safeOrderTable,
            selection: clampedSelection(selection, instrumentPalette: palette),
            instrumentPalette: palette,
            patterns: copiedPatterns
        )
    }

    static func makeEmptyPattern(
        index: Int,
        rowCount: Int = defaultRowCount,
        channels: Int = defaultChannelCount
    ) -> XMPatternData {
        let safeRowCount = max(0, rowCount)
        let safeChannelCount = max(0, channels)
        let rows = Array(
            repeating: Array(repeating: XMPatternEventCell.empty, count: safeChannelCount),
            count: safeRowCount
        )
        return XMPatternData(
            index: max(0, index),
            rowCount: safeRowCount,
            channels: safeChannelCount,
            rows: rows
        )
    }

    var metadata: ParsedModuleMetadata {
        let currentPattern = pattern
        return ParsedModuleMetadata(
            type: "XM",
            title: title,
            version: nil,
            channels: currentPattern.channels,
            patterns: patterns.count,
            instruments: instrumentCount,
            xmFlags: 0x0001,
            defaultTempo: speed,
            defaultBPM: tempo,
            songLength: songLength,
            restartPosition: restartPosition,
            orderTable: orderTable,
            xmPatterns: patterns
        )
    }

    var controlPanelMetadata: BlankTrackerControlPanelMetadata {
        let currentPattern = pattern
        return BlankTrackerControlPanelMetadata(
            songTitle: title,
            songLength: String(format: "%02d", songLength),
            songPosition: String(format: "%02d", currentPosition),
            restartPosition: String(format: "%02d", restartPosition),
            patternRowCount: "\(currentPattern.rowCount)",
            channelCount: "\(currentPattern.channels)",
            selectedInstrumentDisplay: selectedInstrumentDisplay.displayTitle,
            selectedInstrumentTooltip: selectedInstrumentDisplay.tooltip,
            selectedSampleDisplay: selectedSampleDisplay.displayTitle,
            selectedSampleTooltip: selectedSampleDisplay.tooltip,
            tempo: "\(tempo)",
            speed: String(format: "%02d", speed),
            songPositionValue: currentPosition,
            maximumSongPosition: max(0, songLength - 1),
            isSongPositionEnabled: songLength > 1,
            isPatternControlsEnabled: true,
            areInstrumentPlaceholdersEnabled: !instrumentPalette.isEmpty
        )
    }

    var noteAuditionSourceContext: EditorNoteAuditionSourceContext {
        .blankDocument
    }

    var noteAuditionAvailability: EditorNoteAuditionAvailability {
        noteAuditionAvailability(for: selection)
    }

    func noteAuditionAvailability(for selection: TrackerEditorSelection) -> EditorNoteAuditionAvailability {
        let request = EditorNoteAuditionRequest(
            kind: .noteOn(
                noteValue: UInt8(PlaybackPitchCalculator.c4NoteValue),
                selectedOctave: (PlaybackPitchCalculator.c4NoteValue - 1) / 12
            ),
            selection: selection,
            sampleResolution: .directSelectedSample,
            sourceContext: noteAuditionSourceContext
        )
        return noteAuditionAvailability(for: request)
    }

    func noteAuditionAvailability(for request: EditorNoteAuditionRequest) -> EditorNoteAuditionAvailability {
        guard !instrumentPalette.isEmpty else {
            return .unavailable(.blankDocumentMissingInstrumentSamplePayload)
        }
        return EditorNoteAuditionAvailabilityResolver.availability(
            for: request,
            instrumentsByIndex: instrumentPalette
        )
    }

    var hasInstrumentSamplePalette: Bool {
        Self.hasUsableInstrumentSamplePalette(instrumentPalette)
    }

    var instrumentCount: Int {
        max(instrumentPalette.keys.max() ?? 0, hasInstrumentSamplePalette ? 1 : 0)
    }

    func pattern(for patternIndex: Int) -> XMPatternData? {
        patterns.first { $0.index == patternIndex }
    }

    func instrument(forInstrument instrumentIndex: Int) -> PlaybackInstrument? {
        guard instrumentIndex > 0 else {
            return nil
        }
        return instrumentPalette[instrumentIndex]
    }

    func availableSampleSlots(forInstrument instrumentIndex: Int) -> [Int] {
        instrument(forInstrument: instrumentIndex)?.availableSampleSlots ?? []
    }

    func sampleSlotPresentationRows(forInstrument instrumentIndex: Int) -> [SampleSlotPresentationRow] {
        guard let instrument = instrument(forInstrument: instrumentIndex) else { return [] }
        return SampleSlotPresentationProjection.editableRows(
            instrument: instrument,
            selectedSampleSlot: instrumentIndex == selection.selectedInstrument ? selection.selectedSample : nil
        )
    }

    var canAddEmptyInstrument: Bool {
        nextInstrumentSlot != nil
    }

    var selectedEmptySamplePopulationDestination: SamplePopulationDestination? {
        let instrumentIndex = selection.selectedInstrument
        let sampleIndex = selection.selectedSample - 1
        guard (0..<Self.maximumSampleCountPerInstrument).contains(sampleIndex),
              let instrument = instrumentPalette[instrumentIndex],
              instrument.index == instrumentIndex,
              instrument.samples.count < Self.maximumSampleCountPerInstrument else { return nil }
        let representedIndices = instrument.samples.map(\.sampleIndex)
        guard representedIndices.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              Set(representedIndices).count == representedIndices.count,
              instrument.samples.allSatisfy({ $0.instrumentIndex == instrumentIndex }),
              instrument.noteSampleMap.map({
                  $0.count == TrackerNoteKeyMap.maximumNoteValue &&
                      $0.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) })
              }) ?? true,
              sampleSlotPresentationRows(forInstrument: instrumentIndex)
                  .first(where: { $0.sampleIndex == sampleIndex })?.isEmptyDestination == true else { return nil }
        return SamplePopulationDestination(instrumentIndex: instrumentIndex, sampleIndex: sampleIndex)
    }

    var canGenerateSineInSelectedEmptySample: Bool {
        selectedEmptySamplePopulationDestination != nil
    }

    var selectedSampleImportDestination: SampleImportDestination? {
        guard let instrument = instrument(forInstrument: selection.selectedInstrument) else { return nil }
        if let sample = instrument.sample(selectedSampleSlot: selection.selectedSample),
           (0..<Self.maximumSampleCountPerInstrument).contains(sample.sampleIndex) {
            return .represented(instrumentIndex: instrument.index, sampleIndex: sample.sampleIndex)
        }
        guard let destination = selectedEmptySamplePopulationDestination else { return nil }
        return .emptyDestination(
            instrumentIndex: destination.instrumentIndex,
            sampleIndex: destination.sampleIndex
        )
    }

    func nextAppendSampleIndex(forInstrument instrumentIndex: Int) -> Int? {
        guard let instrument = instrument(forInstrument: instrumentIndex),
              !instrument.samples.isEmpty,
              instrument.samples.count < Self.maximumSampleCountPerInstrument else { return nil }
        let indices = instrument.samples.map(\.sampleIndex)
        guard Set(indices).count == indices.count,
              indices.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              let highestIndex = indices.max() else { return nil }
        let nextIndex = highestIndex + 1
        return nextIndex < Self.maximumSampleCountPerInstrument ? nextIndex : nil
    }

    func canAppendSample(toInstrument instrumentIndex: Int) -> Bool {
        nextAppendSampleIndex(forInstrument: instrumentIndex) != nil
    }

    var canDuplicateSelectedSample: Bool {
        guard selection.selectedInstrument > 0, selection.selectedSample > 0 else { return false }
        return sampleDuplicationTarget(
            instrumentAt: selection.selectedInstrument - 1,
            sampleAt: selection.selectedSample - 1
        ) != nil
    }

    /// Fills the selected canonical empty identity with deterministic PCM.
    @discardableResult
    mutating func generateSineInSelectedEmptySample() -> Bool {
        guard let destination = selectedEmptySamplePopulationDestination,
              let sample = DeterministicSampleGenerator.sine(
                  instrumentIndex: destination.instrumentIndex,
                  sampleIndex: destination.sampleIndex
              ) else {
            return false
        }
        return populateSelectedEmptySample(sample, destination: destination)
    }

    /// Installs one fully normalized audio candidate at the captured destination without redirecting stale work.
    @discardableResult
    mutating func importAudioSample(
        _ candidate: NormalizedSampleImport,
        destination: SampleImportDestination
    ) -> Bool {
        guard candidate.isValidDocumentSample,
              selectedSampleImportDestination == destination,
              let instrument = instrumentPalette[destination.instrumentIndex] else { return false }

        let imported = candidate.playbackSample(
            instrumentIndex: instrument.index,
            sampleIndex: destination.sampleIndex
        )
        switch destination {
        case let .emptyDestination(instrumentIndex, sampleIndex):
            return populateSelectedEmptySample(
                imported,
                destination: SamplePopulationDestination(
                    instrumentIndex: instrumentIndex,
                    sampleIndex: sampleIndex
                )
            )
        case let .represented(_, sampleIndex):
            guard instrument.samples.contains(where: { $0.sampleIndex == sampleIndex }) else { return false }
            var palette = instrumentPalette
            palette[instrument.index] = PlaybackInstrument(
                index: instrument.index,
                name: instrument.name,
                samples: instrument.samples.map { $0.sampleIndex == sampleIndex ? imported : $0 },
                volumeEnvelope: instrument.volumeEnvelope,
                panningEnvelope: instrument.panningEnvelope,
                autoVibrato: instrument.autoVibrato,
                noteSampleMap: instrument.noteSampleMap
            )
            self = replacingInstrumentPalette(palette, selection: selection)
            return true
        }
    }

    /// Installs one represented sample at the exact selected empty Sxx without compacting identities.
    @discardableResult
    private mutating func populateSelectedEmptySample(
        _ sample: PlaybackSample,
        destination: SamplePopulationDestination
    ) -> Bool {
        guard selectedEmptySamplePopulationDestination == destination,
              let instrument = instrumentPalette[destination.instrumentIndex],
              sample.instrumentIndex == destination.instrumentIndex,
              sample.sampleIndex == destination.sampleIndex,
              Self.isCompleteRepresentedSample(sample) else { return false }

        var samples = instrument.samples
        let insertionIndex = samples.firstIndex { $0.sampleIndex > destination.sampleIndex } ?? samples.endIndex
        samples.insert(sample, at: insertionIndex)
        // A nil map identifies only File New/New Instrument's neutral empty S01;
        // any explicit 96-note map remains byte-for-byte unchanged.
        let initializesNeutralFirstSampleMap = instrument.samples.isEmpty &&
            instrument.noteSampleMap == nil && destination.sampleIndex == 0
        var palette = instrumentPalette
        palette[instrument.index] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: initializesNeutralFirstSampleMap
                ? Array(repeating: 0, count: TrackerNoteKeyMap.maximumNoteValue)
                : instrument.noteSampleMap
        )
        self = replacingInstrumentPalette(palette, selection: selection)
        return true
    }

    private func replacingInstrumentPalette(
        _ palette: [Int: PlaybackInstrument],
        selection: TrackerEditorSelection
    ) -> BlankTrackerDocument {
        BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
    }

    /// Returns the exact selected represented source admitted by the canonical reorder transaction.
    func representedSampleForSlotPermutation(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> PlaybackSample? {
        guard let context = sampleSlotPermutationContext(
            instrumentAt: zeroBasedInstrumentIndex
        ), context.selectedSampleIndex == zeroBasedSampleIndex else { return nil }
        return context.instrument.sample(mappedSampleIndex: zeroBasedSampleIndex)
    }

    private func sampleSlotPermutationContext(
        instrumentAt zeroBasedInstrumentIndex: Int
    ) -> (instrumentIndex: Int, selectedSampleIndex: Int, instrument: PlaybackInstrument)? {
        guard (0..<Self.maximumInstrumentCount).contains(zeroBasedInstrumentIndex) else { return nil }
        let instrumentIndex = zeroBasedInstrumentIndex + 1
        let selectedSampleIndex = selection.selectedSample - 1
        guard selection.selectedInstrument == instrumentIndex,
              (0..<Self.maximumSampleCountPerInstrument).contains(selectedSampleIndex),
              let instrument = instrumentPalette[instrumentIndex],
              instrument.index == instrumentIndex,
              !instrument.samples.isEmpty else { return nil }

        let sampleIndices = instrument.samples.map(\.sampleIndex)
        guard sampleIndices.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              Set(sampleIndices).count == sampleIndices.count,
              instrument.samples.allSatisfy({
                  $0.instrumentIndex == instrumentIndex && Self.isCompleteRepresentedSample($0)
              }),
              let noteSampleMap = instrument.noteSampleMap,
              noteSampleMap.count == TrackerNoteKeyMap.maximumNoteValue,
              noteSampleMap.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }) else {
            return nil
        }
        return (instrumentIndex, selectedSampleIndex, instrument)
    }

    /// Atomically remaps one selected represented instrument across the canonical S01...S16 domain.
    @discardableResult
    mutating func applySampleSlotPermutation(
        _ permutation: SampleSlotPermutation,
        instrumentAt zeroBasedInstrumentIndex: Int
    ) -> Bool {
        guard !permutation.isIdentity,
              let context = sampleSlotPermutationContext(
                  instrumentAt: zeroBasedInstrumentIndex
              ), let noteSampleMap = context.instrument.noteSampleMap else { return false }
        let instrumentIndex = context.instrumentIndex
        let selectedSampleIndex = context.selectedSampleIndex
        let instrument = context.instrument

        let transformedSamples: [PlaybackSample]
        let transformedMap: [Int]
        let transformedSelectedSampleIndex: Int
        do {
            transformedSamples = try instrument.samples.map {
                $0.reidentified(sampleIndex: try permutation.apply(to: $0.sampleIndex))
            }.sorted { $0.sampleIndex < $1.sampleIndex }
            transformedMap = try noteSampleMap.map(permutation.apply(to:))
            transformedSelectedSampleIndex = try permutation.apply(to: selectedSampleIndex)
        } catch {
            return false
        }

        let transformedIndices = transformedSamples.map(\.sampleIndex)
        guard transformedIndices.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              Set(transformedIndices).count == transformedIndices.count,
              transformedSamples.allSatisfy({
                  $0.instrumentIndex == instrumentIndex && Self.isCompleteRepresentedSample($0)
              }),
              transformedMap.count == TrackerNoteKeyMap.maximumNoteValue,
              transformedMap.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              (0..<Self.maximumSampleCountPerInstrument).contains(transformedSelectedSampleIndex) else {
            return false
        }

        var palette = instrumentPalette
        palette[instrumentIndex] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: transformedSamples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: transformedMap
        )
        self = replacingInstrumentPalette(
            palette,
            selection: TrackerEditorSelection(
                selectedInstrument: instrumentIndex,
                selectedSample: transformedSelectedSampleIndex + 1
            )
        )
        return true
    }

    /// Appends one complete represented sample without compacting indices or changing the keymap.
    @discardableResult
    mutating func appendSample(instrumentIndex: Int, sample: PlaybackSample) -> Int? {
        guard selection.selectedInstrument == instrumentIndex,
              let instrument = instrumentPalette[instrumentIndex],
              let sampleIndex = nextAppendSampleIndex(forInstrument: instrumentIndex),
              sample.instrumentIndex == instrumentIndex,
              sample.sampleIndex == sampleIndex,
              Self.isCompleteRepresentedSample(sample) else { return nil }

        var palette = instrumentPalette
        palette[instrumentIndex] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: instrument.samples + [sample],
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: instrument.noteSampleMap
        )
        self = BlankTrackerDocument(
            title: title, songLength: songLength, currentPosition: currentPosition, restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex, tempo: tempo, speed: speed, orderTable: orderTable,
            selection: TrackerEditorSelection(
                selectedInstrument: instrumentIndex,
                selectedSample: sampleIndex + 1
            ),
            instrumentPalette: palette, patterns: patterns
        )
        return sampleIndex
    }

    /// Deep-copies one exact selected represented sample to the next tail identity.
    @discardableResult
    mutating func duplicateSample(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> Int? {
        guard let target = sampleDuplicationTarget(
            instrumentAt: zeroBasedInstrumentIndex,
            sampleAt: zeroBasedSampleIndex
        ) else { return nil }

        let duplicate = target.source.reidentified(sampleIndex: target.newSampleIndex)
        var palette = instrumentPalette
        palette[target.instrument.index] = PlaybackInstrument(
            index: target.instrument.index,
            name: target.instrument.name,
            samples: target.instrument.samples + [duplicate],
            volumeEnvelope: target.instrument.volumeEnvelope,
            panningEnvelope: target.instrument.panningEnvelope,
            autoVibrato: target.instrument.autoVibrato,
            noteSampleMap: target.instrument.noteSampleMap
        )
        self = replacingInstrumentPalette(
            palette,
            selection: TrackerEditorSelection(
                selectedInstrument: target.instrument.index,
                selectedSample: target.newSampleIndex + 1
            )
        )
        return target.newSampleIndex
    }

    private func sampleDuplicationTarget(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> (instrument: PlaybackInstrument, source: PlaybackSample, newSampleIndex: Int)? {
        guard (0..<Self.maximumInstrumentCount).contains(zeroBasedInstrumentIndex),
              (0..<Self.maximumSampleCountPerInstrument).contains(zeroBasedSampleIndex),
              selection.selectedInstrument == zeroBasedInstrumentIndex + 1,
              selection.selectedSample == zeroBasedSampleIndex + 1,
              let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
              instrument.index == zeroBasedInstrumentIndex + 1,
              !instrument.samples.isEmpty,
              instrument.samples.count < Self.maximumSampleCountPerInstrument else { return nil }

        let sampleIndices = instrument.samples.map(\.sampleIndex)
        guard sampleIndices.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              Set(sampleIndices).count == sampleIndices.count,
              instrument.samples.allSatisfy({ $0.instrumentIndex == instrument.index }),
              let noteSampleMap = instrument.noteSampleMap,
              noteSampleMap.count == TrackerNoteKeyMap.maximumNoteValue,
              noteSampleMap.allSatisfy({ (0..<Self.maximumSampleCountPerInstrument).contains($0) }),
              let highestSampleIndex = sampleIndices.max(),
              highestSampleIndex < Self.maximumSampleCountPerInstrument - 1 else { return nil }

        let matches = instrument.samples.filter { $0.sampleIndex == zeroBasedSampleIndex }
        guard matches.count == 1, let source = matches.first else { return nil }
        return (instrument, source, highestSampleIndex + 1)
    }

    func representedSampleForClear(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> PlaybackSample? {
        guard (0..<Self.maximumInstrumentCount).contains(zeroBasedInstrumentIndex),
              (0..<Self.maximumSampleCountPerInstrument).contains(zeroBasedSampleIndex),
              selection.selectedInstrument == zeroBasedInstrumentIndex + 1,
              selection.selectedSample == zeroBasedSampleIndex + 1,
              let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
              instrument.index == zeroBasedInstrumentIndex + 1 else {
            return nil
        }
        let matches = instrument.samples.filter { $0.sampleIndex == zeroBasedSampleIndex }
        guard matches.count == 1, let sample = matches.first,
              sample.instrumentIndex == instrument.index else { return nil }
        return sample
    }

    /// Removes only the selected represented sample identity while preserving its slot references.
    @discardableResult
    mutating func clearSample(
        instrumentAt zeroBasedInstrumentIndex: Int,
        sampleAt zeroBasedSampleIndex: Int
    ) -> Bool {
        guard representedSampleForClear(
            instrumentAt: zeroBasedInstrumentIndex,
            sampleAt: zeroBasedSampleIndex
        ) != nil,
        let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
        let matchingOffset = instrument.samples.firstIndex(where: {
            $0.sampleIndex == zeroBasedSampleIndex
        }) else { return false }

        var samples = instrument.samples
        samples.remove(at: matchingOffset)
        var palette = instrumentPalette
        palette[zeroBasedInstrumentIndex + 1] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: instrument.noteSampleMap
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
        return true
    }

    /// Appends a represented unnamed instrument and selects its empty S01 destination.
    @discardableResult
    mutating func addEmptyInstrument() -> Int? {
        guard let instrumentSlot = nextInstrumentSlot else { return nil }
        var palette = instrumentPalette
        palette[instrumentSlot] = PlaybackInstrument(index: instrumentSlot, samples: [])
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: TrackerEditorSelection(selectedInstrument: instrumentSlot, selectedSample: 1),
            instrumentPalette: palette,
            patterns: patterns
        )
        return instrumentSlot
    }

    mutating func selectInstrument(_ instrumentIndex: Int) {
        guard instrument(forInstrument: instrumentIndex) != nil else { return }
        selection = selection.withSelectedInstrument(
            instrumentIndex,
            availableSampleSlots: sampleSlotPresentationRows(forInstrument: instrumentIndex).map(\.sampleSlot)
        )
    }

    mutating func selectSample(_ sampleIndex: Int) {
        let eligibleSlots = sampleSlotPresentationRows(
            forInstrument: selection.selectedInstrument
        ).map(\.sampleSlot)
        selection = selection
            .withSelectedSample(sampleIndex)
            .clampedToAvailableSampleSlots(eligibleSlots)
    }

    /// Retains later editing focus when its instrument and sample destination remain available.
    mutating func preserveValidSelection(from source: BlankTrackerDocument) {
        let focus = source.selection
        guard instrument(forInstrument: focus.selectedInstrument) != nil else { return }
        selectInstrument(focus.selectedInstrument)
        if sampleSlotPresentationRows(forInstrument: focus.selectedInstrument)
            .contains(where: { $0.sampleSlot == focus.selectedSample }) {
            selectSample(focus.selectedSample)
        }
    }

    /// Selects an existing order position and displays the pattern referenced by that order.
    @discardableResult
    mutating func selectOrderPositionForNavigation(_ orderPosition: Int) -> Bool {
        let effectiveOrderCount = min(max(0, songLength), orderTable.count)
        guard orderPosition >= 0,
              orderPosition < effectiveOrderCount else {
            return false
        }
        let patternIndex = orderTable[orderPosition]
        guard pattern(for: patternIndex) != nil,
              orderPosition != currentPosition || patternIndex != currentPatternIndex else {
            return false
        }
        replaceNavigationState(
            currentPosition: orderPosition,
            currentPatternIndex: patternIndex
        )
        return true
    }

    /// Displays an existing pattern without assigning it to the selected order.
    @discardableResult
    mutating func selectPatternForViewing(_ patternIndex: Int) -> Bool {
        guard patternIndex != currentPatternIndex,
              pattern(for: patternIndex) != nil else {
            return false
        }
        replaceNavigationState(
            currentPosition: currentPosition,
            currentPatternIndex: patternIndex
        )
        return true
    }

    /// Makes the final playback playhead the stopped editable navigation state.
    @discardableResult
    mutating func reconcileNavigationAfterPlaybackStop(
        orderPosition: Int,
        patternIndex: Int
    ) -> Bool {
        let effectiveOrderCount = min(max(0, songLength), orderTable.count)
        guard orderPosition >= 0,
              orderPosition < effectiveOrderCount,
              pattern(for: orderTable[orderPosition]) != nil,
              pattern(for: patternIndex) != nil,
              orderPosition != currentPosition || patternIndex != currentPatternIndex else {
            return false
        }
        replaceNavigationState(
            currentPosition: orderPosition,
            currentPatternIndex: patternIndex
        )
        return true
    }

    /// Carries non-undoable navigation into a content snapshot where it remains valid.
    func preservingValidNavigation(from source: BlankTrackerDocument) -> BlankTrackerDocument {
        let effectiveOrderCount = min(max(0, songLength), orderTable.count)
        let preservedPosition = source.currentPosition >= 0 && source.currentPosition < effectiveOrderCount &&
            pattern(for: orderTable[source.currentPosition]) != nil
            ? source.currentPosition
            : currentPosition
        let preservedPatternIndex = pattern(for: source.currentPatternIndex) != nil
            ? source.currentPatternIndex
            : currentPatternIndex
        var updatedDocument = self
        updatedDocument.replaceNavigationState(
            currentPosition: preservedPosition,
            currentPatternIndex: preservedPatternIndex
        )
        return updatedDocument
    }

    /// Assigns a represented zero-based sample to an inclusive zero-based note range.
    @discardableResult
    mutating func assignSample(
        instrumentIndex: Int,
        sampleIndex: Int,
        lowerNote: Int,
        upperNote: Int
    ) -> Result<SampleKeymapRangeAssignmentOutcome, SampleKeymapRangeEditFailure> {
        guard (0..<Self.maximumInstrumentCount).contains(instrumentIndex) else {
            return .failure(.invalidInstrumentIndex(instrumentIndex))
        }
        guard selection.selectedInstrument == instrumentIndex + 1 else {
            return .failure(.instrumentNotSelected(instrumentIndex))
        }
        guard let instrument = instrumentPalette[instrumentIndex + 1] else {
            return .failure(.instrumentNotRepresented(instrumentIndex))
        }
        guard (0..<Self.maximumSampleCountPerInstrument).contains(sampleIndex) else {
            return .failure(.invalidSampleIndex(sampleIndex))
        }
        guard let sample = instrument.sample(mappedSampleIndex: sampleIndex) else {
            return .failure(.sampleNotRepresented(
                instrumentIndex: instrumentIndex,
                sampleIndex: sampleIndex
            ))
        }
        guard sample.sampleLength > 0, !sample.pcm.isEmpty else {
            return .failure(.emptySampleDestination(
                instrumentIndex: instrumentIndex,
                sampleIndex: sampleIndex
            ))
        }
        let noteCount = TrackerNoteKeyMap.maximumNoteValue
        guard lowerNote <= upperNote,
              (0..<noteCount).contains(lowerNote),
              (0..<noteCount).contains(upperNote) else {
            return .failure(.invalidNoteRange(lowerBound: lowerNote, upperBound: upperNote))
        }
        guard let currentMap = instrument.noteSampleMap, currentMap.count == noteCount else {
            return .failure(.malformedKeymap(
                expectedCount: noteCount,
                actualCount: instrument.noteSampleMap?.count
            ))
        }

        let noteRange = lowerNote...upperNote
        let changedNoteCount = noteRange.reduce(into: 0) { count, noteIndex in
            if currentMap[noteIndex] != sampleIndex { count += 1 }
        }
        let outcome = SampleKeymapRangeAssignmentOutcome(
            instrumentIndex: instrumentIndex,
            sampleIndex: sampleIndex,
            noteRange: noteRange,
            changedNoteCount: changedNoteCount
        )
        guard !outcome.isNoOp else { return .success(outcome) }

        var updatedMap = currentMap
        for noteIndex in noteRange {
            updatedMap[noteIndex] = sampleIndex
        }
        var palette = instrumentPalette
        palette[instrumentIndex + 1] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: instrument.samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: updatedMap
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
        return .success(outcome)
    }

    @discardableResult
    mutating func renameInstrument(at zeroBasedIndex: Int, name: String) -> Bool {
        guard zeroBasedIndex >= 0, zeroBasedIndex < 255 else { return false }
        let instrumentSlot = zeroBasedIndex + 1
        guard let instrument = instrumentPalette[instrumentSlot] else { return false }

        let sanitizedName = EditableXMTextEncoding.sanitizedInstrumentName(name)
        guard instrument.name != sanitizedName else { return false }

        var updatedPalette = instrumentPalette
        updatedPalette[instrumentSlot] = instrument.withName(sanitizedName)
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: updatedPalette,
            patterns: patterns
        )
        return true
    }

    @discardableResult
    mutating func setSampleVolume(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, volume: UInt8) -> Bool {
        guard volume <= PlaybackSample.xmMaximumVolume,
              (0..<255).contains(zeroBasedInstrumentIndex),
              (0..<255).contains(zeroBasedSampleIndex),
              let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
              let sampleStorageIndex = instrument.samples.firstIndex(where: {
                  $0.sampleIndex == zeroBasedSampleIndex && $0.sampleLength > 0 && !$0.pcm.isEmpty
              }),
              instrument.samples[sampleStorageIndex].xmVolume != volume else {
            return false
        }

        var samples = instrument.samples
        samples[sampleStorageIndex] = samples[sampleStorageIndex].withVolume(volume)
        var palette = instrumentPalette
        palette[zeroBasedInstrumentIndex + 1] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: instrument.noteSampleMap
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
        return true
    }

    @discardableResult
    mutating func setSampleRelativeNote(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, relativeNote: Int) -> Bool {
        guard PlaybackSample.xmRelativeNoteRange.contains(relativeNote),
              (0..<255).contains(zeroBasedInstrumentIndex),
              (0..<255).contains(zeroBasedSampleIndex),
              let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
              let sampleStorageIndex = instrument.samples.firstIndex(where: {
                  $0.sampleIndex == zeroBasedSampleIndex && $0.sampleLength > 0 && !$0.pcm.isEmpty
              }),
              instrument.samples[sampleStorageIndex].relativeNote != relativeNote else {
            return false
        }

        var samples = instrument.samples
        samples[sampleStorageIndex] = samples[sampleStorageIndex].withRelativeNote(relativeNote)
        var palette = instrumentPalette
        palette[zeroBasedInstrumentIndex + 1] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: instrument.noteSampleMap
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
        return true
    }

    @discardableResult
    mutating func setSampleFinetune(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, finetune: Int) -> Bool {
        guard PlaybackSample.xmFinetuneRange.contains(finetune),
              (0..<255).contains(zeroBasedInstrumentIndex),
              (0..<255).contains(zeroBasedSampleIndex),
              let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
              let sampleStorageIndex = instrument.samples.firstIndex(where: {
                  $0.sampleIndex == zeroBasedSampleIndex && $0.sampleLength > 0 && !$0.pcm.isEmpty
              }),
              instrument.samples[sampleStorageIndex].finetune != finetune else {
            return false
        }

        var samples = instrument.samples
        samples[sampleStorageIndex] = samples[sampleStorageIndex].withFinetune(finetune)
        var palette = instrumentPalette
        palette[zeroBasedInstrumentIndex + 1] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: instrument.noteSampleMap
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
        return true
    }

    @discardableResult
    mutating func setSamplePanning(instrumentAt zeroBasedInstrumentIndex: Int, sampleAt zeroBasedSampleIndex: Int, panning: UInt8) -> Bool {
        guard (0..<255).contains(zeroBasedInstrumentIndex),
              (0..<255).contains(zeroBasedSampleIndex),
              let instrument = instrumentPalette[zeroBasedInstrumentIndex + 1],
              let sampleStorageIndex = instrument.samples.firstIndex(where: {
                  $0.sampleIndex == zeroBasedSampleIndex && $0.sampleLength > 0 && !$0.pcm.isEmpty
              }),
              instrument.samples[sampleStorageIndex].panning != panning else {
            return false
        }

        var samples = instrument.samples
        samples[sampleStorageIndex] = samples[sampleStorageIndex].withPanning(panning)
        var palette = instrumentPalette
        palette[zeroBasedInstrumentIndex + 1] = PlaybackInstrument(
            index: instrument.index,
            name: instrument.name,
            samples: samples,
            volumeEnvelope: instrument.volumeEnvelope,
            panningEnvelope: instrument.panningEnvelope,
            autoVibrato: instrument.autoVibrato,
            noteSampleMap: instrument.noteSampleMap
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: currentPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: palette,
            patterns: patterns
        )
        return true
    }

    mutating func enterNote(
        trackerKey: Character,
        octave: Int,
        row: Int,
        channel: Int,
        patternIndex: Int? = nil
    ) -> Bool {
        let targetPatternIndex = patternIndex ?? currentPatternIndex
        guard let storageIndex = patterns.firstIndex(where: { $0.index == targetPatternIndex }),
              patterns[storageIndex].rows.indices.contains(row),
              patterns[storageIndex].rows[row].indices.contains(channel),
              let note = TrackerNoteKeyMap.noteValue(forTrackerKey: trackerKey, octave: octave) else {
            return false
        }

        setNoteValue(
            note,
            instrument: selectedInstrumentForNoteEntry(),
            row: row,
            channel: channel,
            storageIndex: storageIndex
        )
        return true
    }

    mutating func enterKeyOff(row: Int, channel: Int, patternIndex: Int? = nil) -> Bool {
        let targetPatternIndex = patternIndex ?? currentPatternIndex
        guard let storageIndex = patterns.firstIndex(where: { $0.index == targetPatternIndex }),
              patterns[storageIndex].rows.indices.contains(row),
              patterns[storageIndex].rows[row].indices.contains(channel) else {
            return false
        }

        setNoteValue(
            TrackerNoteKeyMap.keyOffNoteValue,
            instrument: 0,
            row: row,
            channel: channel,
            storageIndex: storageIndex
        )
        return true
    }

    mutating func clearNote(row: Int, channel: Int, patternIndex: Int? = nil) -> Bool {
        clearField(.note, row: row, channel: channel, patternIndex: patternIndex)
    }

    mutating func clearField(_ field: EditablePatternCellField, row: Int, channel: Int, patternIndex: Int? = nil) -> Bool {
        editField(field, byte: nil, row: row, channel: channel, patternIndex: patternIndex)
    }

    /// Replaces the exact field byte. A nil byte clears the field using its normal Clear behavior.
    mutating func editField(
        _ field: EditablePatternCellField, byte: UInt8?, row: Int, channel: Int, patternIndex: Int?
    ) -> Bool {
        let targetPatternIndex = patternIndex ?? currentPatternIndex
        guard let storageIndex = patterns.firstIndex(where: { $0.index == targetPatternIndex }),
              patterns[storageIndex].rows.indices.contains(row),
              patterns[storageIndex].rows[row].indices.contains(channel) else {
            return false
        }

        let cell = patterns[storageIndex].rows[row][channel]
        guard let updated = cell.editing(field, byte: byte) else { return false }
        if cell != updated {
            patterns[storageIndex].rows[row][channel] = updated
        }
        return true
    }

    mutating func clearCurrentPattern(patternIndex: Int? = nil) -> Bool {
        let targetPatternIndex = patternIndex ?? currentPatternIndex
        guard let storageIndex = patterns.firstIndex(where: { $0.index == targetPatternIndex }) else {
            return false
        }

        let pattern = patterns[storageIndex]
        patterns[storageIndex] = Self.makeEmptyPattern(
            index: pattern.index,
            rowCount: pattern.rowCount,
            channels: pattern.channels
        )
        return true
    }

    mutating func duplicateCurrentPatternForEditing(patternIndex: Int? = nil) -> Bool {
        let targetPatternIndex = patternIndex ?? currentPatternIndex
        guard let sourcePattern = pattern(for: targetPatternIndex),
              let newPatternIndex = nextUnusedPatternIndex() else {
            return false
        }

        let duplicatedPattern = XMPatternData(
            index: newPatternIndex,
            rowCount: sourcePattern.rowCount,
            channels: sourcePattern.channels,
            rows: sourcePattern.rows
        )
        var updatedPatterns = patterns
        updatedPatterns.append(duplicatedPattern)
        updatedPatterns.sort { $0.index < $1.index }

        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: newPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: instrumentPalette,
            patterns: updatedPatterns
        )
        return true
    }

    mutating func assignPatternToSelectedOrder(_ patternIndex: Int) -> Bool {
        guard pattern(for: patternIndex) != nil else {
            return false
        }
        let effectiveOrderCount = min(max(0, songLength), orderTable.count)
        guard currentPosition >= 0,
              currentPosition < effectiveOrderCount else {
            return false
        }

        var updatedOrderTable = orderTable
        updatedOrderTable[currentPosition] = patternIndex
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: patternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: updatedOrderTable,
            selection: selection,
            instrumentPalette: instrumentPalette,
            patterns: patterns
        )
        return true
    }

    mutating func stepSelectedOrderPattern(delta: Int) -> Bool {
        guard delta != 0 else {
            return false
        }
        let effectiveOrderCount = min(max(0, songLength), orderTable.count)
        guard currentPosition >= 0,
              currentPosition < effectiveOrderCount else {
            return false
        }
        let selectedPatternIndex = orderTable[currentPosition]
        let allocatedPatternIndices = Array(Set(patterns.map(\.index))).sorted()
        guard allocatedPatternIndices.contains(selectedPatternIndex) else {
            return false
        }

        let targetPatternIndex: Int?
        if delta < 0 {
            targetPatternIndex = allocatedPatternIndices.last { $0 < selectedPatternIndex }
        } else {
            targetPatternIndex = allocatedPatternIndices.first { $0 > selectedPatternIndex }
        }
        guard let targetPatternIndex else {
            return false
        }
        return assignPatternToSelectedOrder(targetPatternIndex)
    }

    mutating func createBlankPatternAndSelectForEditing() -> Bool {
        guard let newPatternIndex = nextUnusedPatternIndex() else {
            return false
        }

        let sourcePattern = pattern
        let newPattern = Self.makeEmptyPattern(
            index: newPatternIndex,
            rowCount: sourcePattern.rowCount,
            channels: sourcePattern.channels
        )
        var updatedPatterns = patterns
        updatedPatterns.append(newPattern)
        updatedPatterns.sort { $0.index < $1.index }

        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: currentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: newPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: instrumentPalette,
            patterns: updatedPatterns
        )
        return true
    }

    mutating func insertOrderAfterSelected() -> Bool {
        let effectiveOrderTable = Array(orderTable.prefix(min(max(0, songLength), orderTable.count)))
        guard effectiveOrderTable.indices.contains(currentPosition),
              let patternIndex = safeExistingPatternIndex(preferredPatternIndex: effectiveOrderTable[currentPosition]) else {
            return false
        }

        var updatedOrderTable = effectiveOrderTable
        let insertedPosition = currentPosition + 1
        updatedOrderTable.insert(patternIndex, at: insertedPosition)
        replaceOrderState(orderTable: updatedOrderTable, currentPosition: insertedPosition, currentPatternIndex: patternIndex)
        return true
    }

    mutating func duplicateSelectedOrder() -> Bool {
        let effectiveOrderTable = Array(orderTable.prefix(min(max(0, songLength), orderTable.count)))
        guard effectiveOrderTable.indices.contains(currentPosition) else {
            return false
        }
        let patternIndex = effectiveOrderTable[currentPosition]
        guard pattern(for: patternIndex) != nil else {
            return false
        }

        var updatedOrderTable = effectiveOrderTable
        let duplicatedPosition = currentPosition + 1
        updatedOrderTable.insert(patternIndex, at: duplicatedPosition)
        replaceOrderState(orderTable: updatedOrderTable, currentPosition: duplicatedPosition, currentPatternIndex: patternIndex)
        return true
    }

    mutating func moveSelectedOrderUp() -> Bool {
        let effectiveOrderTable = Array(orderTable.prefix(min(max(0, songLength), orderTable.count)))
        guard effectiveOrderTable.indices.contains(currentPosition),
              currentPosition > 0 else {
            return false
        }
        let patternIndex = effectiveOrderTable[currentPosition]
        guard pattern(for: patternIndex) != nil else {
            return false
        }

        var updatedOrderTable = effectiveOrderTable
        let movedPosition = currentPosition - 1
        updatedOrderTable.swapAt(currentPosition, movedPosition)
        replaceOrderState(orderTable: updatedOrderTable, currentPosition: movedPosition, currentPatternIndex: patternIndex)
        return true
    }

    mutating func moveSelectedOrderDown() -> Bool {
        let effectiveOrderTable = Array(orderTable.prefix(min(max(0, songLength), orderTable.count)))
        guard effectiveOrderTable.indices.contains(currentPosition),
              currentPosition < effectiveOrderTable.count - 1 else {
            return false
        }
        let patternIndex = effectiveOrderTable[currentPosition]
        guard pattern(for: patternIndex) != nil else {
            return false
        }

        var updatedOrderTable = effectiveOrderTable
        let movedPosition = currentPosition + 1
        updatedOrderTable.swapAt(currentPosition, movedPosition)
        replaceOrderState(orderTable: updatedOrderTable, currentPosition: movedPosition, currentPatternIndex: patternIndex)
        return true
    }

    mutating func deleteSelectedOrder() -> Bool {
        let effectiveOrderTable = Array(orderTable.prefix(min(max(0, songLength), orderTable.count)))
        guard effectiveOrderTable.indices.contains(currentPosition) else {
            return false
        }

        guard effectiveOrderTable.count > 1 else {
            guard let patternIndex = safeExistingPatternIndex(preferredPatternIndex: effectiveOrderTable.first) else {
                return false
            }
            guard songLength != 1 ||
                orderTable != [patternIndex] ||
                currentPosition != 0 ||
                currentPatternIndex != patternIndex else {
                return false
            }
            replaceOrderState(orderTable: [patternIndex], currentPosition: 0, currentPatternIndex: patternIndex)
            return true
        }

        var updatedOrderTable = effectiveOrderTable
        updatedOrderTable.remove(at: currentPosition)
        let selectedPosition = min(currentPosition, updatedOrderTable.count - 1)
        guard let patternIndex = safeExistingPatternIndex(preferredPatternIndex: updatedOrderTable[selectedPosition]) else {
            return false
        }
        replaceOrderState(orderTable: updatedOrderTable, currentPosition: selectedPosition, currentPatternIndex: patternIndex)
        return true
    }

    mutating func clearSongData() {
        let currentPattern = pattern
        let blankPattern = Self.makeEmptyPattern(
            index: Self.defaultPatternIndex,
            rowCount: currentPattern.rowCount,
            channels: currentPattern.channels
        )
        self = BlankTrackerDocument(
            title: title,
            songLength: Self.defaultSongLength,
            currentPosition: Self.defaultCurrentPosition,
            restartPosition: restartPosition,
            currentPatternIndex: Self.defaultPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: [Self.defaultPatternIndex],
            selection: selection,
            instrumentPalette: instrumentPalette,
            patterns: [blankPattern]
        )
    }

    private func safeExistingPatternIndex(preferredPatternIndex: Int?) -> Int? {
        let existingPatternIndices = Set(patterns.map(\.index))
        for candidate in [preferredPatternIndex, currentPatternIndex, Self.defaultPatternIndex].compactMap(\.self)
            where existingPatternIndices.contains(candidate) {
            return candidate
        }
        return existingPatternIndices.sorted().first
    }

    private mutating func replaceOrderState(orderTable updatedOrderTable: [Int], currentPosition updatedPosition: Int, currentPatternIndex patternIndex: Int) {
        self = BlankTrackerDocument(
            title: title,
            songLength: updatedOrderTable.count,
            currentPosition: updatedPosition,
            restartPosition: restartPosition,
            currentPatternIndex: patternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: updatedOrderTable,
            selection: selection,
            instrumentPalette: instrumentPalette,
            patterns: patterns
        )
    }

    private mutating func replaceNavigationState(
        currentPosition updatedPosition: Int,
        currentPatternIndex updatedPatternIndex: Int
    ) {
        self = BlankTrackerDocument(
            title: title,
            songLength: songLength,
            currentPosition: updatedPosition,
            restartPosition: restartPosition,
            currentPatternIndex: updatedPatternIndex,
            tempo: tempo,
            speed: speed,
            orderTable: orderTable,
            selection: selection,
            instrumentPalette: instrumentPalette,
            patterns: patterns
        )
    }

    private func nextUnusedPatternIndex() -> Int? {
        let existingPatternIndices = Set(patterns.map(\.index).filter { $0 >= 0 })
        guard let highestPatternIndex = existingPatternIndices.max() else {
            return Self.defaultPatternIndex
        }
        guard highestPatternIndex < Int.max else {
            return nil
        }
        var candidate = highestPatternIndex + 1
        while existingPatternIndices.contains(candidate) {
            guard candidate < Int.max else {
                return nil
            }
            candidate += 1
        }
        return candidate
    }

    private var selectedInstrumentDisplay: ControlPanelSlotDisplay {
        ControlPanelSlotDisplay.instrument(
            slot: selection.selectedInstrument,
            name: instrument(forInstrument: selection.selectedInstrument)?.name
        )
    }

    private var selectedSampleDisplay: ControlPanelSlotDisplay {
        guard let row = sampleSlotPresentationRows(forInstrument: selection.selectedInstrument)
            .first(where: { $0.sampleSlot == selection.selectedSample }) else {
            return ControlPanelSlotDisplay.sample(slot: selection.selectedSample)
        }
        return ControlPanelSlotDisplay.sample(row: row)
    }

    private static func hasUsableInstrumentSamplePalette(_ palette: [Int: PlaybackInstrument]) -> Bool {
        palette.values.contains { instrument in
            instrument.samples.contains { !$0.pcm.isEmpty }
        }
    }

    private static func isCompleteRepresentedSample(_ sample: PlaybackSample) -> Bool {
        guard sample.sampleLength > 0,
              sample.sampleLength == sample.pcm.count,
              sample.sampleLength <= SampleImportResourcePolicy.maximumFrameCount,
              sample.pcm.allSatisfy({ $0.isFinite && (-1...1).contains($0) }),
              sample.volume.isFinite, (0...1).contains(sample.volume),
              sample.baseSampleRate.isFinite, sample.baseSampleRate > 0,
              PlaybackSample.xmRelativeNoteRange.contains(sample.relativeNote),
              PlaybackSample.xmFinetuneRange.contains(sample.finetune),
              sample.sourceBitDepthBits == 8 || sample.sourceBitDepthBits == 16,
              sample.sourceIsSignedPCM == true,
              sample.sourceIsDeltaEncoded == true else { return false }
        if sample.loopType == 0 { return sample.loopStart >= 0 && sample.loopLength >= 0 }
        guard sample.loopType == 1 || sample.loopType == 2,
              sample.loopStart >= 0, sample.loopLength > 0,
              sample.loopStart <= sample.sampleLength - sample.loopLength else { return false }
        return true
    }

    private static func copiedEditablePatterns(from metadata: ParsedModuleMetadata) -> [XMPatternData]? {
        guard metadata.type == "XM" else {
            return nil
        }
        let channelCount = max(1, metadata.channels)
        let sourcePatterns = metadata.xmPatterns.sorted { $0.index < $1.index }
        guard !sourcePatterns.isEmpty else {
            return nil
        }

        let copiedPatterns = sourcePatterns.map { sourcePattern in
            let rows = (0..<max(1, sourcePattern.rowCount)).map { rowIndex -> [XMPatternEventCell] in
                let sourceRow = sourcePattern.rows.indices.contains(rowIndex) ? sourcePattern.rows[rowIndex] : []
                return (0..<channelCount).map { channelIndex in
                    sourceRow.indices.contains(channelIndex) ? sourceRow[channelIndex] : .empty
                }
            }
            return XMPatternData(
                index: max(0, sourcePattern.index),
                rowCount: rows.count,
                channels: channelCount,
                rows: rows
            )
        }
        return copiedPatterns
    }

    private static func copiedOrderTable(from metadata: ParsedModuleMetadata, availablePatterns: [XMPatternData]) -> [Int] {
        let availablePatternIndices = Set(availablePatterns.map(\.index))
        let effectiveOrderTable = metadata.orderTable
            .prefix(max(0, metadata.songLength))
            .filter { availablePatternIndices.contains($0) }
        if !effectiveOrderTable.isEmpty {
            return Array(effectiveOrderTable)
        }
        return [availablePatterns.sorted { $0.index < $1.index }[0].index]
    }

    private static func clampedRestartPosition(_ restartPosition: Int, songLength: Int) -> Int {
        guard songLength > 0 else {
            return defaultRestartPosition
        }
        return min(max(0, restartPosition), songLength - 1)
    }

    private static func sourceOrderPosition(for sourcePatternIndex: Int, in orderTable: [Int]) -> Int {
        orderTable.firstIndex(of: sourcePatternIndex) ?? defaultCurrentPosition
    }

    private static func clampedSelection(
        _ selection: TrackerEditorSelection,
        instrumentPalette: [Int: PlaybackInstrument]
    ) -> TrackerEditorSelection {
        if let instrument = instrumentPalette[selection.selectedInstrument] {
            let rows = SampleSlotPresentationProjection.editableRows(
                instrument: instrument,
                selectedSampleSlot: selection.selectedSample
            )
            return selection.clampedToAvailableSampleSlots(rows.map(\.sampleSlot))
        }
        guard let firstInstrument = instrumentPalette.values
            .sorted(by: { $0.index < $1.index })
            .first else {
            return selection
        }
        let rows = SampleSlotPresentationProjection.editableRows(
            instrument: firstInstrument,
            selectedSampleSlot: nil
        )
        return TrackerEditorSelection(
            selectedInstrument: firstInstrument.index,
            selectedSample: rows.first?.sampleSlot ?? TrackerEditorSelection.defaultSample
        )
    }

    private var nextInstrumentSlot: Int? {
        let highestSlot = max(0, instrumentPalette.keys.max() ?? 0)
        guard highestSlot < Self.maximumInstrumentCount else { return nil }
        return highestSlot + 1
    }

    private func selectedInstrumentForNoteEntry() -> UInt8? {
        guard selection.selectedInstrument > 0,
              selection.selectedInstrument <= Int(UInt8.max),
              instrument(forInstrument: selection.selectedInstrument) != nil else {
            return nil
        }
        return UInt8(selection.selectedInstrument)
    }

    private mutating func setNoteValue(
        _ note: UInt8,
        instrument: UInt8? = nil,
        row: Int,
        channel: Int,
        storageIndex: Int
    ) {
        let cell = patterns[storageIndex].rows[row][channel]
        let updated = XMPatternEventCell(
            note: note,
            instrument: instrument ?? cell.instrument,
            volumeColumn: cell.volumeColumn,
            effectType: cell.effectType,
            effectParam: cell.effectParam
        )
        if cell != updated {
            patterns[storageIndex].rows[row][channel] = updated
        }
    }

    private mutating func replacePattern(_ newValue: XMPatternData) {
        if let storageIndex = patterns.firstIndex(where: { $0.index == newValue.index }) {
            patterns[storageIndex] = newValue
        } else {
            patterns.append(newValue)
            patterns.sort { $0.index < $1.index }
        }
    }
}

private extension XMPatternEventCell {
    func editing(_ field: EditablePatternCellField, byte: UInt8?) -> XMPatternEventCell? {
        let value = byte ?? 0
        switch field {
        case .note:
            guard byte == nil else { return nil }
            return XMPatternEventCell(note: 0, instrument: 0, volumeColumn: volumeColumn, effectType: effectType, effectParam: effectParam)
        case .instrument:
            return XMPatternEventCell(note: note, instrument: value, volumeColumn: volumeColumn, effectType: effectType, effectParam: effectParam)
        case .volume:
            return XMPatternEventCell(note: note, instrument: instrument, volumeColumn: value, effectType: effectType, effectParam: effectParam)
        case .effectType:
            return XMPatternEventCell(note: note, instrument: instrument, volumeColumn: volumeColumn, effectType: value, effectParam: effectParam)
        case .effectParam:
            return XMPatternEventCell(note: note, instrument: instrument, volumeColumn: volumeColumn, effectType: effectType, effectParam: value)
        }
    }
}

enum EditablePlaybackSongBuilder {
    /// Projects the active pattern against the existing song and sample catalog for a live cell edit.
    static func refreshingPattern(_ pattern: XMPatternData, in song: PlaybackSong) -> PlaybackSong {
        var patterns = song.patternsByIndex
        patterns[pattern.index] = playbackPattern(from: pattern)
        return PlaybackSong(
            title: song.title, orders: song.orders, patternsByIndex: patterns,
            instrumentsByIndex: song.instrumentsByIndex, restartOrderIndex: song.restartOrderIndex,
            endBehavior: song.endBehavior, initialTiming: song.initialTiming,
            usesLinearFrequencyTable: song.usesLinearFrequencyTable,
            xmSampleSlotProvenanceByInstrument: song.xmSampleSlotProvenanceByInstrument
        )
    }

    static func build(
        from document: BlankTrackerDocument,
        endBehavior: PlaybackEndBehavior = .stopAtEnd
    ) -> PlaybackSong {
        let sourcePatterns = document.patterns.isEmpty ? [document.pattern] : document.patterns
        let patterns = sourcePatterns.reduce(into: [Int: PlaybackPattern]()) { result, pattern in
            result[pattern.index] = playbackPattern(from: pattern)
        }
        let currentPatternIndex = document.currentPatternIndex
        let fallbackPatternIndex = patterns[currentPatternIndex] != nil
            ? currentPatternIndex
            : patterns.keys.sorted().first ?? BlankTrackerDocument.defaultPatternIndex
        let orderPatternIndices = document.orderTable
            .prefix(max(0, document.songLength))
            .filter { patterns[$0] != nil }
        let playableOrderPatternIndices = orderPatternIndices.isEmpty ? [fallbackPatternIndex] : Array(orderPatternIndices)
        let orders = playableOrderPatternIndices.enumerated().map { orderIndex, patternIndex in
            PlaybackOrderEntry(orderIndex: orderIndex, patternIndex: patternIndex)
        }
        let restartOrderIndex = orders.isEmpty
            ? 0
            : min(max(0, document.restartPosition), orders.count - 1)

        return PlaybackSong(
            title: document.title,
            orders: orders,
            patternsByIndex: patterns,
            instrumentsByIndex: document.instrumentPalette,
            restartOrderIndex: restartOrderIndex,
            endBehavior: endBehavior,
            initialTiming: PlaybackTiming(
                speed: document.speed > 0 ? document.speed : PlaybackTiming.xmDefault.speed,
                bpm: document.tempo > 0 ? document.tempo : PlaybackTiming.xmDefault.bpm
            ),
            usesLinearFrequencyTable: true,
            xmSampleSlotProvenanceByInstrument: document.instrumentPalette.mapValues { instrument in
                // Canonical editable empties have the writer's all-zero header semantics.
                // This playback projection retains no loaded-source metadata in the document.
                guard let map = instrument.noteSampleMap, map.count == 96,
                      map.allSatisfy({ (0..<16).contains($0) }) else { return [] }
                return Set(map).sorted().filter { instrument.sample(mappedSampleIndex: $0) == nil }.map {
                    XMSourceSampleSlotProvenance(sampleIndex: $0, decodedPayloadLength: 0, isCanonicalEmptySlotHeader: true)
                }
            }
        )
    }

    private static func playbackPattern(from pattern: XMPatternData) -> PlaybackPattern {
        let rowCount = max(0, pattern.rowCount)
        let widestSourceRow = pattern.rows.map(\.count).max() ?? 0
        let channelCount = max(0, pattern.channels, widestSourceRow)
        let rows = (0..<rowCount).map { rowIndex in
            PlaybackRow(
                index: rowIndex,
                cells: playbackCells(
                    sourceCells: pattern.rows.indices.contains(rowIndex) ? pattern.rows[rowIndex] : [],
                    channelCount: channelCount
                )
            )
        }
        return PlaybackPattern(index: pattern.index, rows: rows)
    }

    private static func playbackCells(sourceCells: [XMPatternEventCell], channelCount: Int) -> [PlaybackCell] {
        (0..<channelCount).map { channelIndex in
            let cell = sourceCells.indices.contains(channelIndex) ? sourceCells[channelIndex] : .empty
            return PlaybackCell(
                note: cell.note,
                instrument: cell.instrument,
                volumeColumn: cell.volumeColumn,
                effectType: cell.effectType,
                effectParam: cell.effectParam
            )
        }
    }
}

struct BlankTrackerControlPanelMetadata: Equatable {
    let songTitle: String
    let songLength: String
    let songPosition: String
    let restartPosition: String
    let patternRowCount: String
    let channelCount: String
    let selectedInstrumentDisplay: String
    let selectedInstrumentTooltip: String
    let selectedSampleDisplay: String
    let selectedSampleTooltip: String
    let tempo: String
    let speed: String
    let songPositionValue: Int
    let maximumSongPosition: Int
    let isSongPositionEnabled: Bool
    let isPatternControlsEnabled: Bool
    let areInstrumentPlaceholdersEnabled: Bool
}
