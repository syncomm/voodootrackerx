import Foundation

struct PlaybackSongSyntheticDiagnostics: Equatable {
    let requestedStartOrderIndex: Int
    let requestedOrderCount: Int
    let sampleRate: Double
    let initialSpeed: Int
    let initialBPM: Int
    let usesLinearFrequencyTable: Bool
    let syntheticRowCount: Int
    let adaptedOrders: [PlaybackSongSyntheticOrderDiagnostic]
    let rowMappings: [PlaybackSongSyntheticRowMapping]
    let rowTiming: [PlaybackSongSyntheticRowTimingDiagnostic]
    let timingChanges: [PlaybackSongSyntheticTimingChangeDiagnostic]
    let traversalDiagnostics: [PlaybackSongSyntheticTraversalDiagnostic]
    let traversalPathLength: Int
    let traversalStopReason: PlaybackSongSyntheticTraversalStopReason
    let traversalGuardHit: Bool
    let effectCommandDiagnostics: [PlaybackSongSyntheticEffectCommandDiagnostic]
    let rowDiagnostics: [PlaybackSongSyntheticRowDiagnostic]
    let volumeColumnMappings: [PlaybackSongSyntheticVolumeColumnMapping]
    var voiceStateUpdates: [PlaybackSongSyntheticVoiceStateUpdateDiagnostic]
    let sampleOffsetEffects: [PlaybackSongSyntheticSampleOffsetDiagnostic]
    let setFinetuneEffects: [PlaybackSongSyntheticSetFinetuneDiagnostic]
    let envelopePositionEffects: [PlaybackSongSyntheticEnvelopePositionDiagnostic]
    let noteCutEffects: [PlaybackSongSyntheticNoteCutDiagnostic]
    let noteDelayEffects: [PlaybackSongSyntheticNoteDelayDiagnostic]
    let retriggerEffects: [PlaybackSongSyntheticRetriggerDiagnostic]
    let tonePortamentoEffects: [PlaybackSongSyntheticTonePortamentoDiagnostic]
    let portamentoSlideEffects: [PlaybackSongSyntheticPortamentoSlideDiagnostic]
    var finePortamentoUpEffects: [PlaybackSongSyntheticFinePortamentoUpDiagnostic]
    var finePortamentoDownEffects: [PlaybackSongSyntheticFinePortamentoDownDiagnostic]
    var extraFinePortamentoEffects: [PlaybackSongSyntheticExtraFinePortamentoDiagnostic]
    let arpeggioEffects: [PlaybackSongSyntheticArpeggioDiagnostic]
    let vibratoControlEffects: [PlaybackSongSyntheticVibratoControlDiagnostic]
    var vibratoEffects: [PlaybackSongSyntheticVibratoDiagnostic]
    let keyOffEvents: [PlaybackSongSyntheticKeyOffDiagnostic]
    let eventMappings: [PlaybackSongSyntheticEventMapping]
    let ignoredCells: PlaybackSongIgnoredCells
    let deferredCellFields: [PlaybackSongSyntheticDeferredCellField]
    let eventCoverage: PlaybackSongSyntheticEventCoverageSummary

    var emittedRowCount: Int {
        rowMappings.count
    }

    var emittedEventCount: Int {
        eventMappings.count
    }

    var ignoredCellCount: Int {
        ignoredCells.count
    }

    var emptyOrSkippedRowCount: Int {
        rowDiagnostics.filter { $0.emittedEventCount == 0 }.count
    }

    var ignoredEffectFieldCount: Int {
        deferredCellFields.filter { $0.field == .effect }.count
    }

    var ignoredVolumeColumnFieldCount: Int {
        deferredCellFields.filter { $0.field == .volumeColumn }.count
    }

    var sampleOffsetEffectCount: Int {
        sampleOffsetEffects.count
    }

    var setFinetuneEffectCount: Int {
        setFinetuneEffects.count
    }

    var envelopePositionEffectCount: Int {
        envelopePositionEffects.count
    }

    var noteCutEffectCount: Int {
        noteCutEffects.count
    }

    var noteDelayEffectCount: Int {
        noteDelayEffects.count
    }

    var retriggerEffectCount: Int {
        retriggerEffects.count
    }

    var tonePortamentoEffectCount: Int {
        tonePortamentoEffects.count
    }

    var portamentoSlideEffectCount: Int {
        portamentoSlideEffects.count
    }

    var finePortamentoUpEffectCount: Int {
        finePortamentoUpEffects.count
    }

    var finePortamentoDownEffectCount: Int {
        finePortamentoDownEffects.count
    }

    var extraFinePortamentoEffectCount: Int {
        extraFinePortamentoEffects.count
    }

    var arpeggioEffectCount: Int {
        arpeggioEffects.count
    }

    var vibratoEffectCount: Int {
        vibratoEffects.count
    }

    var vibratoControlEffectCount: Int {
        vibratoControlEffects.count
    }

    var traversalHazardSummary: PlaybackSongSyntheticTraversalHazardSummary {
        PlaybackSongSyntheticTraversalHazardSummary(effectCommandDiagnostics: effectCommandDiagnostics)
    }

    var traversalSummary: PlaybackSongSyntheticTraversalSummary {
        PlaybackSongSyntheticTraversalSummary(
            pathLength: traversalPathLength,
            stopReason: traversalStopReason,
            guardHit: traversalGuardHit,
            diagnostics: traversalDiagnostics
        )
    }
}

enum PlaybackSongSyntheticSkipReason: String, Equatable, Hashable {
    case emptyCell = "empty_cell"
    case noteOffKeyOffOnly = "note_off_key_off_only"
    case invalidNote = "invalid_note"
    case missingInstrument = "missing_instrument"
    case unknownInstrument = "unknown_instrument"
    case instrumentHasNoPlayableSample = "instrument_has_no_playable_sample"
    case samplePCMEmpty = "sample_pcm_empty"
    case sampleOffsetOutOfRange = "sample_offset_out_of_range"
    case unsupportedSampleMapKeymapBehavior = "unsupported_sample_map_keymap_behavior"
    case noSelectedSampleForNote = "no_selected_sample_for_note"
    case eventOutsideBoundedRowRange = "event_outside_bounded_row_range"
    case eventCapacityLimit = "event_capacity_limit"
    case cMixerVoiceCapacityLimit = "c_mixer_voice_capacity_limit"
    case unsupportedDeferredEffectInteraction = "unsupported_deferred_effect_interaction"
    case instrumentOnly = "instrument_only"
    case unknown = "unknown"
}

enum PlaybackSongSyntheticSampleSelectionMethod: String, Equatable {
    case sampleMap = "sample_map"
    case firstPlayableFallback = "first_playable_fallback"
    case fallbackAfterInvalidMap = "fallback_after_invalid_map"
    case skippedNoValidSample = "skipped_no_valid_sample"
}

struct PlaybackSongSyntheticSkipReasonCount: Equatable {
    let reason: PlaybackSongSyntheticSkipReason
    let count: Int
}

struct PlaybackSongSyntheticEventCoverageSummary: Equatable {
    let totalCellsVisited: Int
    let emptyCells: Int
    let normalNoteCells: Int
    let noteOffCells: Int
    let invalidNoteCells: Int
    let instrumentOnlyCells: Int
    let noteWithInstrumentCells: Int
    let noteWithMissingOrZeroInstrumentCells: Int
    let scheduledNoteEvents: Int
    let skippedNoteEvents: Int
    let skippedNoteOffEventsNoActiveVoice: Int
    let ignoredOrDeferredCells: Int
    let sampleMapSelectionEvents: Int
    let firstPlayableSampleFallbackEvents: Int
    let fallbackAfterInvalidSampleMapEvents: Int
    let skippedNoValidSampleEvents: Int
    let sampleMapKeymapDeferredEvents: Int
    let eventOutsideBoundedRowRangeCount: Int
    let eventCapacityLimitCount: Int
    let cMixerVoiceCapacityLimitCount: Int
    let skipReasonCounts: [PlaybackSongSyntheticSkipReasonCount]
}

