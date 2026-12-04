import Foundation
@testable import VoodooTrackerXPlaybackSupport
import XCTest

/// Policy A keeps nonliteral masked zero inert; raw K00 retains its distinct entry contract.
final class MaskedZeroKxxPolicyTests: XCTestCase {
    private let rates = [44_100.0, 48_000.0]
    private let aliases: [UInt8] = [0x20, 0x40, 0x60, 0x80, 0xA0, 0xC0, 0xE0]
    private func c(_ note: UInt8 = 0, _ instrument: UInt8 = 0, _ volume: UInt8 = 0,
                   _ effect: UInt8 = 0, _ parameter: UInt8 = 0) -> PlaybackCell {
        .init(note: note, instrument: instrument, volumeColumn: volume, effectType: effect, effectParam: parameter)
    }
    private func fixture() throws -> PlaybackSong {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("reference-xm/generated/masked-zero-kxx-v1.xm").path
        return try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: path), modulePath: path)
    }
    private func song(_ base: PlaybackSong, _ target: PlaybackCell, linear: Bool = true, enabled: Bool = true,
                      channel: Int = 0, controls: [PlaybackCell]? = nil, speed: Int = 6,
                      route: String = "", priorRelease: Bool = false) -> PlaybackSong {
        let commands = controls ?? [c(), c(), c(0,0,0,14,0xE2)]
        let count = commands.count + 1
        var rows = base.patternsByIndex[0]!.rows.map { $0.cells + Array(repeating: c(), count: count - 4) }
        if route == "cold" { rows[0][0] = c() }
        if priorRelease { rows[3][0] = c(97) }
        for row in rows.indices { rows[row].swapAt(0,channel) }
        rows[4] = Array(repeating: c(),count: count); rows[4][channel] = target
        for (cell,index) in zip(commands,rows[4].indices.filter { $0 != channel }) { rows[4][index] = cell }
        let original = base.instrumentsByIndex[1]!, sample = original.samples[0], e = original.volumeEnvelope
        func pcm(_ instrument: Int, _ slot: Int, _ volume: Float, _ pan: UInt8, empty: Bool = false) -> PlaybackSample {
            let completed = route == "completed" && instrument == 1 && !empty
            return .init(instrumentIndex: instrument,sampleIndex: slot,
                pcm: empty ? [] : completed ? [0.25,0.25] : sample.pcm,volume: volume,panning: pan,
                relativeNote: 0,finetune: 0,baseSampleRate: 8363,
                loopStart: 0,loopLength: empty || completed ? 0 : sample.pcm.count,loopType: empty || completed ? 0 : 1)
        }
        let envelope = PlaybackVolumeEnvelope(enabled: enabled,points: e.points,sustainPointIndex: 1,
            loopStartPointIndex: nil,loopEndPointIndex: nil,typeFlags: enabled ? 3 : 0,fadeout: 256)
        let map: [Int]? = route == "nil" ? nil : Array(repeating: route == "missing" ? 15 : route == "empty" ? 2 : 0,count: 96)
        let instruments: [Int: PlaybackInstrument] = [
            1: .init(index: 1,samples: [pcm(1,0,0.75,192),pcm(1,2,0,0,empty: true)],volumeEnvelope: envelope,noteSampleMap: map),
            2: .init(index: 2,samples: [pcm(2,1,0.3125,64)],volumeEnvelope: envelope,noteSampleMap: Array(repeating: 1,count: 96))]
        return .init(title: base.title,orders: base.orders,
            patternsByIndex: [0: .init(index: 0,rows: rows.enumerated().map { .init(index: $0.offset,cells: $0.element) })],
            instrumentsByIndex: instruments,restartOrderIndex: 0,endBehavior: .stopAtEnd,
            initialTiming: .init(speed: speed,bpm: 125),usesLinearFrequencyTable: linear)
    }
    private func plan(_ input: PlaybackSong, _ rate: Double) -> PlaybackSongSyntheticPlan {
        PlaybackSongSyntheticAdapter.adapt(input,orderIndex: 0,sampleRate: rate)
    }
    private func voice(_ input: PlaybackSong, _ rate: Double, _ frames: Int) throws -> CSoftwareMixerVoiceDiagnostic {
        let consumer = UserLoopProducerPCMTests.Consumer(rate: rate)
        _ = try consumer.render([(RuntimeCMixerAdapterEventPlan.make(song: input,sampleRate: rate),frames)],partitions: [127,31])
        return try XCTUnwrap(consumer.mixer.voiceDiagnostic(forVoiceAt: try XCTUnwrap(consumer.voices[0])))
    }
    private func equivalent(_ p: PlaybackSongSyntheticPlan, _ blank: PlaybackSongSyntheticPlan,
                            file: StaticString = #filePath, line: UInt = #line) {
        // Raw command diagnostics deliberately differ; executable state and source ownership must not.
        XCTAssertEqual(p.pattern.events,blank.pattern.events,file: file,line: line)
        XCTAssertEqual(p.xmChannelRows.map(\.controls),blank.xmChannelRows.map(\.controls),file: file,line: line)
        XCTAssertEqual(p.xmEnvelopeTimeline?.channelUpdates,blank.xmEnvelopeTimeline?.channelUpdates,file: file,line: line)
        XCTAssertEqual(p.xmAudibleTimeline?.updates,blank.xmAudibleTimeline?.updates,file: file,line: line)
        XCTAssertEqual(p.diagnostics.keyOffEvents.filter(\.applied).map(\.scheduledFrame),
                       blank.diagnostics.keyOffEvents.filter(\.applied).map(\.scheduledFrame),file: file,line: line)
        XCTAssertFalse(p.diagnostics.eventMappings.contains(where: \.firstPlayableSampleFallbackUsed),file: file,line: line)
    }

    func testAllAliasesPreserveFreshBirthSelectionResetCacheAndWriters() throws {
        let base = try fixture()
        let cells = [c(),c(53,2),c(53),c(0,2),c(0,2,0x30),c(0,2,0xC5),c(0,2,0x91),c(97,2,0x30),c(0,0,0x71)]
        for linear in [true,false] { for rate in rates { for enabled in [true,false] {
            for cell in cells { for alias in aliases {
                let target = c(cell.note,cell.instrument,cell.volumeColumn,20,alias)
                let p = plan(song(base,target,linear: linear,enabled: enabled),rate)
                equivalent(p,plan(song(base,cell,linear: linear,enabled: enabled),rate))
                let inert = p.diagnostics.keyOffEvents.filter { $0.reason == .maskedZeroNoOp }
                XCTAssertFalse(inert.isEmpty); XCTAssertTrue(inert.allSatisfy { !$0.applied && $0.effectParam == alias && $0.scheduledFrame == nil })
                if cell.note == 53 && cell.instrument == 2 {
                    let birth = try XCTUnwrap(p.diagnostics.eventMappings.first { $0.source.rowIndex == 4 })
                    XCTAssertEqual(birth.instrumentIndex,2); XCTAssertEqual(birth.sampleIndex,1)
                    let raw = plan(song(base,c(53,2,0,20,0),linear: linear,enabled: enabled),rate)
                    XCTAssertFalse(raw.diagnostics.eventMappings.contains { $0.source.rowIndex == 4 })
                    XCTAssertEqual(raw.pattern.events[0].keyOffFrame,24*Int(rate/50))
                }
                if cell.note == 0 && cell.instrument == 2 {
                    let row = try XCTUnwrap(p.xmChannelRows.first { $0.source.rowIndex == 4 && $0.channelIndex == 0 })
                    XCTAssertEqual(row.controls.carriedInstrumentIndex,2); XCTAssertEqual(row.controls.activeInstrumentIndex,1)
                    XCTAssertEqual(row.controls.activeEventIndex,0); XCTAssertEqual(row.controls.triggeredSampleDefaultVolume,48)
                    XCTAssertEqual(row.controls.triggeredSampleDefaultPan,192); XCTAssertNotNil(row.instrumentOnlyReset)
                    let state = try XCTUnwrap(p.xmEnvelopeTimeline?.channelUpdates.first { $0.scheduledFrame == 24*Int(rate/50) })
                    XCTAssertTrue(state.state.keyOn); XCTAssertEqual(state.state.fadeoutAccumulator,32768)
                    XCTAssertEqual(state.state.volumeTick,0)
                }
                if cell.note == 97 { XCTAssertEqual(p.diagnostics.keyOffEvents.filter { $0.source.rowIndex == 4 && $0.applied }.map(\.syntheticTick),[0]) }
            } }
        } } }
    }

    func testFinalFxxAndLastEExOwnHeldPhasesInBothChannelOrders() throws {
        let base = try fixture()
        for linear in [true,false] { for rate in rates { for channel in [0,4] {
            for speed: UInt8 in [1,3,6] { for delays: [UInt8] in [[2,0],[0,1],[0,2]] {
                let commands = [c(0,0,0,14,0xE0|delays[0]),c(0,0,0,15,6),
                                c(0,0,0,14,0xE0|delays[1]),c(0,0,0,15,speed)]
                let p = plan(song(base,c(0,2,0x71,20,0x20),linear: linear,channel: channel,controls: commands),rate)
                equivalent(p,plan(song(base,c(0,2,0x71),linear: linear,channel: channel,controls: commands),rate))
                let row = p.diagnostics.rowTiming[4], ticks = Int(speed)*(Int(delays[1])+1)
                XCTAssertEqual(row.effectiveSpeed,Int(speed)); XCTAssertEqual(row.actualTickCount,ticks)
                XCTAssertEqual(row.rowStartFrame,24*Int(rate/50))
                for tick in 0..<ticks {
                    let clock = try XCTUnwrap(p.canonicalTickClock.coordinate(syntheticRow: 4,tick: tick,channel: channel))
                    XCTAssertEqual(clock.absoluteFrame,(24+tick)*Int(rate/50)); XCTAssertEqual(clock.localEffectPhase,tick%Int(speed))
                    XCTAssertEqual(clock.isFreshEntry,tick == 0)
                }
                XCTAssertFalse(p.diagnostics.keyOffEvents.contains(where: \.applied))
            } }
        } } }
    }

    func testRawK00NonrepeatAndNonzeroAliasReleaseOriginsRemainDistinct() throws {
        let base = try fixture()
        for linear in [true,false] { for rate in rates {
            let raw = plan(song(base,c(0,0,0x71,20,0),linear: linear,enabled: false),rate)
            XCTAssertEqual(raw.diagnostics.keyOffEvents.filter(\.applied).map(\.syntheticTick),[0])
            XCTAssertEqual(raw.pattern.events[0].keyOffFrame,24*Int(rate/50))
            for tick in 0..<18 {
                let frame = (24+tick)*Int(rate/50)
                let state = try XCTUnwrap(raw.xmEnvelopeTimeline?.channelUpdates.first { $0.scheduledFrame == frame })
                XCTAssertFalse(state.state.keyOn); XCTAssertEqual(state.state.fadeoutAccumulator,32768-(tick+1)*256)
                let target = try XCTUnwrap(raw.xmAudibleTimeline?.updatesByEvent[0]?.last { $0.scheduledFrame <= frame })
                XCTAssertEqual(target.amplitude,Float(tick)/64*Float(32768-(tick+1)*256)/32768)
            }
            for speed in [1,3,6] { for parameter: UInt8 in [1,0x21,0x1F,0x3F] {
                let p = plan(song(base,c(0,2,0,20,parameter),linear: linear,speed: speed),rate)
                let expected = Int(parameter&31)<speed ? stride(from: Int(parameter&31),to: speed*3,by: speed).map { $0 } : []
                XCTAssertEqual(p.diagnostics.keyOffEvents.filter(\.applied).map(\.syntheticTick),expected)
                XCTAssertEqual(p.pattern.events[0].keyOffFrame,expected.first.map { (4*speed+$0)*Int(rate/50) })
                if expected.isEmpty { XCTAssertTrue(p.diagnostics.keyOffEvents.allSatisfy { $0.reason == .outOfRowNoOp }) }
            } }
        } }
    }

    func testColdUnavailableCompletedAndReleasedOwnersDoNotAcquireMaskedRelease() throws {
        let base = try fixture()
        for linear in [true,false] { for rate in rates { for route in ["cold","nil","missing","empty","completed","released"] {
            let target = c(0,0,0x71,20,0x20), input = song(base,target,linear: linear,route: route,priorRelease: route == "released")
            let p = plan(input,rate)
            equivalent(p,plan(song(base,c(0,0,0x71),linear: linear,route: route,priorRelease: route == "released"),rate))
            XCTAssertFalse(p.diagnostics.keyOffEvents.contains { $0.source.rowIndex == 4 && $0.applied })
            if ["nil","missing","empty"].contains(route) { XCTAssertTrue(p.pattern.events.isEmpty) }
            if route == "cold" { XCTAssertEqual(p.diagnostics.eventMappings.map { $0.source.rowIndex },[6]) }
            if route == "released" {
                let states = p.xmEnvelopeTimeline!.channelUpdates.filter { $0.source.rowIndex == 4 }
                XCTAssertTrue(states.allSatisfy { !$0.state.keyOn })
                XCTAssertEqual(states.first?.state.fadeoutAccumulator,30976)
                XCTAssertEqual(p.pattern.events[0].keyOffFrame,18*Int(rate/50))
            }
            if route == "completed" {
                let frame = 30*Int(rate/50), blank = song(base,c(0,0,0x71),linear: linear,route: route)
                let before = try voice(input,rate,frame-1), blankBefore = try voice(blank,rate,frame-1)
                let after = try voice(input,rate,frame+1), blankAfter = try voice(blank,rate,frame+1)
                XCTAssertEqual(before,blankBefore); XCTAssertEqual(after,blankAfter)
                // Ordinary slides retain their legacy gain cache; Kxx must add no release or output change.
                XCTAssertEqual(before.gain,37.0/64); XCTAssertEqual(after.gain,38.0/64)
                XCTAssertFalse(before.active); XCTAssertFalse(after.active)
                XCTAssertEqual(after.samplePosition,before.samplePosition)
                XCTAssertEqual(after.envelopeSemanticState,before.envelopeSemanticState)
                XCTAssertEqual(after.audibleOutputState,before.audibleOutputState)
                for enabled in [true,false] {
                    let quiet = song(base,c(0,0,0,20,0x20),linear: linear,enabled: enabled,route: route)
                    let snapshot = try voice(quiet,rate,frame-1)
                    XCTAssertFalse(snapshot.active); XCTAssertEqual(try voice(quiet,rate,frame+1),snapshot)
                }
            }
            if !["nil","missing","empty"].contains(route) {
                let birth = try XCTUnwrap(p.diagnostics.eventMappings.first { $0.source.rowIndex == 6 })
                XCTAssertEqual(birth.instrumentIndex,1); XCTAssertEqual(birth.sampleIndex,0)
                let state = try XCTUnwrap(p.xmEnvelopeTimeline?.channelUpdates.first { $0.source.rowIndex == 6 })
                XCTAssertTrue(state.state.keyOn); XCTAssertEqual(state.state.fadeoutAccumulator,32768)
            }
        } } }
    }

    func testVersionedWitnessPCMSourceCursorAndNativeContinuationAtHeldBoundaries() throws {
        let base = try fixture()
        XCTAssertEqual(base.patternsByIndex[0]?.rows[4].cells[0],c(0,0,0,20,0x20))
        XCTAssertEqual(base.patternsByIndex[0]?.rows[4].cells[3],c(0,0,0,14,0xE2))
        for linear in [true,false] { for rate in rates { for enabled in [true,false] {
            let input = song(base,c(0,0,0x71,20,0x20),linear: linear,enabled: enabled)
            let blank = song(base,c(0,0,0x71),linear: linear,enabled: enabled)
            let request = PlaybackSongOfflineRenderRequest(song: input,config: .init(sampleRate: rate,channelCount: 1),rows: 8)
            let renderer = PlaybackSongOfflineRenderer(), full = renderer.render(request), tickFrames = Int(rate/50)
            XCTAssertEqual(full.block.interleavedPCM,renderer.render(.init(song: blank,config: request.config,rows: 8)).block.interleavedPCM)
            XCTAssertEqual(full.diagnostics.eventMappings.map { $0.source.rowIndex },[0,6])
            let event = full.plan.pattern.events[0]
            for tick in [6,12] {
                let due = (24+tick)*tickFrames
                let target = try XCTUnwrap(full.plan.xmAudibleTimeline?.updatesByEvent[0]?.first { $0.scheduledFrame == due })
                XCTAssertEqual(target.amplitude,Float(32+tick)/64*(enabled ? 0.75 : 1))
                for offset in [-1,0,1] {
                    let frame = due+offset, position = (Double(frame)*event.playbackStep).truncatingRemainder(dividingBy: 256)
                    let index = Int(position), fraction = Float(position-Double(index))
                    let pcm = event.sample.monoPCM[index]+(event.sample.monoPCM[(index+1)%256]-event.sample.monoPCM[index])*fraction
                    let progress = Float(tickFrames+offset)/Float(tickFrames)
                    let volume = Float(32+tick-2)/64 + progress/64
                    XCTAssertEqual(full.block.interleavedPCM[frame],pcm*volume*(enabled ? 0.75 : 1),accuracy: 0.0000001)
#if DEBUG
                    XCTAssertEqual(renderer.renderWindowedAtFrameBoundariesForTesting(request,boundaries: [frame]).block.interleavedPCM,full.block.interleavedPCM)
#endif
                }
                let consumer = UserLoopProducerPCMTests.Consumer(rate: rate)
                _ = try consumer.render([(RuntimeCMixerAdapterEventPlan.make(song: input,sampleRate: rate),due+1)],partitions: [1,127,31,509])
                let voice = try XCTUnwrap(consumer.mixer.voiceDiagnostic(forVoiceAt: try XCTUnwrap(consumer.voices[0])))
                XCTAssertTrue(voice.active); XCTAssertEqual(voice.sampleStep,event.playbackStep)
                if let expected = full.plan.xmEnvelopeTimeline?.channelUpdates.first(where: { $0.scheduledFrame == due && $0.channelIndex == 0 }) {
                    XCTAssertEqual(voice.envelopeSemanticState,expected.state)
                }
                XCTAssertEqual(voice.samplePosition,(Double(due+1)*event.playbackStep).truncatingRemainder(dividingBy: 256))
            }
            for cap in [1,3] {
                XCTAssertEqual(renderer.renderWindowed(request,windowRows: cap).block.interleavedPCM,full.block.interleavedPCM)
                let producer = try PlaybackSongUserLoopProducer(song: input,initialPosition: input.startPosition!,sampleRate: rate,
                    sourceGeneration: 7,transportEpoch: 9,mode: .finiteSong)
                var batches = [(RuntimeCMixerAdapterEventPlan,Int)]()
                for _ in 0..<16 {
                    let batch = try producer.next(minimumHorizonFrames: Int.max,maximumRows: cap)
                    for update in batch.adapterPlan.plan?.xmEnvelopeTimeline?.channelUpdates ?? []
                        where update.scheduledFrame >= batch.startFrame && update.scheduledFrame < batch.endFrame {
                        if let expected = full.plan.xmEnvelopeTimeline?.channelUpdates.first(where: {
                            $0.channelIndex == update.channelIndex && $0.scheduledFrame == update.scheduledFrame }) {
                            XCTAssertEqual(update.state,expected.state)
                        } else { XCTAssertEqual(update.state,MixerEnvelopeSemanticState()) } // Full neutral records are sparse.
                    }
                    batches.append((batch.adapterPlan,batch.endFrame)); if batch.terminalStopReason != nil { break }
                }
                XCTAssertEqual(try UserLoopProducerPCMTests.Consumer(rate: rate).render(batches,partitions: [1,127,31,509]),full.block.interleavedPCM)
            }
            let session = PlaybackSongOfflineRenderSession(request: request); var partitioned = [Float]()
            for frames in [30*tickFrames-1,1,1,6*tickFrames-2,1,1] { partitioned += session.render(frames: frames).interleavedPCM }
            partitioned += session.render(frames: request.boundedFrameCount-partitioned.count).interleavedPCM
            XCTAssertEqual(partitioned,full.block.interleavedPCM)
        } } }
    }
}
