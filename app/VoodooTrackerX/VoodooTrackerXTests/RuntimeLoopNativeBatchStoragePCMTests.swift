import Foundation
import XCTest

private final class Generation { let cache = CSoftwareMixerSharedSamplePayloadCache() }
private final class WeakPlan { weak var value: AnyObject?; init(_ value: AnyObject?) { self.value = value } }
private func song(_ visits: [Int], linear: Bool, globalVolume: Bool = false) -> PlaybackSong {
    let cells: [PlaybackCell] = [
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 1, effectParam: 1),
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0),
        .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]
    let global: [PlaybackCell] = [
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x11, effectParam: 0),
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x10, effectParam: 0x30),
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x11, effectParam: 1),
        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x11, effectParam: 0)]
    let pattern = PlaybackPattern(index: 0, rows: visits.enumerated().map {
        .init(index: $0.offset, cells: globalVolume ? [cells[$0.element], global[$0.element]] : [cells[$0.element]])
    })
    let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25, -0.25, 0.125, -0.125],
        volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 4, loopType: 1)
    return .init(title: "Public loop source-continuation regression", orders: [.init(orderIndex: 0, patternIndex: 0)],
        patternsByIndex: [0: pattern], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
        restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 3, bpm: 125), usesLinearFrequencyTable: linear)
}
private func makeCore(_ rate: Double) -> RuntimeCMixerRenderCore {
    .init(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 1024,
        outputPolicy: .init(outputGain: 1, headroomPolicy: "control", gainPolicySource: "control"))
}
private func render(_ core: RuntimeCMixerRenderCore, count: Int) -> [Float] {
    var result = [Float](repeating: 0, count: count)
    XCTAssertTrue(result.withUnsafeMutableBufferPointer { core.render(into: $0, frameCount: count) }, "C render")
    return result
}

/// Loads the public recipe; an explicit finite expansion supplies the PCM oracle.
func makeAuthoredBxxTestSong(linear: Bool = true, passes: Int? = nil) throws -> PlaybackSong {
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("tests/reference-xm/generated/authored-bxx-fade-v1.xm").path
    let source = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: path), modulePath: path)
    var patterns = source.patternsByIndex
    if passes != nil {
        let loop = try XCTUnwrap(patterns[1])
        patterns[1] = .init(index: 1, rows: loop.rows.map { row in
            .init(index: row.index, cells: row.cells.map { cell in
                cell.effectType == 11 ? .init(note: cell.note, instrument: cell.instrument,
                    volumeColumn: cell.volumeColumn, effectType: 0, effectParam: 0) : cell
            })
        })
    }
    let orders = passes.map { [0] + Array(repeating: 1, count: $0) } ?? [0, 1]
    return .init(title: source.title, orders: orders.enumerated().map { .init(orderIndex: $0.offset, patternIndex: $0.element) },
        patternsByIndex: patterns, instrumentsByIndex: source.instrumentsByIndex,
        restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: source.initialTiming, usesLinearFrequencyTable: linear)
}

/// Uses the existing normal full-plan Core as PCM oracle; only production continuation
/// chooses/interprets each bounded batch and prepares the native commands.
final class RuntimeLoopNativeBatchStoragePCMTests: XCTestCase {
    func testPreparedFullPlanBirthPreservesOffsetEnvelopeAndNativeOwnerAcrossReplacement() throws {
        for rate in [44_100.0, 48_000] {
            let core = makeCore(rate)
            let sample = MixerSampleBuffer(monoPCM: [.nan, 0.75, -0.5, .infinity, 0.125])
            let loop = MixerSampleLoop(mode: .pingPong, startFrame: 0, endFrame: 5)
            let volume = MixerEnvelope(points: [.init(positionFrame: 0, value: 1),
                .init(positionFrame: 15, value: 0.3)], sustainFrame: 2)
            let mapping = makeSyntheticEventMapping()
            func event(_ frame: Int, start: Int = 1) -> RuntimeCMixerAdapterEvent {
                let note = SyntheticTrackerEvent(row: 0, scheduledStartFrame: frame, sample: sample,
                    playbackStep: 0.75, loop: loop, initialSourceFrame: start, volumeEnvelope: volume,
                    keyOffFrame: frame + 5, fadeoutFrameDecrement: 0.001)
                return .init(id: frame, source: mapping.source, channelIndex: 0, syntheticTick: 0,
                    scheduledFrame: frame, action: .noteTrigger(eventIndex: 0, event: note, mapping: mapping),
                    categories: ["note_trigger", "key_off"])
            }
            core.configureAdapterEventSchedule([event(1), event(3, start: 5), event(7), event(128)],
                runtimeFrameOffset: -3)
            // Prefix and invalid offset own no prepared birth. Two valid births share one PCM copy.
            XCTAssertEqual(core.adapterBirthStorageForTesting().births, 2)
            XCTAssertEqual(core.adapterBirthStorageForTesting().payloads, 1)
            let oracle = CSoftwareMixer(config: core.config)
            XCTAssertEqual(renderCoreAudioRuntimePCM(core, frames: 4), oracle.render(frames: 4).interleavedPCM)
            let voice = oracle.addVoice(sample: sample, playbackStep: 0.75, loop: loop, initialSourceFrame: 1,
                volumeEnvelope: volume, keyOffFrame: 9, fadeoutFrameDecrement: 0.001, sourceOnsetElapsedFrames: 0)
            oracle.setChannelTag(0, forVoiceAt: voice)
            XCTAssertEqual(renderCoreAudioRuntimePCM(core, frames: 3), oracle.render(frames: 3).interleavedPCM)
            core.clearAdapterEventSchedule()
            XCTAssertEqual(core.adapterBirthStorageForTesting().births, 0)
            XCTAssertEqual(core.adapterBirthStorageForTesting().payloads, 1)
            XCTAssertEqual(renderCoreAudioRuntimePCM(core, frames: 59), oracle.render(frames: 59).interleavedPCM)
            let actual = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
            XCTAssertFalse(actual.keyOn)
            XCTAssertEqual(actual, oracle.voiceDiagnostic(forVoiceAt: voice))
            core.stopAll()
            XCTAssertEqual(core.adapterBirthStorageForTesting().payloads, 0)
        }
    }