extension PlaybackSongSyntheticEventCoverageSummary {
    func reportingCMixerVoiceCapacityRejections(_ rejectedCount: Int) -> PlaybackSongSyntheticEventCoverageSummary {
        let safeRejectedCount = max(0, rejectedCount)
        guard safeRejectedCount > 0 else {
            return self
        }
        return PlaybackSongSyntheticEventCoverageSummary(
            totalCellsVisited: totalCellsVisited,
            emptyCells: emptyCells,
            normalNoteCells: normalNoteCells,
            noteOffCells: noteOffCells,
            invalidNoteCells: invalidNoteCells,
            instrumentOnlyCells: instrumentOnlyCells,
            noteWithInstrumentCells: noteWithInstrumentCells,
            noteWithMissingOrZeroInstrumentCells: noteWithMissingOrZeroInstrumentCells,
            scheduledNoteEvents: scheduledNoteEvents,
            skippedNoteEvents: skippedNoteEvents,
            skippedNoteOffEventsNoActiveVoice: skippedNoteOffEventsNoActiveVoice,
            ignoredOrDeferredCells: ignoredOrDeferredCells,
            sampleMapSelectionEvents: sampleMapSelectionEvents,
            firstPlayableSampleFallbackEvents: firstPlayableSampleFallbackEvents,
            fallbackAfterInvalidSampleMapEvents: fallbackAfterInvalidSampleMapEvents,
            skippedNoValidSampleEvents: skippedNoValidSampleEvents,
            sampleMapKeymapDeferredEvents: sampleMapKeymapDeferredEvents,
            eventOutsideBoundedRowRangeCount: eventOutsideBoundedRowRangeCount,
            eventCapacityLimitCount: eventCapacityLimitCount,
            cMixerVoiceCapacityLimitCount: cMixerVoiceCapacityLimitCount + safeRejectedCount,
            skipReasonCounts: mergingSkipReason(.cMixerVoiceCapacityLimit, count: safeRejectedCount)
        )
    }

    private func mergingSkipReason(
        _ reason: PlaybackSongSyntheticSkipReason,
        count: Int
    ) -> [PlaybackSongSyntheticSkipReasonCount] {
        var merged = skipReasonCounts.reduce(into: [PlaybackSongSyntheticSkipReason: Int]()) { partialResult, item in
            partialResult[item.reason, default: 0] += item.count
        }
        merged[reason, default: 0] += count
        return merged
            .map { PlaybackSongSyntheticSkipReasonCount(reason: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count {
                    return lhs.count > rhs.count
                }
                return lhs.reason.rawValue < rhs.reason.rawValue
            }
    }
}

extension PlaybackSongSyntheticDiagnostics {
    func replacingEventCoverage(
        _ eventCoverage: PlaybackSongSyntheticEventCoverageSummary
    ) -> PlaybackSongSyntheticDiagnostics {
        PlaybackSongSyntheticDiagnostics(
            requestedStartOrderIndex: requestedStartOrderIndex,
            requestedOrderCount: requestedOrderCount,
            sampleRate: sampleRate,
            initialSpeed: initialSpeed,
            initialBPM: initialBPM,
            usesLinearFrequencyTable: usesLinearFrequencyTable,
            syntheticRowCount: syntheticRowCount,
            adaptedOrders: adaptedOrders,
            rowMappings: rowMappings,
            rowTiming: rowTiming,
            timingChanges: timingChanges,
            traversalDiagnostics: traversalDiagnostics,
            traversalPathLength: traversalPathLength,
            traversalStopReason: traversalStopReason,
            traversalGuardHit: traversalGuardHit,
            effectCommandDiagnostics: effectCommandDiagnostics,
            rowDiagnostics: rowDiagnostics,
            volumeColumnMappings: volumeColumnMappings,
            voiceStateUpdates: voiceStateUpdates,
            sampleOffsetEffects: sampleOffsetEffects,
            setFinetuneEffects: setFinetuneEffects,
            envelopePositionEffects: envelopePositionEffects,
            noteCutEffects: noteCutEffects,
            noteDelayEffects: noteDelayEffects,
            retriggerEffects: retriggerEffects,
            tonePortamentoEffects: tonePortamentoEffects,
            portamentoSlideEffects: portamentoSlideEffects,
            finePortamentoUpEffects: finePortamentoUpEffects,
            finePortamentoDownEffects: finePortamentoDownEffects,
            extraFinePortamentoEffects: extraFinePortamentoEffects,
            arpeggioEffects: arpeggioEffects,
            vibratoControlEffects: vibratoControlEffects,
            vibratoEffects: vibratoEffects,
            keyOffEvents: keyOffEvents,
            eventMappings: eventMappings,
            ignoredCells: ignoredCells,
            deferredCellFields: deferredCellFields,
            eventCoverage: eventCoverage
        )
    }
}

extension PlaybackSongSyntheticPlan {
    func replacingEventCoverage(_ eventCoverage: PlaybackSongSyntheticEventCoverageSummary) -> PlaybackSongSyntheticPlan {
        var result = PlaybackSongSyntheticPlan(
            timingConfig: timingConfig,
            pattern: pattern,
            diagnostics: diagnostics.replacingEventCoverage(eventCoverage),
            canonicalTickClock: canonicalTickClock,
            selectionDispatchFacts: selectionDispatchFacts,
            instrumentAutovibratoClock: instrumentAutovibratoClock,
            instrumentAutovibratoRequests: instrumentAutovibratoRequests,
            instrumentAutovibratoInitialHoldEventIndices: instrumentAutovibratoInitialHoldEventIndices,
            semanticPitchProjection: semanticPitchProjection,
            heldPitchProvenance: heldPitchProvenance,
            nativePitchWriterSpans: nativePitchWriterSpans,
            g23ChildlessPitchInvocations: g23ChildlessPitchInvocations,
            rowExitProvenance: rowExitProvenance,
            rowEntryTriggerResetFacts: rowEntryTriggerResetFacts,
            delayedInstrumentResetFacts: delayedInstrumentResetFacts,
            noteOnlyEventIndices: noteOnlyEventIndices, coldReleasedEventIndices: coldReleasedEventIndices,
            playbackStateEvents: playbackStateEvents,
            xmEnvelopeTimeline: xmEnvelopeTimeline,
            xmAudibleTimeline: xmAudibleTimeline,
            xmEmptyRoutes: xmEmptyRoutes, xmInstrumentSelections: xmInstrumentSelections,
            initialHeldPitchEventIndices: initialHeldPitchEventIndices
        )
        result.$xmChannelRows = $xmChannelRows
        return result
    }
}

struct PlaybackSongSyntheticOrderDiagnostic: Equatable {
    enum Status: Equatable {
        case adapted
        case invalidOrder
        case missingPattern
    }

