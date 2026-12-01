import Foundation
@testable import VoodooTrackerXPlaybackSupport
import XCTest

/// G24 scalar expectations use channel volume once, signed Q8 release and integer fadeout.
final class OrdinaryKeyOffScalarTests: XCTestCase {
    private let rates = [44_100.0, 48_000.0]
    private func c(_ note: UInt8 = 0, _ instrument: UInt8 = 0, _ volume: UInt8 = 0,
                   _ effect: UInt8 = 0, _ parameter: UInt8 = 0) -> PlaybackCell {
        .init(note: note, instrument: instrument, volumeColumn: volume, effectType: effect, effectParam: parameter)
    }
    private func song(_ linear: Bool, _ target: PlaybackCell, enabled: Bool = true,
                      prefix: PlaybackCell? = nil, prior: PlaybackCell? = nil,
                      cycles: UInt8 = 0, fxx: UInt8? = nil, next: PlaybackCell? = nil,
                      completed: Bool = false, missingRoute: Bool = false) throws -> PlaybackSong {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("reference-xm/generated/pure-delayed-keyoff-v1-held-\(linear ? "linear" : "amiga").xm").path
        let base = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: path), modulePath: path)
        var rows = base.patternsByIndex[0]!.rows.map(\.cells)
        if let prefix { rows[0][0] = prefix }
        if let prior { rows[1][0] = prior }
        rows[2][0] = target; rows[2][1] = c(0,0,0,14,0xE0 | cycles)
        if let fxx { rows[2][3] = c(0,0,0,15,fxx) }
        if let next { rows[4][0] = next }
        var instruments = base.instrumentsByIndex
        let old = instruments[1]!, envelope = old.volumeEnvelope
        let samples = completed ? [PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25,0.25],
            volume: 0.75, panning: 192, relativeNote: 0, finetune: 0, baseSampleRate: 8363)] : old.samples
        instruments[1] = .init(index: 1, samples: samples,
            volumeEnvelope: .init(enabled: enabled, points: envelope.points, sustainPointIndex: 1,
                loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: enabled ? 3 : 0, fadeout: 256),
            panningEnvelope: old.panningEnvelope, noteSampleMap: missingRoute ? Array(repeating: 15, count: 96) : old.noteSampleMap)
        return .init(title: base.title, orders: base.orders,
            patternsByIndex: [0: .init(index: 0, rows: rows.enumerated().map { .init(index: $0.offset, cells: $0.element) })],
            instrumentsByIndex: instruments, restartOrderIndex: 0, endBehavior: .stopAtEnd,
            initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear,
            xmSampleSlotProvenanceByInstrument: base.xmSampleSlotProvenanceByInstrument)
    }
    private func plan(_ input: PlaybackSong, _ rate: Double) -> PlaybackSongSyntheticPlan {
        PlaybackSongSyntheticAdapter.adapt(input, orderIndex: 0, sampleRate: rate)
    }
    private func amplitude(_ volume: Int, tick: Int = 0, enabled: Bool = true) -> Float {
        let position = 2 + tick
        let q8 = position < 8 ? 12288 - 1365 * (position - 2)
            : position < 20 ? 4096 - 341 * (position - 8) : 0
        return Float(volume)/64 * (enabled ? Float(q8)/16384 : 1) * Float(max(0,32768 - (tick+1)*256))/32768
    }
    private func target(_ p: PlaybackSongSyntheticPlan, _ frame: Int, event: Int = 0) throws -> PlaybackXMAudibleUpdate {
        try XCTUnwrap(p.xmAudibleTimeline?.updatesByEvent[event]?.last { $0.scheduledFrame <= frame })
    }

    func testAcceptedDefaultSetFineAndEffectConflictsPublishToRetainedSource() throws {
        let cases: [(PlaybackCell, Int, Int)] = [
            (c(97,2,0x30),32,32), (c(97,2,0x91),49,49), (c(97,2,0x81),47,47),
            (c(97,2),48,48), (c(97),48,0), (c(97,0,0x30),32,32),
            (c(97,2,0x30,12,16),16,16), (c(97,2,0x91,12,32),32,32),
            (c(97,2,0x30,14,0xA1),33,33), (c(97,2,0x91,14,0xB2),47,47),
            (c(97,2,0xC3),48,48), (c(97,2,0,8,0x20),48,48), (c(97,2,0x10),0,0)]
        for linear in [true,false] { for rate in rates { for enabled in [true,false] {
            let control = plan(try song(linear,c(97),enabled: enabled),rate), due = 12 * Int(rate/50)
            for (cell, withEnvelope, withoutEnvelope) in cases {
                let p = plan(try song(linear,cell,enabled: enabled),rate)
                let volume = enabled ? withEnvelope : withoutEnvelope
                XCTAssertEqual(try target(p,due).amplitude,amplitude(volume,enabled: enabled))
                if cell.volumeColumn != 0xC3 && cell.effectType != 8 {
                    XCTAssertEqual(try target(p,due).pan,try target(control,due).pan)
                }
                XCTAssertEqual(p.pattern.events.count,1)
                XCTAssertEqual(p.pattern.events[0].playbackStep,control.pattern.events[0].playbackStep)
                XCTAssertEqual(p.diagnostics.eventMappings[0].instrumentIndex,1)
                XCTAssertEqual(p.diagnostics.eventMappings[0].sampleIndex,0)
                XCTAssertEqual(p.diagnostics.keyOffEvents.map(\.scheduledFrame),control.diagnostics.keyOffEvents.map(\.scheduledFrame))
                XCTAssertEqual(p.xmEnvelopeTimeline?.channelUpdates.map(\.state),control.xmEnvelopeTimeline?.channelUpdates.map(\.state))
                XCTAssertFalse(p.rowEntryTriggerResetFacts.facts.contains { $0.syntheticRow == 2 })
                let row = try XCTUnwrap(p.xmChannelRows.first { $0.syntheticRow == 2 && $0.channelIndex == 0 })
                XCTAssertEqual(row.controls.outputChannelVolume,volume)
                XCTAssertEqual(row.controls.activeInstrumentIndex,1)
                XCTAssertEqual(row.controls.carriedInstrumentIndex,cell.instrument == 0 ? 1 : 2)
                let writes = p.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 && $0.applied && $0.gainAfter != nil }
                for write in writes where write.commandSource != .effectColumn || cell.effectType == 12 || cell.effectType == 14 {
                    if case .volumeColumn(.setPanning) = write.command { continue }
                    XCTAssertTrue(write.activeVoiceUpdated)
                    XCTAssertEqual(write.activeEventIndex,0)
                }
            }
            // A changed selected owner restores I01/S01's cached 48, never I02's 24.
            let restored = plan(try song(linear,c(97,2),enabled: enabled,prior: c(0,0,0,12,16)),rate)
            XCTAssertEqual(try target(restored,due).amplitude,amplitude(48,enabled: enabled))
            let global = plan(try song(linear,c(97,2,0x30),enabled: enabled,prior: c(0,0,0,16,32)),rate)
            XCTAssertEqual(try target(global,due).amplitude,amplitude(32,enabled: enabled)*0.5)
            let sparse = plan(try song(linear,c(97,1),prefix: c(53,2),prior: c(0,0,0,12,16)),rate)
            XCTAssertEqual(sparse.diagnostics.eventMappings.first?.instrumentIndex,2)
            XCTAssertEqual(sparse.diagnostics.eventMappings.first?.sampleIndex,1)
            XCTAssertEqual(try target(sparse,due).amplitude,amplitude(32))
        } } }
    }

    func testNativePCMAtExactWriterFrameAndRampCompletionUsesIndependentScalar() throws {
        for linear in [true,false] { for rate in rates { for enabled in [true,false] {
            for (cell, volume, quick, lowered) in [(c(97,2,0x30),32,true,false),(c(97,2,0x91),49,false,false),
                                                  (c(97,2),48,false,false),(c(97,2),48,false,true)] {
                let input = try song(linear,cell,enabled: enabled,prior: lowered ? c(0,0,0,12,16) : nil), due = 12 * Int(rate/50)
                let request = PlaybackSongOfflineRenderRequest(song: input,config: .init(sampleRate: rate,channelCount: 1),rows: 6)
                let full = PlaybackSongOfflineRenderer().render(request), event = full.plan.pattern.events[0]
                let duration = Int(rate * (quick ? 0.005 : 0.02)), tick = Int(rate/50)
                let old: Float = (lowered ? 0.25 : 0.75) * (enabled ? 0.75 : 1), first = amplitude(volume,enabled: enabled)
                XCTAssertEqual(try target(full.plan,due).durationFrames,duration)
                for offset in [-1,0,1,duration/2,duration-1,duration,duration+1] {
                    let frame = due + offset, position = (Double(frame)*event.playbackStep).truncatingRemainder(dividingBy: 256)
                    let index = Int(position), fraction = Float(position-Double(index))
                    let sample = event.sample.monoPCM[index] + (event.sample.monoPCM[(index+1)%256]-event.sample.monoPCM[index])*fraction
                    let gain: Float
                    if offset < 0 { gain = old }
                    else if offset <= duration { gain = old + (first-old)*Float(offset)/Float(duration) }
                    else if quick { gain = first }
                    else { gain = first + (amplitude(volume,tick: 1,enabled: enabled)-first)*Float(offset-tick)/Float(tick) }
                    XCTAssertEqual(full.block.interleavedPCM[frame],sample*gain,accuracy: 0.0000001)
                }
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: input,sampleRate: rate)
                XCTAssertEqual(runtime.plan,full.plan)
                XCTAssertEqual(try UserLoopProducerPCMTests.Consumer(rate: rate).render([(runtime,request.boundedFrameCount)],
                    partitions: [1,127,31,509]),full.block.interleavedPCM)
            }
        } } }
    }

    func testActualHeldSlideTicksAndExistingEffectEligibilityKeepWriterOrder() throws {
        for linear in [true,false] { for rate in rates { for command: UInt8 in [1,3,6,150] { for cycles: UInt8 in [0,2] {
            for (cell, first, delta) in [(c(97,2,0x71),48,1),(c(97,2,0x61),48,-1),
                                       (c(97,2,0x71,5,1),48,0),(c(97,2,0x71,6,1),48,0),(c(97,2,0x71,10,1),48,0)] {
                let p = plan(try song(linear,cell,cycles: cycles,fxx: command),rate), due = 12 * Int(rate/50)
                let speed = command < 32 ? Int(command) : 6, bpm = command < 32 ? 125 : Int(command)
                let tickFrames = Int(rate*2.5/Double(bpm)), count = speed*(Int(cycles)+1)
                for tick in 0..<count {
                    let volume = min(64,max(0,first + delta*tick))
                    XCTAssertEqual(try target(p,due+tick*tickFrames).amplitude,amplitude(volume,tick: tick))
                }
                let writes = p.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 && $0.syntheticTick > 0 && $0.applied }
                XCTAssertTrue(writes.allSatisfy { $0.activeVoiceUpdated && $0.activeEventIndex == 0 })
                XCTAssertEqual(p.diagnostics.rowTiming[2].actualTickCount,count)
            }
        } } } }
    }

    func testContinuationSplitsKeepExactSourceScalarAndNextBirth() throws {
        for linear in [true,false] { for rate in rates {
            let input = try song(linear,c(97,2,0x30),cycles: 2,next: c(53))
            let request = PlaybackSongOfflineRenderRequest(song: input,config: .init(sampleRate: rate,channelCount: 1),rows: 6)
            let renderer = PlaybackSongOfflineRenderer(), full = renderer.render(request), due = 12 * Int(rate/50)
            XCTAssertEqual(full.plan.pattern.events.count,2)
            XCTAssertEqual(full.plan.diagnostics.eventMappings.last?.instrumentIndex,2)
            XCTAssertEqual(full.plan.diagnostics.eventMappings.last?.sampleIndex,1)
            XCTAssertEqual(full.plan.pattern.events.last?.initialSourceFrame,0)
            let replacement = try XCTUnwrap(full.plan.pattern.events.last?.scheduledStartFrame)
            XCTAssertTrue((full.plan.xmAudibleTimeline?.updatesByEvent[0] ?? []).allSatisfy { $0.scheduledFrame <= replacement })
            for cap in [1,3] {
                let producer = try PlaybackSongUserLoopProducer(song: input,initialPosition: input.startPosition!,sampleRate: rate,
                    sourceGeneration: 7,transportEpoch: 9,mode: .finiteSong)
                var batches = [(RuntimeCMixerAdapterEventPlan,Int)]()
                repeat {
                    let batch = try producer.next(minimumHorizonFrames: Int.max,maximumRows: cap)
                    batches.append((batch.adapterPlan,batch.endFrame))
                    if batch.terminalStopReason != nil { break }
                } while batches.count < 8
                XCTAssertEqual(try UserLoopProducerPCMTests.Consumer(rate: rate).render(batches,partitions: [1,127,31,509]),full.block.interleavedPCM)
                XCTAssertEqual(renderer.renderWindowed(request,windowRows: cap).block.interleavedPCM,full.block.interleavedPCM)
            }
            var streamed = [Float]()
            _ = try renderer.renderStreaming(request,chunkFrameCount: 997) { _,_,block in streamed += block.interleavedPCM }
            XCTAssertEqual(streamed,full.block.interleavedPCM)
#if DEBUG
            for offset in [-1,0,1] {
                XCTAssertEqual(renderer.renderWindowedAtFrameBoundariesForTesting(request,boundaries: [due+offset]).block.interleavedPCM,full.block.interleavedPCM)
            }
#endif
        } }
    }

    func testReleasedEmptyMissingCompletedAndColdSelectionCannotInventSource() throws {
        for linear in [true,false] { for rate in rates {
            for prefix in [c(),c(0,1),c(51,1),c(49,9)] {
                let input = try song(linear,c(97,2,0x30),prefix: prefix,next: c(53)), p = plan(input,rate)
                XCTAssertFalse(p.diagnostics.eventMappings.contains { $0.source.rowIndex == 2 })
                XCTAssertTrue(p.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 }.allSatisfy { !$0.activeVoiceUpdated && $0.activeEventIndex == nil })
                let cold = PlaybackSongSyntheticAdapter.adapt(input,startOrderIndex: 0,orderCount: 1,sampleRate: rate,
                    initialPosition: .init(orderIndex: 0,patternIndex: 0,rowIndex: 2))
                XCTAssertFalse(cold.diagnostics.eventMappings.contains { $0.source.rowIndex == 2 })
            }
            let carriedInput = try song(linear,c(97,2,0x30))
            XCTAssertEqual(plan(carriedInput,rate).pattern.events.count,1)
            let selectedCold = PlaybackSongSyntheticAdapter.adapt(carriedInput,startOrderIndex: 0,orderCount: 1,sampleRate: rate,
                initialPosition: .init(orderIndex: 0,patternIndex: 0,rowIndex: 2))
            XCTAssertTrue(selectedCold.pattern.events.isEmpty)
            let completed = plan(try song(linear,c(97,2,0x30),completed: true),rate), due = 12 * Int(rate/50)
            XCTAssertFalse(PlaybackSongOfflineRenderer.hasActiveSource(eventIndex: 0,at: due,plan: completed))
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: try song(linear,c(97,2,0x30),completed: true),sampleRate: rate)
            let consumer = UserLoopProducerPCMTests.Consumer(rate: rate)
            _ = try consumer.render([(runtime,due+1)],partitions: [1,127,31,509])
            let inactive = try XCTUnwrap(consumer.mixer.voiceDiagnostic(forVoiceAt: 0))
            XCTAssertFalse(inactive.active)
            XCTAssertEqual(inactive.gain,0.75)
            XCTAssertEqual(inactive.audibleOutputState?.target.first,0.75)
            let missing = plan(try song(linear,c(97,2,0x30),missingRoute: true),rate)
            XCTAssertTrue(missing.pattern.events.isEmpty)
            XCTAssertTrue(missing.diagnostics.voiceStateUpdates.allSatisfy { !$0.activeVoiceUpdated && $0.activeEventIndex == nil })
#if DEBUG
            let session = PlaybackSongOfflineRenderSession(request: .init(song: try song(linear,c(97,2,0x30),completed: true),
                config: .init(sampleRate: rate,channelCount: 1),rows: 6))
            _ = session.render(frames: due)
            let before = try XCTUnwrap(session.sourceVoiceForTesting(0))
            XCTAssertFalse(before.active)
            XCTAssertEqual(session.render(frames: 1).interleavedPCM,[0])
            XCTAssertEqual(session.sourceVoiceForTesting(0),before)
#endif
            let released = plan(try song(linear,c(97,2,0x30),prior: c(97)),rate)
            let state = try XCTUnwrap(released.xmEnvelopeTimeline?.channelUpdates.first { $0.channelIndex == 0 && $0.source.rowIndex == 2 })
            XCTAssertFalse(state.state.keyOn)
            XCTAssertEqual(state.state.fadeoutAccumulator,30976)
            XCTAssertEqual(state.sourceEventIndex,0)
            XCTAssertEqual(released.pattern.events.count,1)
        } }
    }

    func testDecoratedEDAndMaskedK20KeepTheirSeparatePublicationBoundary() throws {
        for linear in [true,false] { for rate in rates {
            for delay: UInt8 in [0,1,6] {
                let p = plan(try song(linear,c(97,2,0x30,14,0xD0 | delay),cycles: 2),rate)
                let writes = p.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 && $0.rawVolumeColumn == 0x30 }
                XCTAssertEqual(writes.map(\.syntheticTick),delay < 6 ? [Int(delay),6+Int(delay),12+Int(delay)] : [])
                XCTAssertTrue(writes.allSatisfy { $0.activeVoiceUpdated && $0.activeEventIndex == 0 })
                XCTAssertEqual(try target(p,12*Int(rate/50)).amplitude,delay == 0 ? amplitude(32) : 0.5625)
            }
            let k20 = plan(try song(linear,c(0,2,0,20,0x20),cycles: 2),rate)
            XCTAssertTrue(k20.diagnostics.keyOffEvents.filter { $0.source.rowIndex == 2 }.allSatisfy { !$0.applied })
            for effect: UInt8 in [5,10] {
                let bare = plan(try song(linear,c(97,2,0,effect,1),cycles: 2),rate)
                let writes = bare.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 && $0.syntheticTick > 0 }
                XCTAssertEqual(writes.map(\.syntheticTick),Array(1..<18))
                XCTAssertEqual(writes.map(\.effectiveVolumeAfter),(1..<18).map { Optional(48-$0) })
                XCTAssertTrue(writes.allSatisfy { $0.activeVoiceUpdated && $0.activeEventIndex == 0 })
            }
        } }
    }
}