    func testLegacyLoopReusesBirthAndDescriptorStorageAfterPartialFirstCycle() {
        let core = makeCore(1_000)
        let mapping = makeSyntheticEventMapping()
        let sample = MixerSampleBuffer(monoPCM: [1, -1, 0.25, 0.75])
        let position = mapping.source
        let events = [0, 5].map { frame in
            RuntimeCMixerAdapterEvent(id: frame, source: position, channelIndex: 0, syntheticTick: 0,
                scheduledFrame: frame, action: .noteTrigger(eventIndex: 0, event: .init(row: 0,
                    scheduledStartFrame: frame, sample: sample, keyOffFrame: frame + 1), mapping: mapping),
                categories: frame == 0 ? ["key_off", "global_volume_update"] : ["key_off_fadeout", "hxy_global_volume"])
        }
        let loop = RuntimeCMixerAdapterEventLoopRange(playbackRange: .init(
            orderEntry: .init(orderIndex: 0, patternIndex: 0), firstPosition: position,
            lastPosition: position, rowCount: 1), plannedStartFrame: 0, plannedEndFrame: 8, events: events)
        let install = core.configureAdapterEventSchedule([], runtimeFrameOffset: -10, loopRange: loop)
        XCTAssertEqual(install.queuedEventCount, 1)
        XCTAssertEqual(install.descriptorStride, 24)
        let inspection = core.adapterEventScheduleForTesting()
        _ = renderCoreAudioRuntimePCM(core, frames: 131)
        let applied = core.drainAppliedAdapterEventDiagnostics()
        let expected = stride(from: 3, to: 131, by: 8).flatMap { [$0, $0 + 3] }
        XCTAssertEqual(applied.map(\.plannedRuntimeFrame), expected)
        XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        for item in applied {
            let exact = item.event.id == 0 ? 1 : 0
            XCTAssertEqual(item.sameFrameBurst?.keyOffCount, exact)
            XCTAssertEqual(item.sameFrameBurst?.globalVolumeUpdateCount, exact)
            // The 4-frame source at 5 is still sounding 3 frames later at
            // the wrap. The 5-frame gap in the reverse direction leaves none.
            let baseMask = RuntimeCMixerEventCategories.categoryMask(for: "key_off")
                | RuntimeCMixerEventCategories.categoryMask(for: "global_volume_update")
            let ramp = RuntimeCMixerEventCategories.replacementStopRampCategoryBit
            XCTAssertEqual(item.sameFrameBurst?.replacementRampCount, exact)
            XCTAssertEqual(item.sameFrameBurst?.categoryMask, exact == 1 ? baseMask | ramp : baseMask)
        }
        XCTAssertEqual(inspection.references.map(\.plannedRuntimeFrame), [3])
        XCTAssertEqual(core.adapterBirthStorageForTesting().births, 2)
        XCTAssertEqual(core.adapterBirthStorageForTesting().payloads, 1)
        core.stopAll()
        XCTAssertEqual(core.adapterBirthStorageForTesting().payloads, 0)
    }