    let requestedOrderIndex: Int
    let patternIndex: Int?
    let syntheticStartRow: Int
    let rowCount: Int
    let status: Status
}

struct PlaybackSongSyntheticRowMapping: Equatable {
    let source: PlaybackPosition
    let syntheticRow: Int
}

struct PlaybackSongSyntheticRowDiagnostic: Equatable {
    let source: PlaybackPosition
    let syntheticRow: Int
    let cellCount: Int
    let emittedEventCount: Int
    let ignoredCellCount: Int
}

struct PlaybackSongSyntheticRowTimingDiagnostic: Equatable {
    let source: PlaybackPosition
    let syntheticRow: Int
    let rowStartExactFrame: Double
    let rowEndExactFrame: Double
    let rowStartFrame: Int
    let rowDurationFrames: Int
    let effectiveSpeed: Int
    let effectiveBPM: Int
    var patternDelayCycles: Int = 0
    var actualTickCount: Int { effectiveSpeed * (patternDelayCycles + 1) }
}

struct PlaybackSongSyntheticKeyOffDiagnostic: Equatable {
    enum Reason: Equatable {
        case releasedActiveVoice
        case releasedSilentChannel
        case noActiveVoice
        case outOfRowNoOp
        case maskedZeroNoOp
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8?
    let effectParam: UInt8?
    let detected: Bool
    let releaseFrame: Int?
    let scheduledFrame: Int?
    let applied: Bool
    let deferred: Bool
    let reason: Reason
    let requestedTick: Int
    let rowSpeed: Int
    let rowBPM: Int
    let activeVoiceFound: Bool
    let activeVoiceReleased: Bool
    let activeEventIndex: Int?
}

struct PlaybackSongSyntheticEnvelopePositionDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case noEnvelope
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let scheduledFrame: Int
    let effectType: UInt8
    let effectParam: UInt8
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let status: Status
    let requestedPosition: Int
    let requestedPositionFrame: Int
    let appliedPositionFrame: Int?
    let clamped: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let volumeEnvelopeStatus: PlaybackSongSyntheticEventMapping.VolumeEnvelopeStatus?
    let sourceVolumeEnvelopePointCount: Int
    let mappedVolumeEnvelopePointCount: Int
    let policy: String
}

struct PlaybackSongSyntheticTimingChangeDiagnostic: Equatable {
    enum Kind: Equatable {
        case speed
        case bpm
        case ignoredF00
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let effectType: UInt8
    let effectParam: UInt8
    let rowStartFrame: Int
    // Legacy diagnostic name retained for JSON compatibility: the effective row
    // after processing the command, now the command's own synthetic row.
    let appliesToSyntheticRowAfter: Int
    let kind: Kind
    let applied: Bool
    let speedBefore: Int
    let bpmBefore: Int
    let speedAfter: Int
    let bpmAfter: Int
}

enum PlaybackSongSyntheticTraversalStopReason: String, Equatable {
    case notStarted = "not_started"
    case selectedRangeEnd = "selected_range_end"
    case songEnd = "song_end"
    case invalidOrder = "invalid_order"
    case missingPattern = "missing_pattern"
    case outOfRange = "out_of_range"
    case traversalGuardHit = "traversal_guard_hit"
}

struct PlaybackSongSyntheticTraversalDiagnostic: Equatable {
    enum Kind: String, Equatable {
        case dxxPatternBreak = "traversal_dxx"
        case bxxPositionJump = "traversal_bxx"
        case e6xPatternLoop = "traversal_e6x"
    }

    enum Status: String, Equatable {
        case applied
        case deferred
        case invalidTarget = "invalid_target"
        case outOfRange = "out_of_range"
        case loopStartMarked = "loop_start_marked"
        case loopTaken = "loop_taken"
        case missingLoopStart = "missing_loop_start"
        case loopLimitHit = "loop_limit_hit"
    }

    let kind: Kind
    let status: Status
    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let effectType: UInt8
    let effectParam: UInt8
    let targetOrderIndex: Int?
    let targetPatternIndex: Int?
    let targetRowIndex: Int?
    let nextOrderIndex: Int?
    let loopStartRowIndex: Int?
    let loopRemaining: Int?
    let loopLimit: Int?
    let combinedWithBxx: Bool
    let combinedWithDxx: Bool
    let policy: String

    var detected: Bool {
        true
    }

    var applied: Bool {
        switch status {
        case .applied, .loopStartMarked, .loopTaken:
            return true
        case .deferred, .invalidTarget, .outOfRange, .missingLoopStart, .loopLimitHit:
            return false
        }
    }

    var invalidTarget: Bool {
        status == .invalidTarget
    }

    var outOfRange: Bool {
        status == .outOfRange
    }

    var loopStartMarked: Bool {
        status == .loopStartMarked
    }

    var loopTaken: Bool {
        status == .loopTaken
    }

    var missingLoopStart: Bool {
        status == .missingLoopStart
    }

    var loopLimitHit: Bool {
        status == .loopLimitHit
    }
}

struct PlaybackSongSyntheticTraversalSummary: Equatable {
    static let firstDiagnosticLimit = 10

    let pathLength: Int
    let stopReason: PlaybackSongSyntheticTraversalStopReason
    let guardHit: Bool
    let appliedTraversalCount: Int
    let dxxDetectedCount: Int
    let dxxAppliedCount: Int
    let dxxInvalidTargetCount: Int
    let dxxOutOfRangeCount: Int
    let bxxDetectedCount: Int
    let bxxAppliedCount: Int
    let bxxOutOfRangeCount: Int
    let e6xDetectedCount: Int
    let e6xLoopStartCount: Int
    let e6xLoopTakenCount: Int
    let e6xMissingStartCount: Int
    let e6xLoopLimitHitCount: Int
    let firstDiagnostics: [PlaybackSongSyntheticTraversalDiagnostic]

    init(
        pathLength: Int,
        stopReason: PlaybackSongSyntheticTraversalStopReason,
        guardHit: Bool,
        diagnostics: [PlaybackSongSyntheticTraversalDiagnostic]
    ) {
        self.pathLength = pathLength
        self.stopReason = stopReason
        self.guardHit = guardHit
        appliedTraversalCount = diagnostics.filter(\.applied).count
        dxxDetectedCount = diagnostics.filter { $0.kind == .dxxPatternBreak }.count
        dxxAppliedCount = diagnostics.filter { $0.kind == .dxxPatternBreak && $0.applied }.count
        dxxInvalidTargetCount = diagnostics.filter { $0.kind == .dxxPatternBreak && $0.invalidTarget }.count
        dxxOutOfRangeCount = diagnostics.filter { $0.kind == .dxxPatternBreak && $0.outOfRange }.count
        bxxDetectedCount = diagnostics.filter { $0.kind == .bxxPositionJump }.count
        bxxAppliedCount = diagnostics.filter { $0.kind == .bxxPositionJump && $0.applied }.count
        bxxOutOfRangeCount = diagnostics.filter { $0.kind == .bxxPositionJump && $0.outOfRange }.count
        e6xDetectedCount = diagnostics.filter { $0.kind == .e6xPatternLoop }.count
        e6xLoopStartCount = diagnostics.filter { $0.kind == .e6xPatternLoop && $0.loopStartMarked }.count
        e6xLoopTakenCount = diagnostics.filter { $0.kind == .e6xPatternLoop && $0.loopTaken }.count
        e6xMissingStartCount = diagnostics.filter { $0.kind == .e6xPatternLoop && $0.missingLoopStart }.count
        e6xLoopLimitHitCount = diagnostics.filter { $0.kind == .e6xPatternLoop && $0.loopLimitHit }.count
        firstDiagnostics = Array(diagnostics.prefix(Self.firstDiagnosticLimit))
    }
}

struct PlaybackSongSyntheticEffectCommandDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case ignoredNoOp
        case deferredUnsupported
        case invalidTarget
        case outOfRange
        case missingLoopStart
        case loopLimitHit
        case unknown
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let effectType: UInt8
    let effectParam: UInt8
    let decodedLabel: String
    let status: Status
    let isTraversalHazard: Bool

    var isBxxPositionJump: Bool {
        effectType == 0x0B
    }

    var isDxxPatternBreak: Bool {
        effectType == 0x0D
    }

    var isEExPatternDelay: Bool {
        effectType == 0x0E && ((effectParam >> 4) & 0x0F) == 0x0E
    }

    var isE6xPatternLoop: Bool {
        effectType == 0x0E && ((effectParam >> 4) & 0x0F) == 0x06
    }

    var isE9xRetrigger: Bool {
        effectType == 0x0E && ((effectParam >> 4) & 0x0F) == 0x09
    }

    var isECxNoteCut: Bool {
        effectType == 0x0E && ((effectParam >> 4) & 0x0F) == 0x0C
    }

