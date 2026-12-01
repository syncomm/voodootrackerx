import Foundation
@testable import VoodooTrackerXPlaybackSupport
import XCTest

/// Manager-selected release/default/setter composition; the clone's re-key is not the oracle.
final class DecoratedDelayedKeyOffTests: XCTestCase {
    private let rates = [44_100.0, 48_000.0]
    private func c(_ note: UInt8 = 0, _ instrument: UInt8 = 0, _ volume: UInt8 = 0,
                   _ effect: UInt8 = 0, _ parameter: UInt8 = 0) -> PlaybackCell {
        .init(note: note, instrument: instrument, volumeColumn: volume, effectType: effect, effectParam: parameter)
    }
    private func song(_ linear: Bool, _ target: PlaybackCell, enabled: Bool = true,
                      prefix: PlaybackCell? = nil, prior: PlaybackCell? = nil, next: PlaybackCell? = nil,
                      controls: [PlaybackCell]? = nil, channel: Int = 0, completed: Bool = false,
                      missing: Bool = false) throws -> PlaybackSong {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("reference-xm/generated/pure-delayed-keyoff-v1-held-\(linear ? "linear" : "amiga").xm").path
        let base = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: path), modulePath: path)
        var rows = base.patternsByIndex[0]!.rows.map(\.cells)
        if let prefix { rows[0][0] = prefix }; if let prior { rows[1][0] = prior }
        rows[2] = [target] + (controls ?? [c(0,0,0,14,0xE2),c(),c()])
        if let next { rows[3][0] = next }
        for row in rows.indices { rows[row].swapAt(0,channel) }
        var instruments = base.instrumentsByIndex
        let old = instruments[1]!, e = old.volumeEnvelope
        instruments[1] = .init(index: 1, samples: completed ? [.init(instrumentIndex: 1, sampleIndex: 0,
            pcm: [0.25,0.25], volume: 0.75, panning: 192, relativeNote: 0, finetune: 0, baseSampleRate: 8363)] : old.samples,
            volumeEnvelope: .init(enabled: enabled, points: e.points, sustainPointIndex: 1,
                loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: enabled ? 3 : 0, fadeout: 256),
            panningEnvelope: old.panningEnvelope, noteSampleMap: missing ? Array(repeating: 15,count: 96) : old.noteSampleMap)
        return .init(title: base.title, orders: base.orders,
            patternsByIndex: [0: .init(index: 0,rows: rows.enumerated().map { .init(index: $0.offset,cells: $0.element) })],
            instrumentsByIndex: instruments,restartOrderIndex: 0,endBehavior: .stopAtEnd,
            initialTiming: .init(speed: 6,bpm: 125),usesLinearFrequencyTable: linear,
            xmSampleSlotProvenanceByInstrument: base.xmSampleSlotProvenanceByInstrument)
    }
    private func plan(_ input: PlaybackSong, _ rate: Double) -> PlaybackSongSyntheticPlan {
        PlaybackSongSyntheticAdapter.adapt(input,orderIndex: 0,sampleRate: rate)
    }
    private func target(_ p: PlaybackSongSyntheticPlan, _ frame: Int) throws -> PlaybackXMAudibleUpdate {
        try XCTUnwrap(p.xmAudibleTimeline?.updatesByEvent[0]?.last { $0.scheduledFrame <= frame })
    }
    private func q8(_ position: Int, pan: Bool = false) -> Int {
        if position < 8 { return (pan ? 10240 : 12288) + (pan ? -682 : -1365)*(position-2) }
        if position < 20 { return (pan ? 6144 : 4096) + (pan ? 170 : -341)*(position-8) }
        return pan ? 8192 : 0
    }
    private func amplitude(_ volume: Int, _ elapsed: Int?, enabled: Bool = true) -> Float {
        Float(volume)/64 * (enabled ? Float(q8(2 + (elapsed ?? 0)))/16384 : 1) *
            Float(elapsed.map { max(0,32768-($0+1)*256) } ?? 32768)/32768
    }

    func testEffectiveClockReleaseDefaultsAndSettersAtEveryEligibleDispatch() throws {
        for linear in [true,false] { for rate in rates { for speed: UInt8 in [1,3,6] {
            for delay: UInt8 in [0,1,5,6,15] { for cycles: UInt8 in [0,1,2] {
                for (instrument,column,volume): (UInt8,UInt8,Int) in [(2,0,48),(2,0x30,32),(0,0x30,32),(2,0x91,48)] {
                    let p = plan(try song(linear,c(97,instrument,column,14,0xD0|delay),
                        controls: [c(0,0,0,14,0xE0|cycles),c(),c(0,0,0,15,speed)]),rate)
                    let dispatch = delay < speed ? (0...Int(cycles)).map { $0*Int(speed)+Int(delay) } : []
                    let releases = p.diagnostics.keyOffEvents.filter { $0.source.rowIndex == 2 }
                    XCTAssertEqual(releases.map(\.syntheticTick),dispatch)
                    XCTAssertEqual(releases.map(\.scheduledFrame),dispatch.map { Optional((12+$0)*Int(rate/50)) })
                    XCTAssertEqual(p.diagnostics.rowTiming[2].actualTickCount,Int(speed)*(Int(cycles)+1))
                    XCTAssertEqual(p.pattern.events.count,1)
                    XCTAssertEqual(p.diagnostics.eventMappings[0].instrumentIndex,1)
                    XCTAssertEqual(p.diagnostics.eventMappings[0].sampleIndex,0)
                    XCTAssertFalse(p.diagnostics.eventMappings[0].firstPlayableSampleFallbackUsed)
                    XCTAssertFalse(p.rowEntryTriggerResetFacts.facts.contains { $0.syntheticRow == 2 })
                    XCTAssertFalse(p.delayedInstrumentResetFacts.facts.contains { $0.syntheticRow == 2 })
                    for u in p.xmEnvelopeTimeline!.channelUpdates where u.source.rowIndex == 2 && u.channelIndex == 0 {
                        let elapsed = dispatch.first.flatMap { u.tick >= $0 ? u.tick-$0 : nil }
                        let frame = (12+u.tick)*Int(rate/50)
                        XCTAssertEqual(u.state.keyOn,elapsed == nil)
                        XCTAssertEqual(u.state.volumeTick,2+(elapsed ?? 0))
                        XCTAssertEqual(u.state.volumeValue,Float(q8(2+(elapsed ?? 0)))/16384)
                        XCTAssertEqual(u.state.fadeoutAccumulator,elapsed.map { max(0,32768-($0+1)*256) } ?? 32768)
                        XCTAssertEqual(u.sourceEventIndex,0)
                        XCTAssertEqual(try target(p,frame).amplitude,amplitude(elapsed == nil ? 48 : volume,elapsed))
                    }
                    let defaults = p.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 && $0.commandSource == .instrumentState }
                    XCTAssertEqual(defaults.map(\.syntheticTick),instrument == 0 ? [] : dispatch)
                    XCTAssertTrue(defaults.allSatisfy { $0.activeVoiceUpdated && $0.activeEventIndex == 0 })
                }
            } }
        } } }
    }

    func testLastFxxAndEExWritersAndFractionalBPMDoNotChangeFreshEntry() throws {
        for linear in [true,false] { for rate in rates { for channel in [0,3] {
            for commands in [[c(0,0,0,14,0xE2),c(0,0,0,14,0xE0),c(0,0,0,15,137)],
                             [c(0,0,0,14,0xE0),c(0,0,0,14,0xE2),c(0,0,0,15,137)],
                             [c(0,0,0,15,1),c(0,0,0,14,0xE1),c(0,0,0,15,3)]] {
                let input = try song(linear,c(97,2,0x30,14,0xD1),controls: commands,channel: channel)
                let p = plan(input,rate), row = p.diagnostics.rowTiming[2]
                let ordered = input.patternsByIndex[0]!.rows[2].cells
                let speed = ordered.last { $0.effectType == 15 && $0.effectParam < 32 }.map { Int($0.effectParam) } ?? 6
                let bpm = ordered.last { $0.effectType == 15 && $0.effectParam >= 32 }.map { Int($0.effectParam) } ?? 125
                let cycles = Int(ordered.last { $0.effectType == 14 && $0.effectParam >> 4 == 14 }!.effectParam & 15)
                let expected = speed > 1 ? (0...cycles).map { $0*speed+1 } : []
                XCTAssertEqual(row.effectiveSpeed,speed); XCTAssertEqual(row.effectiveBPM,bpm)
                XCTAssertEqual(p.diagnostics.keyOffEvents.filter { $0.source.rowIndex == 2 }.map(\.scheduledFrame),
                    expected.map { Optional(Int((12*rate/50+Double($0)*rate*2.5/Double(bpm)).rounded(.down))) })
                for tick in 0..<row.actualTickCount {
                    let clock = try XCTUnwrap(p.canonicalTickClock.coordinate(syntheticRow: 2,tick: tick,channel: channel))
                    XCTAssertEqual(clock.localEffectPhase,tick%speed); XCTAssertEqual(clock.isFreshEntry,tick == 0)
                }
            }
        } } }
    }

    func testDisabledEnvelopeFineSuppressionCachedOwnerAndSlideBeforeRelease() throws {
        for linear in [true,false] { for rate in rates { for enabled in [true,false] {
            for delay: UInt8 in [0,1,6] { for instrument: UInt8 in [0,2] { for column: UInt8 in [0x30,0xC3,0x91,0x81,0x61,0x71,0xD0,0xD1,0xE0,0xE1] {
                let p = plan(try song(linear,c(97,instrument,column,14,0xD0|delay),enabled: enabled),rate)
                var volume = 48, pan = 192
                var staticPan: Float = 64/127
                for tick in 0..<18 {
                    if tick > 0 {
                        let beforePan = pan
                        if column == 0x61 { volume = max(0,volume-1) }; if column == 0x71 { volume = min(64,volume+1) }
                        if column == 0xD1 { pan = max(0,pan-1) }; if column == 0xE1 { pan = min(255,pan+1) }
                        if column == 0xD0 { pan = 0 }
                        if pan != beforePan { staticPan = Float(Double(pan)*2/255-1) }
                    }
                    if delay < 6 && tick%6 == Int(delay) {
                        if !enabled { volume = 0 }
                        if instrument > 0 { volume = 48; pan = 192; staticPan = 64/127 }
                        if column == 0x30 { volume = 32 }
                        if column == 0xC3 { pan = 48; staticPan = Float(96.0/255-1) }
                    }
                    let elapsed = delay < 6 && tick >= Int(delay) ? tick-Int(delay) : nil
                    XCTAssertEqual(try target(p,(12+tick)*Int(rate/50)).amplitude,amplitude(volume,elapsed,enabled: enabled))
                    let state = try XCTUnwrap(p.xmEnvelopeTimeline?.updatesByEvent[0]?.first {
                        $0.source.rowIndex == 2 && $0.tick == tick })
                    XCTAssertEqual(state.channelPanningValue,Double(pan))
                    let envelope = min(63,Double(q8(2+(elapsed ?? 0),pan: true))/256)
                    let displacement = Int(((envelope-32)*Double(min(pan,256-pan))/32).rounded(.down))
                    let byte = min(255,max(0,pan+displacement))
                    let projected = min(1,max(-1,staticPan + Float(byte-128)/(byte <= 128 ? 128 : 127) - Float(pan-128)/(pan <= 128 ? 128 : 127)))
                    if amplitude(volume,elapsed,enabled: enabled) != 0 {
                        XCTAssertEqual(try target(p,(12+tick)*Int(rate/50)).pan,projected,accuracy: 0.000001)
                    }
                }
                XCTAssertFalse(p.diagnostics.voiceStateUpdates.contains {
                    guard $0.syntheticRow == 2 else { return false }
                    switch $0.command {
                    case .volumeColumn(.fineVolumeSlideUp), .volumeColumn(.fineVolumeSlideDown): return true
                    default: return false
                    }
                })
            } } }
            let distinct = plan(try song(linear,c(97,1,0,14,0xD1),prefix: c(53,2),prior: c(0,0,0,12,16)),rate)
            XCTAssertEqual(distinct.diagnostics.eventMappings[0].instrumentIndex,2)
            XCTAssertEqual(distinct.diagnostics.eventMappings[0].sampleIndex,1)
            XCTAssertEqual(try target(distinct,13*Int(rate/50)).amplitude,amplitude(32,0))
        } } }
    }

    func testIndependentInterpolatedPCMAndRampsAtDispatchAndCompletion() throws {
        for linear in [true,false] { for rate in rates { for enabled in [true,false] {
            for fxx: UInt8 in [1,3,6,137] {
            for (instrument,column,volume,quick): (UInt8,UInt8,Int,Bool) in [(2,0x30,32,true),(2,0,48,false),(0,0x91,enabled ? 48 : 0,!enabled)] {
                let delay = fxx == 1 ? 0 : 1, bpm = fxx >= 32 ? Int(fxx) : 125
                let input = try song(linear,c(97,instrument,column,14,UInt8(0xD0+delay)),enabled: enabled,
                    controls: [c(0,0,0,14,0xE2),c(),c(0,0,0,15,fxx)])
                let full = PlaybackSongOfflineRenderer().render(.init(song: input,config: .init(sampleRate: rate,channelCount: 1),rows: 6))
                let due = Int((12*rate/50+Double(delay)*rate*2.5/Double(bpm)).rounded(.down))
                let next = Int((12*rate/50+Double(delay+1)*rate*2.5/Double(bpm)).rounded(.down))
                let duration = Int(rate*(quick ? 0.005 : 2.5/Double(bpm))), event = full.plan.pattern.events[0]
                let old: Float = 0.75*(enabled ? 0.75 : 1), first = amplitude(volume,0,enabled: enabled)
                XCTAssertEqual(try target(full.plan,due).durationFrames,duration)
                for offset in [-1,0,1,duration/2,duration-1,duration,duration+1] {
                    let frame = due+offset, position = (Double(frame)*event.playbackStep).truncatingRemainder(dividingBy: 256)
                    let index = Int(position), fraction = Float(position-Double(index))
                    let pcm = event.sample.monoPCM[index]+(event.sample.monoPCM[(index+1)%256]-event.sample.monoPCM[index])*fraction
                    let gain: Float = offset < 0 ? old : offset <= duration ? old+(first-old)*Float(offset)/Float(duration) :
                        quick ? first : first+(amplitude(volume,1,enabled: enabled)-first)*Float(frame-next)/Float(duration)
                    XCTAssertEqual(full.block.interleavedPCM[frame],pcm*gain,accuracy: 0.0000001)
                }
            }
            }
        } } }
    }

    func testVibratoMemoryToneEligibilityAndGlobalGainKeepAdjacentContracts() throws {
        for linear in [true,false] { for rate in rates { for delay: UInt8 in [0,1,6] {
            for column: UInt8 in [0,0x0F,0x51,0xA0,0xA3,0xB0,0xB4,0xF0,0xF3] {
                let p = plan(try song(linear,c(97,2,column,14,0xD0|delay),
                    prefix: c(49,1,0xA2),prior: c(53,0,0,3,4)),rate)
                let carry = try XCTUnwrap(p.xmChannelRows.first { $0.syntheticRow == 3 && $0.channelIndex == 0 })
                XCTAssertEqual(carry.controls.vibratoSpeed,column == 0xA3 ? 3 : 2)
                XCTAssertEqual(carry.controls.vibratoDepth,column == 0xB4 ? 4 : 0)
                XCTAssertEqual(carry.controls.tonePortamentoSpeed,4)
                XCTAssertFalse(p.diagnostics.tonePortamentoEffects.contains { $0.syntheticRow == 2 })
                XCTAssertEqual(p.diagnostics.vibratoEffects.contains { $0.syntheticRow == 2 },column >> 4 == 11)
            }
            let p = plan(try song(linear,c(97,2,0x30,14,0xD0|delay),prior: c(0,0,0,16,32)),rate)
            if delay < 6 { XCTAssertEqual(try target(p,(12+Int(delay))*Int(rate/50)).amplitude,amplitude(32,0)*0.5) }
        } } }
    }

    func testNativePartitionsContinuationRemappingAndNextRealBirth() throws {
        for linear in [true,false] { for rate in rates { for delay: UInt8 in [0,1,6] {
            let input = try song(linear,c(97,2,0x30,14,0xD0|delay),next: c(53))
            let request = PlaybackSongOfflineRenderRequest(song: input,config: .init(sampleRate: rate,channelCount: 1),rows: 6)
            let renderer = PlaybackSongOfflineRenderer(), full = renderer.render(request), runtime = RuntimeCMixerAdapterEventPlan.make(song: input,sampleRate: rate)
            XCTAssertEqual(full.plan.pattern.events.count,2)
            XCTAssertEqual(full.plan.diagnostics.eventMappings.last?.instrumentIndex,2)
            XCTAssertEqual(full.plan.diagnostics.eventMappings.last?.sampleIndex,1)
            XCTAssertEqual(full.plan.pattern.events.last?.initialSourceFrame,0)
            let birth = try XCTUnwrap(full.plan.pattern.events.last?.scheduledStartFrame)
            XCTAssertTrue((full.plan.xmAudibleTimeline?.updatesByEvent[0] ?? []).allSatisfy { $0.scheduledFrame <= birth })
            XCTAssertEqual(try UserLoopProducerPCMTests.Consumer(rate: rate).render([(runtime,request.boundedFrameCount)],partitions: [1,127,31,509]),full.block.interleavedPCM)
            for cap in [1,3] {
                let producer = try PlaybackSongUserLoopProducer(song: input,initialPosition: input.startPosition!,sampleRate: rate,
                    sourceGeneration: 7,transportEpoch: 9,mode: .finiteSong)
                var batches = [(RuntimeCMixerAdapterEventPlan,Int)]()
                repeat {
                    let batch = try producer.next(minimumHorizonFrames: Int.max,maximumRows: cap)
                    batches.append((batch.adapterPlan,batch.endFrame)); if batch.terminalStopReason != nil { break }
                } while batches.count < 8
                XCTAssertEqual(try UserLoopProducerPCMTests.Consumer(rate: rate).render(batches,partitions: [1,127,31,509]),full.block.interleavedPCM)
                XCTAssertEqual(renderer.renderWindowed(request,windowRows: cap).block.interleavedPCM,full.block.interleavedPCM)
            }
            var streamed = [Float]()
            _ = try renderer.renderStreaming(request,chunkFrameCount: 997) { _,_,b in streamed += b.interleavedPCM }
            XCTAssertEqual(streamed,full.block.interleavedPCM)
#if DEBUG
            for delta in [-1,0,1] {
                XCTAssertEqual(renderer.renderWindowedAtFrameBoundariesForTesting(request,boundaries: [13*Int(rate/50)+delta]).block.interleavedPCM,full.block.interleavedPCM)
            }
#endif
        } } }
    }

    func testColdEmptyMissingCompletedAndAlreadyReleasedCannotReplenishOrResurrect() throws {
        for linear in [true,false] { for rate in rates {
            for prefix in [c(),c(0,1),c(51,1),c(49,9)] {
                let p = plan(try song(linear,c(97,2,0x30,14,0xD1),prefix: prefix),rate)
                XCTAssertTrue(p.pattern.events.isEmpty)
                XCTAssertTrue(p.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 2 }.allSatisfy { !$0.activeVoiceUpdated })
            }
            let input = try song(linear,c(97,2,0x30,14,0xD1))
            XCTAssertTrue(PlaybackSongSyntheticAdapter.adapt(input,startOrderIndex: 0,orderCount: 1,sampleRate: rate,
                initialPosition: .init(orderIndex: 0,patternIndex: 0,rowIndex: 2)).pattern.events.isEmpty)
            let missing = plan(try song(linear,c(97,2,0x30,14,0xD1),missing: true),rate)
            XCTAssertTrue(missing.pattern.events.isEmpty)
            let completed = try song(linear,c(97,2,0x30,14,0xD1),completed: true)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: completed,sampleRate: rate), due = 13*Int(rate/50)
            let consumer = UserLoopProducerPCMTests.Consumer(rate: rate)
            _ = try consumer.render([(runtime,due+1)],partitions: [1,127,31,509])
            let inactive = try XCTUnwrap(consumer.mixer.voiceDiagnostic(forVoiceAt: 0))
            XCTAssertFalse(inactive.active); XCTAssertEqual(inactive.gain,0.75)
            XCTAssertEqual(inactive.audibleOutputState?.target.first,0.75)
#if DEBUG
            let session = PlaybackSongOfflineRenderSession(request: .init(song: completed,config: .init(sampleRate: rate,channelCount: 1),rows: 6))
            _ = session.render(frames: due); let before = session.sourceVoiceForTesting(0)
            XCTAssertEqual(session.render(frames: 1).interleavedPCM,[0]); XCTAssertEqual(session.sourceVoiceForTesting(0),before)
            for column: UInt8 in [0x30,0x91,0xC3] {
                let silent = try song(linear,c(97,0,column,14,0xD1),enabled: false,completed: true)
                let expired = PlaybackSongOfflineRenderSession(request: .init(song: silent,config: .init(sampleRate: rate,channelCount: 1),rows: 6))
                _ = expired.render(frames: due); let snapshot = expired.sourceVoiceForTesting(0)
                XCTAssertEqual(expired.render(frames: 1).interleavedPCM,[0]); XCTAssertEqual(expired.sourceVoiceForTesting(0),snapshot)
            }
#endif
            let released = plan(try song(linear,c(97,2,0x30,14,0xD1),prior: c(97)),rate)
            for u in released.xmEnvelopeTimeline!.channelUpdates where u.source.rowIndex == 2 && u.channelIndex == 0 {
                XCTAssertFalse(u.state.keyOn); XCTAssertEqual(u.state.fadeoutAccumulator,max(0,30976-u.tick*256))
            }
        } }
    }
}