    func testFinitePostSongTargetsMatchOfflineAtSelectedOriginAndClearExactlyOnce() throws {
        for rate in [44_100.0, 48_000] { for linear in [true, false] {
            for (loop, enabled, released) in [(1, true, false), (2, true, true),
                                             (0, true, false), (1, false, false), (1, false, true)] {
                let tick = Int(rate / 50), end = 2 * tick, stop = 6 * tick
                func row(_ index: Int, note: UInt8 = 0) -> PlaybackRow {
                    .init(index: index, cells: [.init(note: note, instrument: note == 49 ? 1 : 0,
                        volumeColumn: 0, effectType: 0, effectParam: 0)])
                }
                let sample = makePlaybackSample(pcm: [0.5, 0.5, 0.5, 0.5], baseSampleRate: 8363,
                    loopStart: 0, loopLength: 4, loopType: loop)
                let envelope = PlaybackVolumeEnvelope(enabled: enabled,
                    points: [.init(tick: 0, value: 64), .init(tick: 4, value: released ? 64 : 0)],
                    sustainPointIndex: nil, loopStartPointIndex: nil, loopEndPointIndex: nil,
                    typeFlags: enabled ? 1 : 0, fadeout: released ? 8192 : 0)
                let base = makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
                    0: [row(0)], 1: [row(0), row(1, note: 49), row(2, note: released ? 97 : 0)]],
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], volumeEnvelope: envelope,
                        noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 1, bpm: 125))
                let input = PlaybackSong(title: base.title, orders: base.orders, patternsByIndex: base.patternsByIndex,
                    instrumentsByIndex: base.instrumentsByIndex, restartOrderIndex: 0, endBehavior: .stopAtEnd,
                    initialTiming: base.initialTiming, usesLinearFrequencyTable: linear)
                let origin = PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 1)
                let cold = RuntimeCMixerAdapterEventPlan.make(song: input, sampleRate: rate, initialPosition: origin)
                let request = PlaybackSongOfflineRenderRequest(song: input, startOrderIndex: 1,
                    config: .init(sampleRate: rate, channelCount: 1), frames: stop)
                let offline = PlaybackSongOfflineRenderer(preparedPlan: cold.plan).render(request)
                try offline.controlAdmission.requireSuccess()
                let expected = offline.block.interleavedPCM + [Float(0)]
                let key = try XCTUnwrap(PlaybackPreparationKey(instanceEpoch: UUID(), documentID: UUID(),
                    sampleRate: rate, frequencyMode: linear ? .linear : .amiga,
                    traversalBounds: .init(lowerOrder: 0, upperOrder: 2), origin: .cold(order: 1, row: 1),
                    terminalTailFrames: stop - end))
                let fullPlan = try XCTUnwrap(RuntimeAdapterPlanPreparationHooks().makePlan(
                    input, rate, nil, key, PlaybackPreparationCancellation()))
                XCTAssertEqual(fullPlan.plannedSongEndFrame, end)
                let policy = RuntimeCMixerSongEndTailPolicy(tailSeconds: Double(stop - end) / rate,
                    tailPolicy: "public_tail_regression", configurationWarning: nil)
                let full = RuntimeCMixerRenderCore(config: request.config,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                    songEndTailPolicy: policy)
                full.configureAdapterEventSchedule(fullPlan.eventStorage, runtimeFrameOffset: 0, plannedSongEndFrame: end)
                defer { full.stopAll() }
                var fullPCM = [Float]()
                while fullPCM.count < expected.count {
                    fullPCM += render(full, count: min(257, expected.count - fullPCM.count))
                }
                XCTAssertEqual(fullPCM, expected)
                for cap in [1, 2] {
                    let producer = try PlaybackSongUserLoopProducer(song: input, initialPosition: origin, sampleRate: rate,
                        sourceGeneration: 7, transportEpoch: 9, mode: .finiteSong, terminalTailFrames: stop - end)
                    let scope = RuntimeLoopNativeScope(documentHigh: 1, documentLow: 2, sourceGeneration: 7,
                        transportEpoch: 9, sampleRateBits: rate.bitPattern, semanticVersion: 1,
                        linearFrequencyMode: linear, order: 1, pattern: 1, firstRow: 0, lastRow: 2, transportKind: .finiteSong)
                    let channel = RuntimeLoopNativeTwoSlotChannel(scope: scope), generation = Generation()
                    let native = RuntimeCMixerRenderCore(config: request.config,
                        outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                        songEndTailPolicy: policy)
                    defer { native.stopAll(); channel.shutdownAfterCallbackQuiescence() }
                    var terminal = false
                    repeat {
                        let reservation = try XCTUnwrap(channel.reserve())
                        let batch = try producer.next(minimumHorizonFrames: Int.max, maximumRows: cap)
                        let storage = try RuntimeLoopNativeBatchStorage(batch: batch, scope: scope, trackerChannelCount: 1,
                            cache: generation.cache, sourceSong: input)
                        XCTAssertTrue(channel.publish(reservation, header: storage.header, retaining: storage))
                        if batch.sequence == 1 { guard case .admitted = channel.begin(at: 0) else { return XCTFail("Native admission") } }
                        terminal = batch.terminalStopReason != nil
                    } while !terminal
                    native.configureNativeLoopDelivery(channel: channel, scope: scope, trackerChannelCount: 1,
                        keepingAlive: generation, recordsOccurrences: true)
                    var actual = [Float]()
                    for boundary in [end - 1, end, end + 1, stop - 1, stop, stop + 1] {
                        while actual.count < boundary { actual += render(native, count: min(257, boundary - actual.count)) }
                        if boundary < stop { XCTAssertNil(native.consumeRuntimeSongContinuationCompletion()) }
                        if boundary == stop - 1 { XCTAssertEqual(native.snapshot().activeVoiceCount, loop == 0 ? 0 : 1) }
                        if boundary == stop { XCTAssertEqual(native.snapshot().activeVoiceCount, 0) }
                    }
                    XCTAssertEqual(actual, expected)
                    let completed = try XCTUnwrap(native.consumeRuntimeSongContinuationCompletion())
                    XCTAssertEqual(completed.musicalEndFrame, UInt64(end))
                    XCTAssertEqual(completed.runtimeEndFrame, UInt64(stop))
                    XCTAssertNil(native.consumeRuntimeSongContinuationCompletion())
                    XCTAssertNil(native.consumeNativeLoopPlanningFailure())
                    let occurrences = native.drainNativeLoopOccurrences()
                    XCTAssertEqual(occurrences.failures, 0)
                    XCTAssertTrue(occurrences.events.allSatisfy { $0.plannedFrame == $0.appliedFrame })
                    if loop != 0 && enabled && !released {
                        XCTAssertEqual(actual[end], 0.375)
                        XCTAssertEqual(actual[3 * tick], 0.25)
                        XCTAssertEqual(actual[5 * tick], 0)
                    }
                }
            }
        } }
    }

    func testAuthoredBxxNativeSequencePCMAndOwnershipThroughTwelvePassesWithLoopOffAndOn() throws {
        for rate in [44_100.0, 48_000] { for linear in [true, false] {
            for (origin, explicit) in [(0, false), (1, false), (1, true)] { for cap in [1, 3, 5] {
                let input = try makeAuthoredBxxTestSong(linear: linear)
                let start = PlaybackPosition(orderIndex: origin, patternIndex: origin, rowIndex: 0)
                let oracle = RuntimeCMixerAdapterEventPlan.make(song: try makeAuthoredBxxTestSong(linear: linear, passes: 12),
                    sampleRate: rate, initialPosition: start)
                let expectedPlan = try XCTUnwrap(oracle.plan), total = try XCTUnwrap(oracle.plannedSongEndFrame)
                let resolver = PlaybackSongSampleTimePositionResolver(plan: expectedPlan)
                let producer = try PlaybackSongUserLoopProducer(song: input, initialPosition: start, sampleRate: rate,
                    sourceGeneration: 7, transportEpoch: 9, mode: explicit ? .explicitLoop : .finiteSong,
                    terminalTailFrames: explicit ? 0 : Int(rate * 3))
                let scope = RuntimeLoopNativeScope(documentHigh: 1, documentLow: 2, sourceGeneration: 7,
                    transportEpoch: 9, sampleRateBits: rate.bitPattern, semanticVersion: 1,
                    linearFrequencyMode: linear, order: origin, pattern: origin, firstRow: 0, lastRow: origin == 0 ? 0 : 3,
                    transportKind: explicit ? .explicitLoop : .finiteSong)
                let channel = RuntimeLoopNativeTwoSlotChannel(scope: scope), generation = Generation()
                let actual = makeCore(rate), control = makeCore(rate)
                defer { actual.stopAll(); control.stopAll(); channel.shutdownAfterCallbackQuiescence() }
                func produce() throws {
                    let reservation = try XCTUnwrap(channel.reserve())
                    let batch = try producer.next(minimumHorizonFrames: Int.max, maximumRows: cap)
                    XCTAssertNil(batch.terminalStopReason)
                    let storage = try RuntimeLoopNativeBatchStorage(batch: batch, scope: scope, trackerChannelCount: 2,
                        cache: generation.cache, sourceSong: explicit ? nil : input)
                    XCTAssertNil(storage.header.finiteSongEndFrame)
                    XCTAssertEqual(storage.header.runtimeEndFrame, UInt64(batch.endFrame))
                    XCTAssertTrue(channel.publish(reservation, header: storage.header, retaining: storage))
                }
                try produce()
                guard case .admitted = channel.begin(at: 0) else { return XCTFail("Initial native batch") }
                try produce()
                actual.configureNativeLoopDelivery(channel: channel, scope: scope, trackerChannelCount: 2,
                    keepingAlive: generation, recordsOccurrences: true)
                control.configureAdapterEventSchedule(oracle.eventStorage, runtimeFrameOffset: 0)
                var frame = 0, acknowledged: UInt64 = 0, returns = Set<Int>(), sounded = false
                var plateau: PlaybackSongUserLoopProducer.Resources?
                while frame < total {
                    let count = min(257, total - frame)
                    let pcm = render(actual, count: count)
                    XCTAssertEqual(pcm, render(control, count: count), "native PCM at \(frame), rate=\(rate), cap=\(cap)")
                    sounded = sounded || pcm.contains { $0 != 0 }
                    if frame > Int(rate) { XCTAssertTrue(pcm.allSatisfy { $0 == 0 }) }
                    frame += count
                    XCTAssertNil(actual.consumeNativeLoopPlanningFailure())
                    XCTAssertNil(actual.consumeRuntimeSongContinuationCompletion())
                    let occurrences = actual.drainNativeLoopOccurrences()
                    XCTAssertEqual(occurrences.failures, 0); XCTAssertEqual(occurrences.drops, 0)
                    XCTAssertTrue(occurrences.events.allSatisfy { $0.scope == scope && $0.plannedFrame == $0.appliedFrame })
                    if frame < total {
                        let follow = try XCTUnwrap(actual.nativeLoopFollowPosition())
                        let expected = try XCTUnwrap(resolver.position(atFrame: frame))
                        XCTAssertEqual(follow.nativeFrame, UInt64(frame))
                        XCTAssertEqual(follow.source.patternIndex, expected.source.patternIndex)
                        XCTAssertEqual(follow.source.orderIndex, expected.source.patternIndex == 0 ? 0 : 1)
                        XCTAssertEqual(follow.source.rowIndex, expected.source.rowIndex)
                        XCTAssertEqual(follow.tickInRow, expected.tickInRow)
                        if follow.source.orderIndex == 1 && follow.source.rowIndex == 0 { returns.insert(follow.rowStartFrame) }
                    }
                    if channel.acknowledgedSequence != acknowledged {
                        acknowledged = channel.acknowledgedSequence
                        channel.reclaimRetired(); try produce()
                        if frame > Int(rate) {
                            if let plateau { XCTAssertEqual(producer.resources, plateau) }
                            else { plateau = producer.resources }
                        }
                    }
                }
                XCTAssertTrue(sounded); XCTAssertEqual(returns.count, 12)
                actual.stopAll()
                XCTAssertTrue(render(actual, count: 257).allSatisfy { $0 == 0 }, "Explicit Stop wins while authorial playback remains endless")
            } }
        } }
    }

    func testFiniteStorageValidatesCrossOrderArrayIndicesAndPreservesSourceLabelsThroughTail() throws {
        for linear in [true, false] {
            func source(swappedOrders: Bool = false) -> PlaybackSong {
                func row(_ label: Int, note: UInt8 = 0, instrument: UInt8 = 0) -> PlaybackRow {
                    .init(index: label, cells: [.init(note: note, instrument: instrument,
                        volumeColumn: 0, effectType: 0, effectParam: 0)])
                }
                let patterns = [2: PlaybackPattern(index: 2, rows: [row(10, note: 49, instrument: 1), row(20)]),
                                3: PlaybackPattern(index: 3, rows: [row(30), row(40)])]
                let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25, -0.25],
                    volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
                    loopStart: 0, loopLength: 2, loopType: 1)
                return .init(title: "Public finite labelled native rows", orders: [
                    .init(orderIndex: 0, patternIndex: swappedOrders ? 3 : 2),
                    .init(orderIndex: 1, patternIndex: swappedOrders ? 2 : 3)], patternsByIndex: patterns,
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                    restartOrderIndex: 0, endBehavior: .stopAtEnd,
                    initialTiming: .init(speed: 1, bpm: 125), usesLinearFrequencyTable: linear)
            }
            let song = source()
            let producer = try PlaybackSongUserLoopProducer(song: song,
                initialPosition: .init(orderIndex: 0, patternIndex: 2, rowIndex: 0),
                sampleRate: 48_000, sourceGeneration: 3, transportEpoch: 4,
                mode: .finiteSong, terminalTailFrames: 240)
            let batch = try producer.next(minimumHorizonFrames: Int.max, maximumRows: 16)
            let scope = RuntimeLoopNativeScope(documentHigh: 1, documentLow: 2, sourceGeneration: 3,
                transportEpoch: 4, sampleRateBits: Double(48_000).bitPattern, semanticVersion: 2,
                linearFrequencyMode: linear, order: 0, pattern: 2, firstRow: 0, lastRow: 1,
                transportKind: .finiteSong)
            let cache = CSoftwareMixerSharedSamplePayloadCache()
            let storage = try RuntimeLoopNativeBatchStorage(batch: batch, scope: scope,
                trackerChannelCount: 1, cache: cache, sourceSong: song)
            XCTAssertEqual(storage.rowTimings.map { $0.source.orderIndex }, [0, 0, 1, 1])
            XCTAssertEqual(storage.rowTimings.map { $0.source.rowIndex }, [10, 20, 30, 40])
            XCTAssertEqual(batch.rowArrayIndices, [0, 1, 0, 1])
            XCTAssertEqual(storage.header.finiteSongEndFrame, UInt64(batch.endFrame))
            XCTAssertEqual(storage.header.runtimeEndFrame, UInt64(batch.endFrame + 240))
            XCTAssertEqual(storage.rowTimings.last.map { $0.rowStartFrame + $0.rowDurationFrames }, batch.endFrame)
            XCTAssertThrowsError(try RuntimeLoopNativeBatchStorage(batch: batch, scope: scope,
                trackerChannelCount: 1, cache: cache), "Finite rows require their exact song geometry")
            XCTAssertThrowsError(try RuntimeLoopNativeBatchStorage(batch: batch, scope: scope,
                trackerChannelCount: 1, cache: cache, sourceSong: source(swappedOrders: true)))
            var invalid = batch
            invalid.rowArrayIndices[1] = 0
            XCTAssertThrowsError(try RuntimeLoopNativeBatchStorage(batch: invalid, scope: scope,
                trackerChannelCount: 1, cache: cache, sourceSong: song))
            invalid = batch; invalid.rowArrayIndices.removeLast()
            XCTAssertThrowsError(try RuntimeLoopNativeBatchStorage(batch: invalid, scope: scope,
                trackerChannelCount: 1, cache: cache, sourceSong: song))
        }
    }

    func testProductionStorageAndCoreMatchExpandedPCMAtBothRatesModesAndRowCaps() throws {
        for rate in [44_100.0, 48_000] { for linear in [true, false] { for cap in [1, 3, 7] {
            for globalVolume in [false, true] {
                try qualify(rate: rate, linear: linear, cap: cap, globalVolume: globalVolume)
            }
            for kind in LoopTraversalProofFixture.Kind.allCases {
                try qualify(rate: rate, linear: linear, cap: cap, globalVolume: false,
                    traversal: LoopTraversalProofFixture.make(kind, linear: linear))
            }
        } } }
    }
    private func qualify(rate: Double, linear: Bool, cap: Int, globalVolume: Bool,
                         traversal: LoopTraversalProofFixture? = nil) throws {
        let visits = traversal?.visits ?? [2, 3] + (0..<3).flatMap { _ in [0, 1, 2, 3] }
        let oracle = RuntimeCMixerAdapterEventPlan.make(
            song: traversal?.oracle ?? song(visits, linear: linear, globalVolume: globalVolume), sampleRate: rate)
        let expectedPlan = try XCTUnwrap(oracle.plan)
        let total: Int
        if let traversal { total = expectedPlan.diagnostics.rowTiming[traversal.targetRows].rowStartFrame }
        else { total = try XCTUnwrap(oracle.plannedSongEndFrame) }
        let resolver = PlaybackSongSampleTimePositionResolver(plan: expectedPlan)
        let trackerChannels = traversal?.input.pattern(for: 0)?.rows.first?.cells.count ?? (globalVolume ? 2 : 1)
        var comparedGlobalTicks = 0, sourceBoundGlobalTargets = 0
        var warmH00Rows = Set<Int>(), gxxRows = Set<Int>()
        var expectedOccurrences = [OccurrencePoint]()
        let producer = try PlaybackSongUserLoopProducer(
            song: traversal?.input ?? song([0, 1, 2, 3], linear: linear, globalVolume: globalVolume),
            initialPosition: .init(orderIndex: 0, patternIndex: 0, rowIndex: 2), sampleRate: rate,
            sourceGeneration: 7, transportEpoch: 9)
        let scope = RuntimeLoopNativeScope(documentHigh: 1, documentLow: 2, sourceGeneration: 7,
            transportEpoch: 9, sampleRateBits: rate.bitPattern, semanticVersion: 1,
            linearFrequencyMode: linear, order: 0, pattern: 0, firstRow: 0, lastRow: 3)
        let generation = Generation(), channel = RuntimeLoopNativeTwoSlotChannel(scope: scope)
        let actual = makeCore(rate), control = makeCore(rate)
        defer { actual.stopAll(); control.stopAll(); channel.shutdownAfterCallbackQuiescence() }
        @inline(never) func produce() throws -> WeakPlan {
            let reservation = try XCTUnwrap(channel.reserve())
            let batch = try producer.next(minimumHorizonFrames: Int.max, maximumRows: cap)
            let weak = WeakPlan(batch.adapterPlan.semanticPlanOwnerForTesting)
            if globalVolume {
                let plan = try XCTUnwrap(batch.adapterPlan.plan)
                for timing in plan.diagnostics.rowTiming {
                    for tick in 0..<timing.actualTickCount {
                        let coordinate = try XCTUnwrap(plan.canonicalTickClock.coordinate(
                            syntheticRow: timing.syntheticRow, tick: tick, channel: 0))
                        let frame = coordinate.absoluteFrame
                        guard frame < total else { continue }
                        comparedGlobalTicks += 1
                        XCTAssertEqual(globalPoints(plan, at: frame), globalPoints(expectedPlan, at: frame),
                            "every-tick global writer/held target, frame=\(frame), cap=\(cap), rate=\(rate), linear=\(linear)")
                    }
                }
                for update in plan.diagnostics.voiceStateUpdates where update.scheduledFrame < total {
                    if update.activeEventIndex != nil {
                        switch update.command {
                        case .gxxChannelTarget, .hxyChannelTarget: sourceBoundGlobalTargets += 1
                        default: break
                        }
                    }
                    if update.source.rowIndex == 1, case .gxxSetGlobalVolume = update.command {
                        gxxRows.insert(try XCTUnwrap(plan.diagnostics.rowTiming.first {
                            $0.syntheticRow == update.syntheticRow }).rowStartFrame)
                    }
                    guard update.source.rowIndex == 0 && update.effectType == 0x11 && update.effectParam == 0 &&
                        update.syntheticTick > 0 else { continue }
                    XCTAssertTrue(update.effectMemoryReused && !update.effectMemoryMissing)
                    XCTAssertEqual(update.globalVolumeSlideResolvedParameter, 1)
                    XCTAssertLessThan(try XCTUnwrap(update.globalVolumeBefore), 64,
                        "Warm H00 must consume carried non-default global state")
                    let timing = try XCTUnwrap(plan.diagnostics.rowTiming.first { $0.syntheticRow == update.syntheticRow })
                    warmH00Rows.insert(timing.rowStartFrame)
                }
            }
            let storage = try RuntimeLoopNativeBatchStorage(batch: batch, scope: scope,
                trackerChannelCount: trackerChannels, cache: generation.cache, recordsCategories: true)
            XCTAssertTrue(storage.header.commandCount == batch.adapterPlan.events.count, "every generated command")
            XCTAssertTrue(storage.header.terminalStateToken == batch.sequence && storage.header.predecessorStateToken == batch.predecessorSequence, "state tokens")
            let commands = storage.header.commands?.assumingMemoryBound(to: RuntimeLoopNativeCommandDescriptor.self)
            for (index, entry) in batch.adapterPlan.eventStorage.ordering.enumerated() {
                let event = batch.adapterPlan.events[entry.eventIndex], command = commands![index]
                XCTAssertTrue(command.eventID == event.id && command.eventOrdinal == entry.eventIndex, "original numeric event ID/ordinal")
                XCTAssertTrue(command.localSourceIndex == event.activeEventIndex ?? -1, "original source index")
                if (globalVolume || traversal != nil) && event.scheduledFrame < total {
                    expectedOccurrences.append(.init(sequence: batch.sequence, eventID: event.id,
                        ordinal: entry.eventIndex, source: event.activeEventIndex ?? -1,
                        frame: UInt64(event.scheduledFrame), birth: event.activeEventIndex.flatMap { batch.sourceIdentities[$0] }))
                }
                if command.targetBindingOrdinal >= 0 {
                    let target = try XCTUnwrap(storage.header.bindings)[command.targetBindingOrdinal]
                    XCTAssertTrue(target.birth == batch.sourceIdentities[target.localLookupIndex], "exact original birth scope")
                }
            }
            XCTAssertTrue(storage.header.followRowCount == storage.rowTimings.count, "stable follow count")
            for (index, row) in storage.rowTimings.enumerated() {
                let native = try XCTUnwrap(storage.header.followRows)[index]
                XCTAssertTrue(native.rowStartFrame == row.rowStartFrame && native.rowEndFrame == row.rowStartFrame + row.rowDurationFrames && native.actualTickCount == row.actualTickCount, "stable follow POD")
            }
            XCTAssertTrue(channel.publish(reservation, header: storage.header, retaining: storage), "publication")
            return weak
        }
        let first = try produce(); XCTAssertTrue(first.value == nil, "first semantic plan released after native conversion")
        guard case .admitted = channel.begin(at: 0) else { return XCTFail("claim initial") }
        let next = try produce(); XCTAssertTrue(next.value == nil, "successor semantic plan released after native conversion")
        actual.configureNativeLoopDelivery(channel: channel, scope: scope, trackerChannelCount: trackerChannels, keepingAlive: generation, recordsOccurrences: globalVolume || traversal != nil)
        control.configureAdapterEventSchedule(oracle.eventStorage, runtimeFrameOffset: 0)
        let partitions = [1, 127, 31, 509, 997]
        var frame = 0, ordinal = 0, lastAcknowledged: UInt64 = 0
        var observedWarmEntries = Set<Int>()
        while frame < total {
            let count = min(total - frame, partitions[ordinal % partitions.count])
            let lhs = render(actual, count: count), rhs = render(control, count: count)
            if let mismatch = zip(lhs, rhs).enumerated().first(where: { $0.element.0 != $0.element.1 }) {
                return XCTFail("PCM frame \(frame + mismatch.offset), rate=\(rate), linear=\(linear), cap=\(cap)")
            }
            frame += count; ordinal += 1
            XCTAssertTrue(actual.consumeNativeLoopPlanningFailure() == nil && actual.consumeNativeLoopHostFault() == nil, "no delivery fault")
            if frame < total {
                let follow = try XCTUnwrap(actual.nativeLoopFollowPosition())
                let expected = try XCTUnwrap(resolver.position(atFrame: frame))
                XCTAssertTrue(follow.nativeFrame == UInt64(frame), "follow native clock")
                XCTAssertTrue(follow.rowStartFrame == expected.rowStartFrame && follow.rowEndFrame == expected.rowEndFrame && follow.tickInRow == expected.tickInRow, "follow row/tick")
                XCTAssertTrue(follow.source.rowIndex == visits[expected.syntheticRow], "follow original row")
                if traversal != nil, follow.source.rowIndex == 0 { observedWarmEntries.insert(follow.rowStartFrame) }
            }
            let acknowledged = channel.acknowledgedSequence
            if acknowledged != lastAcknowledged {
                XCTAssertTrue(acknowledged == lastAcknowledged + 1, "at most one horizon per callback")
                channel.reclaimRetired()
                let probe = try produce(); XCTAssertTrue(probe.value == nil, "semantic plan released after each conversion")
                lastAcknowledged = acknowledged
            }
        }
        if globalVolume {
            XCTAssertEqual(comparedGlobalTicks, expectedPlan.canonicalTickClock.totalCanonicalTicks)
            XCTAssertEqual(warmH00Rows.count, 3, "Three complete warm wraps execute H00 from the cold H01 seed")
            XCTAssertEqual(gxxRows.count, 3, "The unplayed cold G30 prefix first executes only after wrap")
            XCTAssertGreaterThan(sourceBoundGlobalTargets, 0)
        }
        if globalVolume || traversal != nil {
            if let traversal {
                XCTAssertEqual(Array(visits.prefix(traversal.targetRows)).filter { $0 == 0 }.count, 3)
                XCTAssertEqual(observedWarmEntries.count, 3, "Actual native follow observes three warm entries")
                XCTAssertGreaterThan(expectedOccurrences.count, 0, "The structural matrix executes actual native commands")
            }
            let native = actual.drainNativeLoopOccurrences()
            XCTAssertEqual(native.failures, 0); XCTAssertEqual(native.drops, 0)
            XCTAssertEqual(native.attempts, UInt64(expectedOccurrences.count))
            XCTAssertTrue(native.events.allSatisfy { $0.scope == scope && $0.plannedFrame == $0.appliedFrame })
            XCTAssertEqual(native.events.map { OccurrencePoint(sequence: $0.sequence, eventID: $0.eventID,
                ordinal: $0.eventOrdinal, source: $0.localSourceIndex, frame: $0.plannedFrame, birth: $0.targetBirth) },
                expectedOccurrences, "Every actual native command retains its planned frame, numeric IDs and full birth binding")
        }
    }

    private struct OccurrencePoint: Equatable {
        let sequence: UInt64, eventID: Int, ordinal: Int, source: Int, frame: UInt64
        let birth: RuntimeLoopNativeSourceIdentity?
    }

    private struct GlobalPoint: Equatable {
        let channel: Int, command: PlaybackSongSyntheticVoiceStateUpdateCommand
        let birthFrame: Int?, globalBefore: Int?, globalAfter: Int?
        let gainBefore: Float?, gainAfter: Float?
        let memoryReused: Bool, memoryMissing: Bool, resolvedParameter: UInt8?
    }

    private func globalPoints(_ plan: PlaybackSongSyntheticPlan, at frame: Int) -> [GlobalPoint] {
        plan.diagnostics.voiceStateUpdates.compactMap { update in
            guard update.scheduledFrame == frame else { return nil }
            switch update.command {
            case .gxxSetGlobalVolume, .gxxChannelTarget, .hxyGlobalVolumeSlide, .hxyChannelTarget: break
            default: return nil
            }
            let birth = update.activeEventIndex.flatMap {
                plan.pattern.events.indices.contains($0) ? plan.pattern.events[$0].scheduledStartFrame : nil
            }
            return .init(channel: update.channelIndex, command: update.command, birthFrame: birth,
                globalBefore: update.globalVolumeBefore, globalAfter: update.globalVolumeAfter,
                gainBefore: update.gainBefore, gainAfter: update.gainAfter,
                memoryReused: update.effectMemoryReused, memoryMissing: update.effectMemoryMissing,
                resolvedParameter: update.globalVolumeSlideResolvedParameter)
        }
    }
}