    var isEDxNoteDelay: Bool {
        effectType == 0x0E && ((effectParam >> 4) & 0x0F) == 0x0D
    }

    var isFxxTimingChange: Bool {
        effectType == 0x0F
    }

    var isCxxSetVolume: Bool {
        effectType == 0x0C
    }

    var is8xxSetPanning: Bool {
        effectType == 0x08
    }

    var isAxyVolumeSlide: Bool {
        effectType == 0x0A
    }

    var isHxyGlobalVolumeSlide: Bool {
        effectType == 0x11
    }

    var isGxxSetGlobalVolume: Bool {
        effectType == 0x10
    }

    var isPitchModulationDiagnostic: Bool {
        switch effectType {
        case 0x00:
            return effectParam != 0
        case 0x01...0x07:
            return true
        case 0x21:
            return true
        default:
            return false
        }
    }
}

enum PlaybackSongSyntheticVoiceStateUpdateSource: Equatable {
    case volumeColumn
    case effectColumn
    case instrumentState
}

enum PlaybackSongSyntheticVoiceStateUpdateStatus: Equatable {
    case applied
    case ignoredNoOp
    case deferredUnsupported
}

enum PlaybackSongSyntheticVoiceStateUpdateCommand: Equatable {
    case txyTremor(parameter: UInt8, memoryBefore: UInt8, phaseBefore: Int8, phaseAfter: Int8, baseVolume: Int)
    case txyChannelTarget(globalVolume: Int)
    case tremolo(PlaybackSongSyntheticTremoloTick)
    case tremoloControl(value: Int)
    case volumeColumn(PlaybackSongSyntheticVolumeColumnCommand)
    case instrumentDefaultVolume(value: Int)
    case cxxSetVolume(value: Int)
    case keyOffWithoutEnvelope
    case ecxNoteCut
    case effect8xxSetPanning(value: Int)
    case pxyPanningSlide(parameter: UInt8, panningBefore: Double)
    case axyVolumeSlide(up: Int, down: Int)
    case gxxSetGlobalVolume(value: Int)
    case gxxChannelTarget(globalVolume: Int, reason: String)
    case hxyGlobalVolumeSlide(up: Int, down: Int)
    case hxyChannelTarget(globalVolume: Int)
    case eaxFineVolumeSlideUp(amount: Int)
    case ebxFineVolumeSlideDown(amount: Int)
    case effect5xyVolumeSlide(up: Int, down: Int)
    case effect6xyVolumeSlide(up: Int, down: Int)

    var isTremorPublication: Bool {
        switch self { case .txyTremor, .txyChannelTarget: return true; default: return false }
    }

    var label: String {
        switch self {
        case .txyTremor: return "Txy tremor"
        case .txyChannelTarget: return "Txy channel-turn gain target"
        case .tremolo:
            return "7xy tremolo"
        case .tremoloControl:
            return "E7x tremolo control"
        case let .volumeColumn(command):
            return command.name
        case .instrumentDefaultVolume:
            return "instrument default volume"
        case .cxxSetVolume:
            return "Cxx set volume"
        case .keyOffWithoutEnvelope:
            return "key-off without volume envelope"
        case .ecxNoteCut:
            return "ECx zero channel volume"
        case .effect8xxSetPanning:
            return "8xx set panning"
        case .pxyPanningSlide:
            return "Pxy panning slide"
        case .axyVolumeSlide:
            return "Axy volume slide"
        case .gxxSetGlobalVolume:
            return "Gxx set global volume"
        case .gxxChannelTarget:
            return "Gxx channel-turn gain target"
        case .hxyGlobalVolumeSlide:
            return "Hxy global volume slide"
        case .hxyChannelTarget:
            return "Hxy channel-turn gain target"
        case .eaxFineVolumeSlideUp:
            return "EAx fine volume slide up"
        case .ebxFineVolumeSlideDown:
            return "EBx fine volume slide down"
        case .effect5xyVolumeSlide:
            return "5xy tone portamento + volume slide"
        case .effect6xyVolumeSlide:
            return "6xy vibrato + volume slide"
        }
    }
}

struct PlaybackSongSyntheticTremoloTick: Equatable {
    let baseVolume: Int
    let outputVolume: Int
    let sampleVolume: Float?
    let speed: Int
    let depth: Int
    let control: Int
    let phaseBefore: Int
    let phaseAfter: Int
    let vibratoPhase: Int
    let delta: Int
    let clamped: Bool
}

enum PlaybackSongSyntheticGlobalVolumeSlideDirection: String, Equatable {
    case up
    case down
    case none
}

struct PlaybackSongSyntheticVoiceStateUpdateDiagnostic: Equatable {
    func withTremorOrigin(globalVolume: Int) -> Self {
        var result = self
        result.command = .txyChannelTarget(globalVolume: globalVolume)
        return result
    }

    /// T scalar factors belong solely to final-output delivery, including causal G/H refreshes.
    var physicalGainChange: Float? {
        guard !command.isTremorPublication, let before = gainBefore, let after = gainAfter, before != after else { return nil }
        return after
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let scheduledFrame: Int
    let cellNote: UInt8
    let instrumentIndex: Int
    let commandSource: PlaybackSongSyntheticVoiceStateUpdateSource
    var command: PlaybackSongSyntheticVoiceStateUpdateCommand
    let rawVolumeColumn: UInt8?
    let effectType: UInt8?
    let effectParam: UInt8?
    let status: PlaybackSongSyntheticVoiceStateUpdateStatus
    let behavior: PlaybackSongSyntheticVolumeColumnBehavior?
    let targetChannelIndex: Int?
    var activeVoiceUpdated: Bool
    let activeEventIndex: Int?
    let effectiveVolumeBefore: Int?
    let effectiveVolumeAfter: Int?
    let effectivePanBefore: Float?
    let effectivePanAfter: Float?
    let globalVolumeBefore: Int?
    let globalVolumeAfter: Int?
    let globalVolumeMultiplierBefore: Float?
    let globalVolumeMultiplierAfter: Float?
    let globalVolumeSlideDirection: PlaybackSongSyntheticGlobalVolumeSlideDirection?
    let globalVolumeSlideAmount: Int?
    let globalVolumeSlideClamped: Bool?
    let globalVolumeSlideBothNibblesNonzero: Bool?
    let globalVolumeSlidePolicy: String?
    let globalVolumeSlideResolvedParameter: UInt8?
    let volumeSlideRawUpNibble: Int?
    let volumeSlideRawDownNibble: Int?
    let volumeSlideBothNibblesNonzero: Bool?
    let volumeSlidePolicy: String?
    let volumeSlideClamped: Bool?
    let volumeSlideTick0Suppressed: Bool?
    let volumeSlideRowSpeed: Int?
    let effectMemoryReused: Bool
    let effectMemoryMissing: Bool
    let effectMemoryDeferred: Bool
    let memorySource: PlaybackSongSyntheticEffectMemorySource?
    let memoryUnavailableReason: String?
    var gainBefore: Float?
    var gainAfter: Float?
    let panBefore: Float?
    let panAfter: Float?
    // Internal stored-byte projection for semantic targets, independent of G40 conversion.
    var channelPanningValueAfter: Double? = nil

    var applied: Bool {
        status == .applied
    }

    var deferred: Bool {
        status == .deferredUnsupported
    }

    var ignoredAsNoOp: Bool {
        status == .ignoredNoOp
    }

    var hasEmptyNote: Bool {
        cellNote == 0
    }
}

struct PlaybackSongSyntheticTraversalHazardSummary: Equatable {
    static let firstHazardLimit = 10

    let totalBxxPositionJump: Int
    let totalDxxPatternBreak: Int
    let totalE6xPatternLoop: Int
    let totalEExPatternDelay: Int
    let totalFxxSpeedBPM: Int
    let totalE9xRetrigger: Int
    let totalECxNoteCut: Int
    let totalEDxNoteDelay: Int
    let totalOtherECommands: Int
    let totalTraversalHazards: Int
    let likelyIgnoresStructureChangingBehavior: Bool
    let firstTraversalHazards: [PlaybackSongSyntheticEffectCommandDiagnostic]
    let eCommandSubtypeCounts: [PlaybackSongSyntheticECommandSubtypeCount]

