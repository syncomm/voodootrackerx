import Foundation
@testable import VoodooTrackerXPlaybackSupport
import XCTest

/// F00 is an intentional timing no-op; raw command evidence remains distinct from execution.
final class F00SafeTimingPolicyTests: XCTestCase {
    private let rates = [44_100.0, 48_000.0]
    private func c(_ effect: UInt8 = 0, _ value: UInt8 = 0, note: UInt8 = 0,
                   instrument: UInt8 = 0) -> PlaybackCell {
        .init(note: note, instrument: instrument, volumeColumn: 0, effectType: effect, effectParam: value)
    }
    private func song(_ patterns: [[[PlaybackCell]]], linear: Bool = true, speed: Int = 4,
                      bpm: Int = 137, zeros: Bool = true) -> PlaybackSong {
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: (0..<256).map { Float(($0 * 137 + 31) % 16384 - 8192) / 32768 },
            volume: 0.75, panning: 160, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
            loopStart: 0, loopLength: 256, loopType: 1)
        let envelope = PlaybackVolumeEnvelope(enabled: true,
            points: [.init(tick: 0, value: 64), .init(tick: 3, value: 48), .init(tick: 9, value: 24)],
            sustainPointIndex: 1, loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: 3, fadeout: 128)
        let bank = Dictionary(uniqueKeysWithValues: patterns.enumerated().map { index, rows in
            (index, PlaybackPattern(index: index, rows: rows.enumerated().map { row, cells in
                .init(index: row, cells: cells.map { cell in
                    !zeros && cell.effectType == 15 && cell.effectParam == 0
                        ? c(note: cell.note, instrument: cell.instrument) : cell
                })
            }))
        })
        return .init(title: "Public F00 safe timing", orders: patterns.indices.map { .init(orderIndex: $0, patternIndex: $0) },
            patternsByIndex: bank, instrumentsByIndex: [1: .init(index: 1, samples: [sample],
                volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))],
            restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: speed, bpm: bpm),
            usesLinearFrequencyTable: linear)
    }
    private func adapt(_ input: PlaybackSong, _ rate: Double, origin: PlaybackPosition? = nil) -> PlaybackSongSyntheticPlan {
        PlaybackSongSyntheticAdapter.adapt(input, startOrderIndex: 0, orderCount: input.orders.count,
            sampleRate: rate, initialPosition: origin)
    }
    private func equivalent(_ p: PlaybackSongSyntheticPlan, _ blank: PlaybackSongSyntheticPlan,
                            file: StaticString = #filePath, line: UInt = #line) {
        // Raw cell/effect diagnostics may differ. Executed timing, ownership and output may not.
        XCTAssertEqual(p.diagnostics.rowTiming, blank.diagnostics.rowTiming, file: file, line: line)
        XCTAssertEqual(p.diagnostics.rowMappings, blank.diagnostics.rowMappings, file: file, line: line)
        XCTAssertEqual(p.diagnostics.traversalStopReason, blank.diagnostics.traversalStopReason, file: file, line: line)
        XCTAssertEqual(p.pattern.events, blank.pattern.events, file: file, line: line)
        XCTAssertEqual(p.xmChannelRows.map(\.controls), blank.xmChannelRows.map(\.controls), file: file, line: line)
        XCTAssertEqual(p.xmEnvelopeTimeline?.channelUpdates, blank.xmEnvelopeTimeline?.channelUpdates, file: file, line: line)
        XCTAssertEqual(p.xmAudibleTimeline?.updates, blank.xmAudibleTimeline?.updates, file: file, line: line)
        XCTAssertEqual(p.diagnostics.keyOffEvents.filter(\.applied).map(\.scheduledFrame),
                       blank.diagnostics.keyOffEvents.filter(\.applied).map(\.scheduledFrame), file: file, line: line)
        XCTAssertFalse(p.diagnostics.eventMappings.contains(where: \.firstPlayableSampleFallbackUsed), file: file, line: line)
    }
    private func clock(_ p: PlaybackSongSyntheticPlan, _ rate: Double, speeds: [Int], bpms: [Int], ticks: [Int]) throws {
        XCTAssertEqual(p.diagnostics.rowTiming.map(\.effectiveSpeed), speeds)
        XCTAssertEqual(p.diagnostics.rowTiming.map(\.effectiveBPM), bpms)
        XCTAssertEqual(p.diagnostics.rowTiming.map(\.actualTickCount), ticks)
        var exact = 0.0, ordinal = 0
        for row in speeds.indices {
            let timing = p.diagnostics.rowTiming[row], unit = rate * 2.5 / Double(bpms[row])
            XCTAssertEqual(timing.rowStartExactFrame, exact)
            XCTAssertEqual(timing.rowStartFrame, Int(exact.rounded(.down)))
            XCTAssertGreaterThan(timing.rowDurationFrames, 0)
            for tick in 0..<ticks[row] {
                let coordinate = try XCTUnwrap(p.canonicalTickClock.coordinate(syntheticRow: row, tick: tick, channel: 0))
                XCTAssertEqual(coordinate.absoluteFrame, Int((exact + Double(tick) * unit).rounded(.down)))
                XCTAssertEqual(coordinate.canonicalTickOrdinal, ordinal + tick)
                XCTAssertEqual(coordinate.localEffectPhase, tick % speeds[row])
                XCTAssertEqual(coordinate.isFreshEntry, tick == 0)
            }
            XCTAssertNil(p.canonicalTickClock.coordinate(syntheticRow: row, tick: ticks[row], channel: 0))
            exact += (unit * Double(speeds[row])) * Double(ticks[row] / speeds[row]); ordinal += ticks[row]
        }
        XCTAssertEqual(p.diagnostics.rowTiming.last?.rowEndExactFrame, exact)
        XCTAssertEqual(p.canonicalTickClock.totalCanonicalTicks, ordinal)
        XCTAssertNil(p.canonicalTickClock.coordinate(syntheticRow: speeds.count, tick: 0, channel: 0))
    }

    func testF00PreservesInheritedTimingAndNonzeroChannelWriters() throws {
        var cases: [([PlaybackCell], Int, Int)] = [([c(15)], 5, 143), ([c(15), c(15), c(15)], 5, 143)]
        for value: UInt8 in [1, 3, 6, 31, 32, 150, 137] {
            for commands in [[c(15), c(15, value)], [c(15, value), c(15)]] {
                cases.append((commands, value < 32 ? Int(value) : 5, value < 32 ? 143 : Int(value)))
            }
        }
        cases += [([c(15, 1), c(15), c(15, 3), c(15, 137), c(15)], 3, 137),
                  ([c(15, 3), c(15, 1), c(15), c(15, 150)], 1, 150),
                  ([c(15, 150), c(15), c(15, 32), c(15, 6), c(15)], 6, 32)]
        for linear in [true, false] { for rate in rates { for (commands, speed, bpm) in cases {
            let rows = [[c(note: 49, instrument: 1), c(15, 5), c(15, 143)], commands,
                        [c(15), c(15)], [c(15, 6), c(15, 150), c(15)], [c()]]
            let input = song([rows], linear: linear), blank = song([rows], linear: linear, zeros: false)
            let p = adapt(input, rate)
            equivalent(p, adapt(blank, rate))
            try clock(p, rate, speeds: [5, speed, speed, 6, 6], bpms: [143, bpm, bpm, 150, 150],
                      ticks: [5, speed, speed, 6, 6])
            let raw = p.diagnostics.timingChanges.filter { $0.kind == .ignoredF00 }
            XCTAssertFalse(raw.isEmpty)
            XCTAssertTrue(raw.allSatisfy { !$0.applied && $0.effectType == 15 && $0.effectParam == 0
                && $0.speedBefore == $0.speedAfter && $0.bpmBefore == $0.bpmAfter })
            XCTAssertEqual(PlaybackSongDuration.seconds(for: input), PlaybackSongDuration.seconds(for: blank))
        } } }
    }

    func testF00KeepsHeldDelayReleaseClocksAndSourceBirths() throws {
        let cases: [(Int, UInt8, UInt8)] = [(1, 2, 0), (1, 2, 1), (3, 0, 1), (3, 1, 1), (3, 2, 0), (3, 2, 3)]
        for linear in [true, false] { for rate in rates { for (speed, delay, noteDelay) in cases {
            let rows = [[c(note: 49, instrument: 1), c(15)],
                [c(14, 0xD0 | noteDelay, note: 53, instrument: 1), c(14, 0xE0 | delay), c(15, UInt8(speed)), c(15)],
                [c(20, 0x21), c(15)], [c(14, 0xD1, note: 97), c(14, 0xE1), c(15)],
                [c(14, 0xD3, note: 55, instrument: 1), c(15)], [c(note: 97), c(15)],
                [c(note: 60, instrument: 1), c(15, 6), c(15, 150), c(15)]]
            let p = adapt(song([rows], linear: linear), rate)
            equivalent(p, adapt(song([rows], linear: linear, zeros: false), rate))
            let held = speed * (Int(delay) + 1)
            try clock(p, rate, speeds: [4, speed, speed, speed, speed, speed, 6],
                bpms: [137, 137, 137, 137, 137, 137, 150], ticks: [4, held, speed, speed * 2, speed, speed, 6])
            let births = p.diagnostics.eventMappings.filter { $0.source.rowIndex == 1 }
            let expected = Int(noteDelay) < speed ? stride(from: Int(noteDelay), to: held, by: speed).map { $0 } : []
            XCTAssertEqual(births.map(\.syntheticTick), expected)
            XCTAssertTrue(births.allSatisfy { $0.instrumentIndex == 1 && $0.sampleIndex == 0 })
            XCTAssertTrue(p.pattern.events.allSatisfy { $0.initialSourceFrame == 0 })
            XCTAssertFalse(p.diagnostics.eventMappings.contains { $0.source.rowIndex == 4 })
            XCTAssertFalse(p.diagnostics.keyOffEvents.contains { $0.source.rowIndex == 2 && $0.applied && speed == 1 })
            XCTAssertEqual(p.diagnostics.keyOffEvents.filter { $0.source.rowIndex == 5 && $0.applied }.map(\.syntheticTick), [0])
        } } }
    }

    func testF00PreservesTraversalPrecedenceFiniteEndAndBoundedAuthoredCycles() throws {
        for linear in [true, false] { for rate in rates {
            let loop = [[c(note: 49, instrument: 1), c(14, 0x60), c(15)], [c(), c(15)],
                        [c(), c(14, 0x61), c(14, 0xE1), c(15)], [c(), c(15)]]
            let p = adapt(song([loop], linear: linear), rate)
            equivalent(p, adapt(song([loop], linear: linear, zeros: false), rate))
            XCTAssertEqual(p.diagnostics.rowMappings.map(\.source.rowIndex), [0, 1, 2, 1, 2, 3])
            XCTAssertEqual(p.diagnostics.traversalStopReason, .songEnd)
            for reversed in [false, true] {
                let commands = reversed ? [c(13, 1), c(15), c(11, 1)] : [c(11, 1), c(15), c(13, 1)]
                let patterns = [[commands], [[c(15)], [c(15)], [c(15)]]]
                let q = adapt(song(patterns, linear: linear), rate)
                equivalent(q, adapt(song(patterns, linear: linear, zeros: false), rate))
                XCTAssertEqual(q.diagnostics.rowMappings[1].source,
                    .init(orderIndex: 1, patternIndex: 1, rowIndex: reversed ? 0 : 1))
                XCTAssertEqual(q.diagnostics.traversalStopReason, .songEnd)
            }
            let cycle = [[[c(note: 49, instrument: 1), c(15)], [c(11), c(15)]]]
            let input = song(cycle, linear: linear), blank = song(cycle, linear: linear, zeros: false)
            let guarded = adapt(input, rate)
            equivalent(guarded, adapt(blank, rate))
            XCTAssertEqual(guarded.diagnostics.traversalStopReason, .traversalGuardHit)
            XCTAssertTrue(guarded.diagnostics.traversalGuardHit)
            XCTAssertNil(PlaybackSongDuration.seconds(for: input))
            let producer = try PlaybackSongUserLoopProducer(song: input, initialPosition: input.startPosition!,
                sampleRate: rate, sourceGeneration: 7, transportEpoch: 9, mode: .finiteSong)
            let control = try PlaybackSongUserLoopProducer(song: blank, initialPosition: blank.startPosition!,
                sampleRate: rate, sourceGeneration: 7, transportEpoch: 9, mode: .finiteSong)
            var visited = [Int](), end = 0
            for _ in 0..<4 {
                let a = try producer.next(minimumHorizonFrames: Int.max, maximumRows: 3)
                let b = try control.next(minimumHorizonFrames: Int.max, maximumRows: 3)
                XCTAssertEqual(a.startFrame, end); XCTAssertGreaterThan(a.endFrame, a.startFrame)
                XCTAssertEqual(a.endFrame, b.endFrame); XCTAssertEqual(a.adapterPlan.events, b.adapterPlan.events)
                XCTAssertNil(a.terminalStopReason)
                visited += try XCTUnwrap(a.adapterPlan.plan).diagnostics.rowMappings.map(\.source.rowIndex)
                end = a.endFrame
            }
            XCTAssertEqual(visited, Array(repeating: [0, 1], count: 6).flatMap { $0 })
        } }
    }

    func testF00WholeSplitWindowStreamAndSharedCRuntimePCMRemainIdentical() throws {
        let rows = [[c(note: 49, instrument: 1), c(15, 3), c(15, 137), c(15)],
                    [c(15), c(14, 0xE2)], [c(note: 97), c(15)],
                    [c(15, 6), c(15, 150), c(15)], [c(note: 55, instrument: 1), c(15)]]
        for linear in [true, false] { for rate in rates {
            let input = song([rows], linear: linear), blank = song([rows], linear: linear, zeros: false)
            let request = PlaybackSongOfflineRenderRequest(song: input, config: .init(sampleRate: rate, channelCount: 1), rows: 5)
            let renderer = PlaybackSongOfflineRenderer(), full = renderer.render(request)
            let expected = renderer.render(.init(song: blank, config: request.config, rows: 5)).block.interleavedPCM
            XCTAssertEqual(full.block.interleavedPCM, expected); XCTAssertTrue(expected.contains { $0 != 0 })
            let due = try XCTUnwrap(full.plan.canonicalTickClock.coordinate(syntheticRow: 1, tick: 3, channel: 0)).absoluteFrame
            XCTAssertEqual(renderer.render(request, splitFrameCounts: [due - 1, 1, 1, request.boundedFrameCount - due - 1])
                .block.interleavedPCM, expected)
            for cap in [1, 3] {
                XCTAssertEqual(renderer.renderWindowed(request, windowRows: cap).block.interleavedPCM, expected)
                var streamed = [Float]()
                let result = renderer.renderWindowedStreaming(request, windowRows: cap) { _, _, _, block in
                    streamed += block.interleavedPCM
                }
                XCTAssertEqual(result.renderedFrameCount, request.boundedFrameCount); XCTAssertEqual(streamed, expected)
                let producer = try PlaybackSongUserLoopProducer(song: input, initialPosition: input.startPosition!,
                    sampleRate: rate, sourceGeneration: 7, transportEpoch: 9, mode: .finiteSong)
                var batches = [(RuntimeCMixerAdapterEventPlan, Int)](), terminal: PlaybackSongSyntheticTraversalStopReason?
                for _ in 0..<8 {
                    let batch = try producer.next(minimumHorizonFrames: Int.max, maximumRows: cap)
                    batches.append((batch.adapterPlan, batch.endFrame)); terminal = batch.terminalStopReason
                    if terminal != nil { break }
                }
                XCTAssertEqual(terminal, .songEnd); XCTAssertEqual(batches.last?.1, request.boundedFrameCount)
                XCTAssertEqual(try UserLoopProducerPCMTests.Consumer(rate: rate).render(batches, partitions: [1, 127, 31, 509]), expected)
            }
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: input, sampleRate: rate)
            let control = RuntimeCMixerAdapterEventPlan.make(song: blank, sampleRate: rate)
            XCTAssertEqual(runtime.events, control.events)
            for end in [due - 1, due, due + 1] {
                let a = UserLoopProducerPCMTests.Consumer(rate: rate), b = UserLoopProducerPCMTests.Consumer(rate: rate)
                XCTAssertEqual(try a.render([(runtime, end)], partitions: [127, 31]),
                               try b.render([(control, end)], partitions: [1, 509]))
                let voice = try XCTUnwrap(a.mixer.voiceDiagnostic(forVoiceAt: try XCTUnwrap(a.voices[0])))
                XCTAssertEqual(voice, b.mixer.voiceDiagnostic(forVoiceAt: try XCTUnwrap(b.voices[0])))
                XCTAssertTrue(voice.active)
                XCTAssertEqual(voice.samplePosition, (Double(end) * full.plan.pattern.events[0].playbackStep).truncatingRemainder(dividingBy: 256))
            }
        } }
    }

    func testF00RawCommandsColdOriginsAndFreshPlaybackKeepIndependentTiming() throws {
        let patterns = [[[c(15, 1), c(15, 32)]],
            [[c(note: 49, instrument: 1), c(15)], [c(15, 3), c(15, 150), c(15)],
             [c(note: 97), c(15)], [c(note: 53, instrument: 1), c(15)]]]
        for linear in [true, false] { for rate in rates { for row in [0, 2] {
            let input = song(patterns, linear: linear), blank = song(patterns, linear: linear, zeros: false)
            let origin = PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: row)
            let p = adapt(input, rate, origin: origin)
            equivalent(p, adapt(blank, rate, origin: origin))
            XCTAssertEqual(p.diagnostics.rowMappings.map(\.source.rowIndex), Array(row..<4))
            XCTAssertEqual(p.diagnostics.rowTiming.first?.source, origin)
            XCTAssertEqual(p.diagnostics.rowTiming.first?.rowStartFrame, 0)
            XCTAssertEqual(p.diagnostics.rowTiming.first?.effectiveSpeed, 4)
            XCTAssertEqual(p.diagnostics.rowTiming.first?.effectiveBPM, 137)
            let producer = try PlaybackSongUserLoopProducer(song: input, initialPosition: origin,
                sampleRate: rate, sourceGeneration: 7, transportEpoch: 9, mode: .finiteSong)
            let first = try producer.next(minimumHorizonFrames: Int.max, maximumRows: 1)
            XCTAssertEqual(first.adapterPlan.plan?.diagnostics.rowTiming.first?.effectiveSpeed, 4)
            XCTAssertEqual(first.adapterPlan.plan?.diagnostics.rowTiming.first?.effectiveBPM, 137)
            XCTAssertEqual(input.patternsByIndex[1]?.rows[row].cells[1], c(15))
            XCTAssertEqual(XMEffectCommandDisplay.formatEffectField(effectType: 15, effectParam: 0), "F00")
            _ = RuntimeCMixerAdapterEventPlan.make(song: input, sampleRate: rate)
            let fresh = song([[[c(note: 49, instrument: 1), c(15)], [c(15)]]], linear: linear, speed: 1, bpm: 150)
            try clock(adapt(fresh, rate), rate, speeds: [1, 1], bpms: [150, 150], ticks: [1, 1])
        } } }
        // Invalid header clamping is an existing independent boundary, not an F00 reset policy.
        let invalid = song([[[c(15)], [c()]]], speed: 0, bpm: 0)
        let p = adapt(invalid, 48_000)
        equivalent(p, adapt(song([[[c(15)], [c()]]], speed: 0, bpm: 0, zeros: false), 48_000))
        XCTAssertEqual(p.diagnostics.rowTiming.map(\.effectiveSpeed), [1, 1])
        XCTAssertEqual(p.diagnostics.rowTiming.map(\.effectiveBPM), [1, 1])
    }
}