/// Public in-memory recipe v1. The oracle uses accepted legacy traversal only to
/// select literal executed rows, then ordinary finite interpretation/C rendering.
/// Structural commands live on silent channels and are removed only after their
/// accepted row visits/precedence have been checked; musical cells stay exact.
private struct LoopTraversalProofFixture {
    enum Kind: CaseIterable, Equatable { case e6DelayFxx, sameOrderJump, outgoingJump }
    let input: PlaybackSong, oracle: PlaybackSong
    let visits: [Int]
    let targetRows: Int

    static func make(_ kind: Kind, linear: Bool) throws -> Self {
        func c(_ effect: UInt8 = 0, _ parameter: UInt8 = 0,
               note: UInt8 = 0, instrument: UInt8 = 0, volume: UInt8 = 0) -> PlaybackCell {
            .init(note: note, instrument: instrument, volumeColumn: volume,
                effectType: effect, effectParam: parameter)
        }
        var rows: [[PlaybackCell]] = [
            [c(0, 0x37), c(17, 0), c(15, 3), c(15, 127), c(), c()],
            [c(4, 0x48), c(16, 0x30), c(14, 0xE1), c(), c(), c()],
            [c(note: 49, instrument: 1, volume: 0xB8), c(17, 1), c(), c(), c(), c()],
            [c(1, 1), c(17, 0), c(15, 5), c(15, 143), c(), c()]
        ]
        let cold: [Int], warm: [Int]
        switch kind {
        case .e6DelayFxx:
            rows[1][4] = c(14, 0x60); rows[3][4] = c(14, 0x61)
            cold = [2, 3, 1, 2, 3]; warm = [0, 1, 2, 3, 1, 2, 3]
        case .sameOrderJump:
            // G38A: row-1 EE1 consumes the jump flag, then advances the D02
            // pending row once before the next cell read, reaching row 3.
            rows[1][4] = c(11, 0); rows[1][5] = c(13, 2)
            cold = [2, 3]; warm = [0, 1, 3]
        case .outgoingJump:
            rows[1][4] = c(11, 1); rows[1][5] = c(13, 2)
            cold = [2, 3]; warm = [0, 1]
        }
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: (0..<64).map { Float(($0 * 37 + 11) % 127 - 63) / 128 }, volume: 0.75,
            panning: 79, relativeNote: 0, finetune: -32, baseSampleRate: 8363,
            loopStart: 0, loopLength: 64, loopType: 1)
        let envelope = PlaybackVolumeEnvelope(enabled: true,
            points: [.init(tick: 0, value: 48), .init(tick: 2, value: 13), .init(tick: 5, value: 61)],
            sustainPointIndex: nil, loopStartPointIndex: 0, loopEndPointIndex: 2, typeFlags: 5, fadeout: 257)
        let pan = PlaybackPanningEnvelope(enabled: true,
            points: [.init(tick: 0, value: 7), .init(tick: 3, value: 57), .init(tick: 6, value: 23)],
            sustainPointIndex: nil, loopStartPointIndex: 0, loopEndPointIndex: 2, typeFlags: 5)
        let instrument = PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope,
            panningEnvelope: pan, autoVibrato: .init(waveformType: 0, sweep: 19, depth: 7, rate: 9),
            noteSampleMap: Array(repeating: 0, count: 96))
        func song(_ patterns: [Int: PlaybackPattern], _ orders: [Int]) -> PlaybackSong {
            .init(title: "Public traversal/native continuation recipe v1",
                orders: orders.enumerated().map { .init(orderIndex: $0.offset, patternIndex: $0.element) },
                patternsByIndex: patterns, instrumentsByIndex: [1: instrument], restartOrderIndex: 0,
                endBehavior: .stopAtEnd, initialTiming: .init(speed: 3, bpm: 125), usesLinearFrequencyTable: linear)
        }
        let input = song([0: .init(index: 0, rows: rows.enumerated().map { .init(index: $0.offset, cells: $0.element) }),
            1: .init(index: 1, rows: (0..<4).map { .init(index: $0, cells: Array(repeating: c(), count: 6)) })], [0, 1])
        func accepted(_ start: Int) -> PlaybackSongTraversalPlan {
            PlaybackSongTraversalPlanner.plan(input, startOrderIndex: 0, orderCount: 2,
                initialPosition: .init(orderIndex: 0, patternIndex: 0, rowIndex: start))
        }
        let acceptedCold = accepted(2), acceptedWarm = accepted(0)
        XCTAssertFalse(acceptedCold.guardHit); XCTAssertFalse(acceptedWarm.guardHit)
        XCTAssertEqual(acceptedCold.rows.prefix { $0.orderIndex == 0 }.map(\.rowArrayIndex), cold)
        XCTAssertEqual(acceptedWarm.rows.prefix { $0.orderIndex == 0 }.map(\.rowArrayIndex), warm)
        if kind == .e6DelayFxx {
            XCTAssertTrue(acceptedCold.traversalDiagnostics.contains(where: \.loopTaken))
            XCTAssertTrue(acceptedWarm.traversalDiagnostics.contains(where: \.loopTaken))
        } else {
            XCTAssertTrue(acceptedWarm.traversalDiagnostics.contains { $0.kind == .bxxPositionJump && $0.applied && $0.combinedWithDxx })
            XCTAssertTrue(acceptedWarm.traversalDiagnostics.contains { $0.kind == .dxxPatternBreak && $0.applied && $0.combinedWithBxx })
            XCTAssertFalse(warm.contains(2), "Every warm pass skips the later birth")
            if kind == .outgoingJump { XCTAssertFalse(warm.contains(3), "Outgoing B/D ends the selected scope before row 3") }
        }
        let visits = cold + (0..<7).flatMap { _ in warm }
        let targetRows = cold.count + 3 * warm.count
        // Extra finite rows provide the exact next-row peek beyond the compared interval.
        let flat = visits.enumerated().map { index, source -> PlaybackRow in
            var cells = rows[source]
            cells[4] = c(); cells[5] = c()
            return .init(index: index, cells: cells)
        }
        let oracle = song([0: .init(index: 0, rows: flat)], [0])
        return .init(input: input, oracle: oracle, visits: visits, targetRows: targetRows)
    }
}