    init(effectCommandDiagnostics: [PlaybackSongSyntheticEffectCommandDiagnostic]) {
        totalBxxPositionJump = effectCommandDiagnostics.filter { $0.isBxxPositionJump }.count
        totalDxxPatternBreak = effectCommandDiagnostics.filter { $0.isDxxPatternBreak }.count
        totalE6xPatternLoop = effectCommandDiagnostics.filter { $0.isE6xPatternLoop }.count
        totalEExPatternDelay = effectCommandDiagnostics.filter { $0.isEExPatternDelay }.count
        totalFxxSpeedBPM = effectCommandDiagnostics.filter { $0.isFxxTimingChange }.count
        totalE9xRetrigger = effectCommandDiagnostics.filter { $0.isE9xRetrigger }.count
        totalECxNoteCut = effectCommandDiagnostics.filter { $0.isECxNoteCut }.count
        totalEDxNoteDelay = effectCommandDiagnostics.filter { $0.isEDxNoteDelay }.count
        totalOtherECommands = effectCommandDiagnostics.filter {
            $0.effectType == 0x0E && !$0.isE6xPatternLoop && !$0.isE9xRetrigger && !$0.isEExPatternDelay && !$0.isECxNoteCut && !$0.isEDxNoteDelay
        }.count
        totalTraversalHazards = totalBxxPositionJump + totalDxxPatternBreak + totalE6xPatternLoop + totalEExPatternDelay
        likelyIgnoresStructureChangingBehavior = effectCommandDiagnostics.contains {
            $0.isTraversalHazard && $0.status == .deferredUnsupported
        }
        firstTraversalHazards = Array(effectCommandDiagnostics.filter { $0.isTraversalHazard }.prefix(Self.firstHazardLimit))
        eCommandSubtypeCounts = Self.eCommandSubtypeCounts(from: effectCommandDiagnostics)
    }

    private static func eCommandSubtypeCounts(
        from diagnostics: [PlaybackSongSyntheticEffectCommandDiagnostic]
    ) -> [PlaybackSongSyntheticECommandSubtypeCount] {
        var counts = [String: Int]()
        for diagnostic in diagnostics where diagnostic.effectType == 0x0E {
            counts[diagnostic.decodedLabel, default: 0] += 1
        }
        return counts
            .map { PlaybackSongSyntheticECommandSubtypeCount(label: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count {
                    return lhs.count > rhs.count
                }
                return lhs.label < rhs.label
            }
    }
}

struct PlaybackSongSyntheticECommandSubtypeCount: Equatable {
    let label: String
    let count: Int
}

struct PlaybackSongSyntheticEffectMemorySource: Equatable {
    let source: PlaybackPosition
    let channelIndex: Int
    let effectType: UInt8
    let effectParam: UInt8
}

struct PlaybackSongSyntheticSampleOffsetDiagnostic: Equatable {
    enum Status: Equatable {
        case notPresent
        case applied
        case ignored900NoOp
        case outOfRangeSkipped
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let skipped: Bool
    let outOfRange: Bool
    let computedOffsetFrames: Int
    let appliedOffsetFrames: Int?
    let selectedSampleLength: Int?
    let effectMemoryReused: Bool
    let effectMemoryMissing: Bool
    let effectMemoryDeferred: Bool
    let memorySource: PlaybackSongSyntheticEffectMemorySource?
    let memoryUnavailableReason: String?
}

struct PlaybackSongSyntheticSetFinetuneDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noNoteDeferred
        case noNoteInert
        case noActiveVoice
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let effectMemoryDeferred: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let finetuneNibble: Int
    let sampleFinetune: Int?
    let effectiveFinetune: Int?
    let linearPeriod: Double?
    let linearFrequency: Double?
    let playbackStep: Double?
    let rowSpeed: Int
    let rowBPM: Int
    let policy: String
}

struct PlaybackSongSyntheticNoteCutDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case outOfRowNoOp
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let outOfRow: Bool
    let requestedTick: Int
    let rowSpeed: Int
    let rowBPM: Int
    let scheduledFrame: Int?
    let activeEventIndex: Int?
}

struct PlaybackSongSyntheticNoteDelayDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noNoteDeferred
        case outOfRowNoOp
        case sourceRefused
        case instrumentOnlyStarted
        case instrumentOnlyUnavailable
        case instrumentOnlyNoRetainedNote
        case instrumentOnlyInvalidInstrument
        case instrumentOnlyOutOfRow
        case instrumentOnlyImmediate
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let outOfRow: Bool
    let requestedTick: Int
    let rowSpeed: Int
    let rowBPM: Int
    let originalFrame: Int
    let delayedFrame: Int?
    let eventIndex: Int?
    var rowEntryInstrumentSelected = false
    var retainedNote: UInt8?
    var cachedDefaultVolume: Int?
    var cachedDefaultPan: UInt8?
    var delayedPanningValue: Double?
}

struct PlaybackSongSyntheticRetriggerDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case e90NoRoute
        case e90NoteOff
        case rxyZeroIntervalDeferredToG21
        case rowEntryNotScheduled
        case noActiveVoice
        case outOfRowNoOp
        case counterPending
        case invocationGated
        case uninitializedRxyExcluded
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    var status: Status
    let detected: Bool
    var applied: Bool
    let deferred: Bool
    var ignoredAsNoOp: Bool
    let outOfRow: Bool
    let activeVoiceFound: Bool
    let retriggerIntervalTicks: Int
    let rowSpeed: Int
    let rowBPM: Int
    var retriggerTicks: [Int]
    var retriggerFrames: [Int]
    var retriggerEventIndices: [Int]
    var replacedEventIndices: [Int]
    let volumeModeNibble: Int
    let intervalNibble: Int
    let volumeChangePolicy: String?
    var volumeChangeCount: Int
    var volumeValuesBefore: [Int]
    var volumeValuesAfter: [Int]
    var retriggerGains: [Float]
    let activeEventIndexBefore: Int?
    let selectedSampleIndex: Int?
    let selectedSampleLength: Int?
    let initialSourceFrame: Int?
    let playbackStep: Double?
    let gain: Float?
    let pan: Float?
    let envelopePolicy: String
    var invocations: [PlaybackSongSyntheticRxyInvocation] = []
    // A first source or a coalesced ordinary trigger has no parent to cut.
    var replacementFrames: [Int]? = nil
}

/// One channel-local R invocation, including a gated or source-less execution.
struct PlaybackSongSyntheticRxyInvocation: Equatable {
    let tick: Int
    let frame: Int
    let counterBefore: UInt8
    let counterAfter: UInt8
    let gated: Bool
    let fired: Bool
    let arithmeticApplied: Bool
    let restartAttempted: Bool
    let restartApplied: Bool
    let coalescedWithRowTrigger: Bool
    let semanticOnlyVolumeChange: Bool
    let uninitializedMutationExcluded: Bool
    let eventIndexBefore: Int?
    let eventIndexAfter: Int?
    let instrumentIndex: Int?
    let sampleIndex: Int?
    let volumeBefore: Int
    let volumeAfter: Int
    let outputVolumeBefore: Int
    let outputVolumeAfter: Int
    let panningBefore: Double
    let panningAfter: Double
}

/// Exact modulation in FT2 reference-period units; phases use the unsigned-byte domain.
struct PlaybackSongSyntheticVibratoTick: Equatable {
    let phaseBefore: Int
    let waveformMagnitude: Int
    let waveformSign: Int
    let depth: Int
    let signedReferenceDelta: Int
    let phaseAfter: Int
}

struct PlaybackSongSyntheticTonePortamentoStepUpdate: Equatable {
    let syntheticTick: Int
    let scheduledFrame: Int
    let linearPeriodBefore: Double
    let linearPeriodAfter: Double
    let amigaPeriodBefore: Double?
    let amigaPeriodAfter: Double?
    let playbackStepBefore: Double
    let playbackStepAfter: Double
    let reachedTarget: Bool
    let clamped: Bool
    // Small provenance uses existing alignment padding, keeping the 144-byte child stride.
    let glissandoFinetune: Int8?
    let vibrato: PlaybackSongSyntheticVibratoTick?

    init(
        syntheticTick: Int,
        scheduledFrame: Int,
        linearPeriodBefore: Double,
        linearPeriodAfter: Double,
        amigaPeriodBefore: Double? = nil,
        amigaPeriodAfter: Double? = nil,
        playbackStepBefore: Double,
        playbackStepAfter: Double,
        reachedTarget: Bool,
        clamped: Bool = false,
        glissandoFinetune: Int8? = nil,
        vibrato: PlaybackSongSyntheticVibratoTick? = nil
    ) {
        self.syntheticTick = syntheticTick
        self.scheduledFrame = scheduledFrame
        self.linearPeriodBefore = linearPeriodBefore
        self.linearPeriodAfter = linearPeriodAfter
        self.amigaPeriodBefore = amigaPeriodBefore
        self.amigaPeriodAfter = amigaPeriodAfter
        self.playbackStepBefore = playbackStepBefore
        self.playbackStepAfter = playbackStepAfter
        self.reachedTarget = reachedTarget
        self.clamped = clamped
        self.glissandoFinetune = glissandoFinetune
        self.vibrato = vibrato
    }

    /// Keeps continuous native arithmetic distinct from the ordinary audible writer.
    func audibleNativePeriod(linear: Bool) -> Double? {
        guard let native = linear ? linearPeriodAfter : amigaPeriodAfter else { return nil }
        guard let glissandoFinetune else { return native }
        return PlaybackSongSyntheticAdapter.arpeggioPeriod(native, finetune: Int(glissandoFinetune),
            offset: 0, linear: linear)
    }
}

enum PlaybackSongSyntheticTonePortamentoCommandSource: String, Equatable {
    case effectColumn = "effect_column"
    case volumeColumn = "volume_column"
}

/// Channel-owned period direction, independent of the current source and pitch.
enum PlaybackSongSyntheticTonePortamentoDirection: String, Equatable {
    case none
    case towardLowerPeriod = "toward_lower_period"
    case towardHigherPeriod = "toward_higher_period"

    init(currentPeriod: Double, targetPeriod: Double) {
        self = currentPeriod == targetPeriod ? .none
            : targetPeriod < currentPeriod ? .towardLowerPeriod : .towardHigherPeriod
    }
}

/// Relates only represented Bx + effect-column tone invocations; children keep their causal indices.
struct PlaybackSongBxTonePairs {
    private struct Key: Hashable { let row: Int, channel: Int, generation: Int }
    var byTone = [Int: Int]()
    var vibratoIndices = Set<Int>()

    init(tone: [PlaybackSongSyntheticTonePortamentoDiagnostic], vibrato: [PlaybackSongSyntheticVibratoDiagnostic],
         toneIndices: Range<Int>? = nil, vibratoIndices: Range<Int>? = nil) {
        var candidates = [Key: Int]()
        for index in vibratoIndices ?? vibrato.indices {
            let command = vibrato[index]
            guard command.applied, command.effectType == 3 || command.effectType == 5,
                  let generation = command.activeEventIndex else { continue }
            candidates[Key(row: command.syntheticRow, channel: command.channelIndex, generation: generation)] = index
        }
        guard !candidates.isEmpty else { return }
        for index in toneIndices ?? tone.indices {
            let command = tone[index]
            guard command.applied, command.commandSource == .effectColumn,
                  command.effectType == 3 || command.effectType == 5,
                  let generation = command.activeEventIndex,
                  let paired = candidates[Key(row: command.syntheticRow, channel: command.channelIndex, generation: generation)],
                  vibrato[paired].source == command.source else { continue }
            byTone[index] = paired
            self.vibratoIndices.insert(paired)
        }
    }
}

struct PlaybackSongSyntheticTonePortamentoDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case noTarget
        case noSpeed
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let commandSource: PlaybackSongSyntheticTonePortamentoCommandSource
    let rawVolumeColumn: UInt8?
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let sameCellNote: Bool
    let noteTriggerEventCreated: Bool
    let voiceReplacement: Bool
    let samplePositionReset: Bool
    let instrumentStateUpdated: Bool
    let instrumentIndexBefore: Int?
    let instrumentIndexAfter: Int?
    let sampleSelectedBefore: Int?
    let sampleSelectedAfter: Int?
    let instrumentDefaultVolumeApplied: Bool
    let envelopeReset: Bool
    let envelopeResetModeled: Bool
    let channelVolumeBefore: Int?
    let channelVolumeAfter: Int?
    let gainBefore: Float?
    let gainAfter: Float?
    let noteTargetBefore: UInt8?
    let noteTargetAfter: UInt8?
    let audibleTransientExpected: Bool
    let cMixerReceivesNewVoice: Bool
    let cMixerReceivesOnlyStateUpdates: Bool
    let targetExistsBefore: Bool
    let targetExistsAfter: Bool
    let frequencyTableStatus: PlaybackSongSyntheticEventMapping.FrequencyTableStatus
    let targetNote: UInt8?
    let targetLinearPeriod: Double?
    let targetAmigaPeriod: Double?
    let targetPlaybackStep: Double?
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentAmigaPeriodBefore: Double?
    let currentAmigaPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let portamentoSpeed: Int
    let rowSpeed: Int
    let rowBPM: Int
    var directionBefore: PlaybackSongSyntheticTonePortamentoDirection = .none
    var directionAtExecution: PlaybackSongSyntheticTonePortamentoDirection = .none
    var directionAfter: PlaybackSongSyntheticTonePortamentoDirection = .none
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let policy: String
}

enum PlaybackSongSyntheticPortamentoSlideDirection: String, Equatable {
    case up
    case down
}

struct PlaybackSongSyntheticPortamentoSlideDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case zeroParamEffectMemoryDeferred
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let effectMemoryReused: Bool
    let effectMemoryMissing: Bool
    let effectMemoryDeferred: Bool
    let memorySource: PlaybackSongSyntheticEffectMemorySource?
    let memoryUnavailableReason: String?
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let direction: PlaybackSongSyntheticPortamentoSlideDirection
    let slideAmount: Int
    let frequencyTableStatus: PlaybackSongSyntheticEventMapping.FrequencyTableStatus
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentAmigaPeriodBefore: Double?
    let currentAmigaPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let rowSpeed: Int
    let rowBPM: Int
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let clamped: Bool
    let policy: String
}

/// Separates fine-pitch execution and memory from an admitted source publication.
struct PlaybackSongSyntheticFinePitchExecution: Equatable {
    var memoryValue: Int?
    var memoryOrigin: PlaybackSongSyntheticEffectMemorySource?
    var effectMemoryReused = false
    var cold = false
    var usesLinearFrequencyTable = false
    var canonicalPitchValid = false
    var outputLinearPeriodBefore: Double?
    var outputLinearPeriodAfter: Double?
    var publicationRequested = false
    var sourceEligible = false
    var publicationSuppressionReason: String?
    var coalescedVibratoExit = false
}

struct PlaybackSongSyntheticFinePortamentoUpDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case zeroAmountEffectMemoryDeferred
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let effectMemoryDeferred: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let fineAmount: Int
    let fineAmountNibble: Int
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let rowSpeed: Int
    let rowBPM: Int
    let scheduledFrame: Int?
    let appliedToInitialPlaybackStep: Bool
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let clamped: Bool
    let policy: String
    var execution = PlaybackSongSyntheticFinePitchExecution()
}

struct PlaybackSongSyntheticFinePortamentoDownDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case zeroAmountEffectMemoryDeferred
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let effectMemoryDeferred: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let fineAmount: Int
    let fineAmountNibble: Int
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let rowSpeed: Int
    let rowBPM: Int
    let scheduledFrame: Int?
    let appliedToInitialPlaybackStep: Bool
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let clamped: Bool
    let policy: String
    var execution = PlaybackSongSyntheticFinePitchExecution()
}

struct PlaybackSongSyntheticExtraFinePortamentoDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case zeroAmountEffectMemoryDeferred
        case unsupportedSubcommand
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let effectMemoryDeferred: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let subcommand: Int
    let direction: PlaybackSongSyntheticPortamentoSlideDirection?
    let amount: Int
    let amountNibble: Int
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let rowSpeed: Int
    let rowBPM: Int
    let scheduledFrame: Int?
    let appliedToInitialPlaybackStep: Bool
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let clamped: Bool
    let policy: String
    var execution = PlaybackSongSyntheticFinePitchExecution()
}

struct PlaybackSongSyntheticArpeggioDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let effectMemoryDeferred: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let xSemitoneOffset: Int
    let ySemitoneOffset: Int
    let currentAmigaPeriodBefore: Double?
    let currentAmigaPeriodAfter: Double?
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let rowSpeed: Int
    let rowBPM: Int
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let policy: String
    /// Canonical restoration executed before a later same-frame row writer;
    /// retained as evidence, excluded from the shared delivery list.
    var subsumedRowExit: PlaybackSongSyntheticTonePortamentoStepUpdate? = nil
}

struct PlaybackSongSyntheticVibratoDiagnostic: Equatable {
    enum Status: Equatable {
        case applied
        case noActiveVoice
        case zeroParamEffectMemoryDeferred
        case zeroSpeedOrDepthEffectMemoryDeferred
        case unsupportedFrequencyTable
        case outOfRange
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let vibratoSpeed: Int
    let vibratoDepth: Int
    let vibratoSpeedSource: String?
    let vibratoDepthSource: String?
    let vibratoControlValue: Int
    let vibratoWaveform: String
    let vibratoWaveformSource: String
    let effectMemoryReused: Bool
    let effectMemoryMissing: Bool
    let effectMemoryDeferred: Bool
    let vibratoSpeedMemorySource: PlaybackSongSyntheticEffectMemorySource?
    let vibratoDepthMemorySource: PlaybackSongSyntheticEffectMemorySource?
    let memoryUnavailableReason: String?
    let volumeSlideUp: Int?
    let volumeSlideDown: Int?
    let volumeSlideAmount: Int?
    let volumeSlideDirection: String?
    let phaseBefore: Double
    let phaseAfter: Double
    let currentLinearPeriodBefore: Double?
    let currentLinearPeriodAfter: Double?
    let currentPlaybackStepBefore: Double?
    let currentPlaybackStepAfter: Double?
    let rowSpeed: Int
    let rowBPM: Int
    var stepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate]
    let policy: String
    var ordinaryDelayedExecution = false
    /// Raw Bx calculation overridden by an admitted delayed trigger before mixing.
    var supersededDelayedBirth: PlaybackSongSyntheticTonePortamentoStepUpdate? = nil
    /// Semantic calculations whose exact source generation has already completed.
    var inactiveSourceStepUpdates: [PlaybackSongSyntheticTonePortamentoStepUpdate] = []
}

struct PlaybackSongSyntheticVibratoControlDiagnostic: Equatable {
    enum Status: Equatable {
        case stored
        case unsupportedWaveform
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let syntheticRow: Int
    let syntheticTick: Int
    let effectType: UInt8
    let effectParam: UInt8
    let status: Status
    let detected: Bool
    let applied: Bool
    let stored: Bool
    let deferred: Bool
    let ignoredAsNoOp: Bool
    let activeVoiceFound: Bool
    let activeEventIndex: Int?
    let activeEventMappingIndex: Int?
    let controlValue: Int
    let waveformID: Int
    let waveformName: String
    let retriggerSuppressed: Bool
    let unsupportedWaveform: Bool
    let affectsLaterVibrato: Bool
    let policy: String
}

struct PlaybackSongSyntheticEnvelopeSemanticsDiagnostic: Equatable {
    let envelopeEnabled: Bool
    let sourcePointCount: Int
    let mappedPointCount: Int
    let sustainEnabled: Bool
    let sustainApplied: Bool
    let sustainDeferred: Bool
    let sustainPointIndex: Int?
    let sustainTick: Int?
    let sustainFrame: Int?
    let loopEnabled: Bool
    let loopApplied: Bool
    let loopDeferred: Bool
    let loopStartPointIndex: Int?
    let loopEndPointIndex: Int?
    let loopStartTick: Int?
    let loopEndTick: Int?
    let loopStartFrame: Int?
    let loopEndFrame: Int?
    let keyOffEncountered: Bool
    let keyOffApplied: Bool
    let keyOffDeferred: Bool
    let keyOffSource: PlaybackPosition?
    let keyOffChannelIndex: Int?
    let keyOffSyntheticRow: Int?
    let keyOffSyntheticTick: Int?
    let releaseFrame: Int?
    let fadeoutValue: Int
    let fadeoutApplied: Bool
    let fadeoutDeferred: Bool
    let limitations: [String]

    func applyingKeyOff(
        source: PlaybackPosition,
        channelIndex: Int,
        syntheticRow: Int,
        syntheticTick: Int,
        releaseFrame: Int
    ) -> PlaybackSongSyntheticEnvelopeSemanticsDiagnostic {
        PlaybackSongSyntheticEnvelopeSemanticsDiagnostic(
            envelopeEnabled: envelopeEnabled,
            sourcePointCount: sourcePointCount,
            mappedPointCount: mappedPointCount,
            sustainEnabled: sustainEnabled,
            sustainApplied: sustainApplied,
            sustainDeferred: sustainDeferred,
            sustainPointIndex: sustainPointIndex,
            sustainTick: sustainTick,
            sustainFrame: sustainFrame,
            loopEnabled: loopEnabled,
            loopApplied: loopApplied,
            loopDeferred: loopDeferred,
            loopStartPointIndex: loopStartPointIndex,
            loopEndPointIndex: loopEndPointIndex,
            loopStartTick: loopStartTick,
            loopEndTick: loopEndTick,
            loopStartFrame: loopStartFrame,
            loopEndFrame: loopEndFrame,
            keyOffEncountered: true,
            keyOffApplied: true,
            keyOffDeferred: false,
            keyOffSource: source,
            keyOffChannelIndex: channelIndex,
            keyOffSyntheticRow: syntheticRow,
            keyOffSyntheticTick: syntheticTick,
            releaseFrame: releaseFrame,
            fadeoutValue: fadeoutValue,
            fadeoutApplied: fadeoutValue > 0,
            fadeoutDeferred: false,
            limitations: limitations
        )
    }
}

struct PlaybackSongSyntheticEventMapping: Equatable {
    enum VolumeEnvelopeStatus: Equatable {
        case absent
        case disabled
        case invalidOrEmptyIgnored
        case mapped
    }

    enum FinetuneStatus: Equatable {
        case applied
        case deferred
    }

    enum FrequencyTableStatus: Equatable {
        case linearApplied
        case amigaApplied
        case amigaTableDeferredNeutralFallback
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let note: UInt8
    let instrumentIndex: Int
    let sampleIndex: Int
    let sampleVolume: Float
    let sampleVolumeRawEstimate: Int
    let selectedSampleLength: Int
    let sampleMapKeymapPresent: Bool
    let mappedSampleIndex: Int?
    let mappedSampleValid: Bool
    let sampleSelectionMethod: PlaybackSongSyntheticSampleSelectionMethod
    let sampleSelectionStrategy: String
    let firstPlayableSampleFallbackUsed: Bool
    let sampleMapKeymapBehaviorDeferred: Bool
    let sampleMapKeymapMissingOrDeferred: Bool
    let effectType: UInt8
    let effectParam: UInt8
    let syntheticRow: Int
    let syntheticTick: Int
    let eventIndex: Int
    let loopMode: MixerSampleLoopMode
    let volumeColumn: PlaybackSongSyntheticVolumeColumnDiagnostic
    let sampleOffset: PlaybackSongSyntheticSampleOffsetDiagnostic
    let hasIgnoredVolumeColumn: Bool
    let hasIgnoredEffect: Bool
    let effectiveVolumeValue: Int
    let effectiveGlobalVolumeValue: Int
    let effectiveGlobalVolumeMultiplier: Float
    let effectivePan: Float
    let volumeEnvelopeStatus: VolumeEnvelopeStatus
    let sourceVolumeEnvelopePointCount: Int
    let mappedVolumeEnvelopePointCount: Int
    let hasDeferredVolumeEnvelopeSustain: Bool
    let hasDeferredVolumeEnvelopeLoop: Bool
    let hasDeferredVolumeEnvelopeFadeout: Bool
    let volumeEnvelopeSemantics: PlaybackSongSyntheticEnvelopeSemanticsDiagnostic
    let sampleBaseSampleRate: Double
    let sampleRelativeNote: Int
    let sampleFinetune: Int
    let outputSampleRate: Double
    let effectiveNoteValue: Int?
    let effectiveNoteIndex: Int?
    let effectiveFinetune: Int?
    let linearPeriod: Double?
    let linearFrequency: Double?
    let amigaPeriod: Double?
    let amigaFrequency: Double?
    let finetuneStatus: FinetuneStatus
    let usesLinearFrequencyTable: Bool
    let frequencyTableStatus: FrequencyTableStatus
    let linearFrequencyApplied: Bool
    let amigaFrequencyApplied: Bool
    let amigaFrequencyDeferred: Bool
    let playbackStep: Double
    let pitchMappingApplied: Bool
    let pitchMappingUsedNeutralStep: Bool
}

/// Keeps every occurrence addressable while storing the shared empty-cell diagnostic by coordinate.
struct PlaybackSongIgnoredCells: RandomAccessCollection, Equatable, ExpressibleByArrayLiteral, CustomReflectable, CustomStringConvertible {
    typealias Element = PlaybackSongSyntheticIgnoredCell

    private enum Entry {
        case empty(PlaybackPosition, channel: Int)
        case detailed(Int)
    }

    // One CoW reference also preserves the full plan's inline layout. All-detailed
    // prefixes already have identity ordinals and need no second index.
    private final class Storage {
        var entries = [Entry]()
        var details = [Element]()
        var densePrefix: Int?
        var capacityHint = 0

        init() {}

        init(copying other: Storage) {
            entries = other.entries
            details = other.details
            densePrefix = other.densePrefix
            capacityHint = other.capacityHint
        }
    }

    private var storage = Storage()
    private static let emptyColumn = PlaybackSongVolumeColumnDecoder.decode(0)
    private static let emptyCell = PlaybackCell(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)

    init(arrayLiteral elements: Element...) {
        for element in elements { append(element) }
    }

    var startIndex: Int { 0 }
    var endIndex: Int {
        guard let prefix = storage.densePrefix else { return storage.details.count }
        return prefix + storage.entries.count
    }

    subscript(index: Int) -> Element {
        guard let prefix = storage.densePrefix, index >= prefix else { return storage.details[index] }
        switch storage.entries[index - prefix] {
        case let .empty(source, channel):
            return PlaybackSongSyntheticAdapter.ignoredCell(source: source, channelIndex: channel, cell: Self.emptyCell,
                reason: .emptyNote, volumeColumn: Self.emptyColumn, hasIgnoredVolumeColumn: false, hasIgnoredEffect: false)
        case let .detailed(ordinal):
            return storage.details[ordinal]
        }
    }

    private mutating func ensureUniqueStorage() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }

    mutating func appendEmpty(source: PlaybackPosition, channel: Int) {
        ensureUniqueStorage()
        if storage.densePrefix == nil {
            storage.densePrefix = storage.details.count
            storage.entries.reserveCapacity(maximumRemainingCapacity)
        }
        storage.entries.append(.empty(source, channel: channel))
    }

    mutating func append(_ value: Element) {
        ensureUniqueStorage()
        if storage.densePrefix != nil {
            storage.entries.append(.detailed(storage.details.count))
        } else if storage.details.isEmpty {
            storage.details.reserveCapacity(storage.capacityHint)
        }
        storage.details.append(value)
    }

    mutating func reserveCapacity(_ capacity: Int) {
        ensureUniqueStorage()
        storage.capacityHint = Swift.max(capacity, storage.capacityHint)
        if storage.densePrefix != nil {
            storage.entries.reserveCapacity(maximumRemainingCapacity)
        } else if !storage.details.isEmpty {
            storage.details.reserveCapacity(storage.capacityHint)
        }
    }

    private var maximumRemainingCapacity: Int {
        Swift.max(0, storage.capacityHint - (storage.densePrefix ?? 0))
    }

    /// Capacity of the two array buffers; copies can share both until their contents diverge.
    var retainedCapacityBytes: Int {
        storage.entries.capacity * MemoryLayout<Entry>.stride + storage.details.capacity * MemoryLayout<Element>.stride
    }

    var detailCount: Int { storage.details.count }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.elementsEqual(rhs) }

    var customMirror: Mirror { Mirror(self, unlabeledChildren: self, displayStyle: .collection) }
    var description: String { "[" + lazy.map { String(reflecting: $0) }.joined(separator: ", ") + "]" }
}

struct PlaybackSongSyntheticIgnoredCell: Equatable {
    enum Reason: Equatable {
        case emptyNote
        case instrumentOnly
        case keyOff
        case invalidNote
        case effectiveNoteRefused
        case missingInstrument
        case unknownInstrument
        case instrumentHasNoPlayableSample
        case samplePCMEmpty
        case sampleOffsetOutOfRange
        case noteDelayOutOfRow
        case noteDelayWithoutNote
        case noSelectedSampleForNote
        case unsupportedDeferredEffectInteraction
        case unknown
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let note: UInt8
    let instrumentIndex: Int
    let reason: Reason
    let skipReason: PlaybackSongSyntheticSkipReason
    let selectedSampleIndex: Int?
    let selectedSampleLength: Int?
    let selectedSampleLoopMode: MixerSampleLoopMode?
    let sampleMapKeymapPresent: Bool
    let mappedSampleIndex: Int?
    let mappedSampleValid: Bool
    let sampleSelectionMethod: PlaybackSongSyntheticSampleSelectionMethod
    let firstPlayableSampleFallbackUsed: Bool
    let sampleMapKeymapBehaviorDeferred: Bool
    let sampleMapKeymapMissingOrDeferred: Bool
    let sampleRelativeNote: Int?
    let sampleFinetune: Int?
    let sampleBaseSampleRate: Double?
    let sampleOffsetFrames: Int?
    let volumeColumn: PlaybackSongSyntheticVolumeColumnDiagnostic
    let hasIgnoredVolumeColumn: Bool
    let hasIgnoredEffect: Bool
}

struct PlaybackSongSyntheticDeferredCellField: Equatable {
    enum Field: Equatable {
        case volumeColumn
        case effect
        case keyOff
        case volumeEnvelopeSustain
        case volumeEnvelopeLoop
        case volumeEnvelopeFadeout
    }

    let source: PlaybackPosition
    let channelIndex: Int
    let note: UInt8
    let instrumentIndex: Int
    let volumeColumn: UInt8
    let volumeColumnDiagnostic: PlaybackSongSyntheticVolumeColumnDiagnostic
    let effectType: UInt8
    let effectParam: UInt8
    let field: Field
}
