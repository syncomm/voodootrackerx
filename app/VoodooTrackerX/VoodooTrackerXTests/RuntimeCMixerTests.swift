import AppKit
import AudioToolbox
import CoreAudio
import XCTest
import Synchronization

final class OrdinaryEDGainRuntimeTests: XCTestCase {
    func testMappedOrdinaryEDGainReachesCOnceWithExactFramesCursorAndPCM() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            for header in [0, 32, 64] { for delay in [0, 1] {
                let samples = [PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                    pcm: Array(repeating: -0.25, count: 128), volume: 1, relativeNote: 0,
                    finetune: 0, baseSampleRate: 8363, loopLength: 128, loopType: 1),
                    PlaybackSample(instrumentIndex: 1, sampleIndex: 1,
                    pcm: Array(repeating: 0.5, count: 128), volume: Float(header) / 64, relativeNote: 0,
                    finetune: 0, baseSampleRate: 8363, loopLength: 128, loopType: 1)]
                let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                    makePlaybackRow(index: 0, note: 52, instrument: 1, effectType: 14,
                        effectParam: UInt8(0xD0 + delay)), makePlaybackRow(index: 1),
                    makePlaybackRow(index: 2, effectType: 12, effectParam: 32), makePlaybackRow(index: 3)
                ]], instrumentsByIndex: [1: .init(index: 1, samples: samples,
                    noteSampleMap: Array(repeating: 1, count: 96))], initialTiming: .init(speed: 6, bpm: 125),
                    usesLinearFrequencyTable: linear)
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 4)
                let renderer = PlaybackSongOfflineRenderer(), offline = renderer.render(request)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let plan = try XCTUnwrap(runtime.plan), birth = delay * Int(rate / 50)
                let onset = Int(rate * 0.005), reveal = 12 * Int(rate / 50)
                XCTAssertEqual(plan, offline.plan)
                XCTAssertEqual(plan.pattern.events.map(\.gain), [Float(header) / 64])
                XCTAssertEqual(plan.pattern.events.map(\.scheduledStartFrame), [birth])
                XCTAssertEqual(plan.diagnostics.eventMappings.map(\.sampleIndex), [1])
                XCTAssertEqual(renderer.renderWindowed(request, windowRows: 1).block.interleavedPCM,
                    offline.block.interleavedPCM)
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
                for boundary in [birth, birth + onset + 1, reveal, reveal + 1, offline.block.frameCount] {
                    while pcm.count < boundary {
                        pcm += renderCoreAudioRuntimePCM(core, frames: min(997, boundary - pcm.count))
                        applied += core.drainAppliedAdapterEventDiagnostics()
                    }
                    if boundary == birth {
                        XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    } else {
                        let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                        XCTAssertTrue(voice.active)
                        XCTAssertEqual(core.snapshot().activeVoiceCount, 1)
                        let cursor = (Double(boundary - birth) * plan.pattern.events[0].playbackStep)
                            .truncatingRemainder(dividingBy: 128)
                        XCTAssertEqual(voice.samplePosition, cursor, accuracy: 1e-8)
                        if boundary < reveal {
                            XCTAssertEqual(voice.audibleOutputState?.target[0], Float(header) / 64)
                        }
                    }
                }
                XCTAssertEqual(pcm, offline.block.interleavedPCM)
                XCTAssertEqual(pcm[birth], 0)
                XCTAssertEqual(pcm[birth + onset / 2], Float(header) / 256)
                XCTAssertEqual(pcm[birth + onset], Float(header) / 128)
                XCTAssertEqual(pcm[18 * Int(rate / 50)], 0.25)
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 &&
                    $0.appliedFrame == UInt64($0.event.scheduledFrame) })
                XCTAssertEqual(applied.filter { if case .noteTrigger = $0.result { return true }; return false }.count, 1)
            } }
        } }
    }
}

/// Genuine saturation controls keep all native slots live; no ended-source leak is involved.
final class RuntimeMixerAdmissionFailureTests: XCTestCase {
    private func core(_ rate: Double = 48_000) -> RuntimeCMixerRenderCore {
        RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 1024,
            outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
    }

    private func fill(_ core: RuntimeCMixerRenderCore, count: Int = 256) {
        let sample = makePlaybackSample(pcm: [0.0001, -0.0002, 0.0003, 0.0004],
            baseSampleRate: core.config.sampleRate, loopStart: 0, loopLength: 4, loopType: 1)
        for channel in 0..<count {
            XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: channel)))
        }
        XCTAssertEqual(core.snapshot().loadedVoiceCount, count)
        XCTAssertEqual(core.snapshot().activeVoiceCount, count)
    }

    private func birth(_ id: Int, frame: Int) -> RuntimeCMixerAdapterEvent {
        let mapping = makeSyntheticEventMapping(channelIndex: id, eventIndex: id)
        let event = SyntheticTrackerEvent(row: 0, scheduledStartFrame: frame,
            sample: .init(monoPCM: [0.25, -0.25, 0.5, -0.5]), gain: 0.001,
            loop: .init(mode: .forward, startFrame: 0, endFrame: 4))
        return RuntimeCMixerAdapterEvent(id: id, source: mapping.source, channelIndex: id,
            syntheticTick: 0, scheduledFrame: frame,
            action: .noteTrigger(eventIndex: id, event: event, mapping: mapping), categories: ["note_trigger"])
    }

    func testExactPrefixAndFrozenFailureAcrossRatesAndCallbackPartitions() throws {
        for rate in [44_100.0, 48_000] { for quantum in [511, 512, 513] {
            for failureFrame in [0, quantum / 2, quantum - 1, quantum, quantum + 1] {
                let candidate = core(rate), control = core(rate)
                fill(candidate); fill(control)
                candidate.configureAdapterEventScheduleForTesting([
                    birth(256, frame: failureFrame), birth(257, frame: failureFrame),
                    birth(258, frame: failureFrame + 1)], runtimeFrameOffset: 0)
                var actual = [Float](), expected = [Float]()
                for _ in 0..<3 {
                    actual += renderCoreAudioRuntimePCM(candidate, frames: quantum)
                    expected += renderCoreAudioRuntimePCM(control, frames: quantum)
                }
                XCTAssertEqual(Array(actual.prefix(failureFrame)), Array(expected.prefix(failureFrame)))
                XCTAssertTrue(actual.dropFirst(failureFrame).allSatisfy { $0 == 0 })
                XCTAssertEqual(candidate.snapshot().currentFrame, UInt64(failureFrame))
                let fault = try XCTUnwrap(candidate.consumeAdmissionFault())
                XCTAssertEqual(fault.reason, .voiceCapacity)
                XCTAssertEqual(fault.plannedFrame, failureFrame)
                XCTAssertEqual(fault.actualFrame, UInt64(failureFrame))
                XCTAssertEqual(fault.eventID, 256)
                XCTAssertEqual(fault.loaded, 256)
                XCTAssertEqual(fault.active, 256)
                XCTAssertNil(candidate.consumeAdmissionFault())
                XCTAssertNil(candidate.adapterVoiceDiagnosticForTesting(eventIndex: 256))
                XCTAssertTrue(candidate.drainAppliedAdapterEventDiagnostics().isEmpty)
                XCTAssertEqual(candidate.snapshot().appliedPlannedEventCount, 0)
                XCTAssertEqual(candidate.snapshot().eventQueueBacklogCount, 3)
            }
        } }
    }

    func testFirstMiddleLastRejectedBurstRetainsOnlyAcceptedPrefix() throws {
        for precedingBirths in 0...2 {
            let candidate = core()
            fill(candidate, count: 256 - precedingBirths)
            let events = (0..<3).map { birth(300 + $0, frame: 17) } + [birth(400, frame: 18)]
            candidate.configureAdapterEventScheduleForTesting(events, runtimeFrameOffset: 0)
            _ = renderCoreAudioRuntimePCM(candidate, frames: 32)
            let fault = try XCTUnwrap(candidate.consumeAdmissionFault())
            XCTAssertEqual(fault.eventID, 300 + precedingBirths)
            XCTAssertEqual(candidate.drainAppliedAdapterEventDiagnostics().map { $0.event.id },
                Array(300..<(300 + precedingBirths)))
            XCTAssertEqual(candidate.snapshot().appliedPlannedEventCount, UInt64(precedingBirths))
            XCTAssertEqual(candidate.snapshot().eventQueueBacklogCount, 4 - precedingBirths)
            for index in precedingBirths..<3 {
                XCTAssertNil(candidate.adapterVoiceDiagnosticForTesting(eventIndex: 300 + index))
            }
        }
    }

    func testStickyFaultSurvivesPlanReplacementConsumptionAndLockedCallbackUntilReset() throws {
        let candidate = core()
        fill(candidate)
        let cached = renderCoreAudioRuntimePCM(candidate, frames: 32)
        XCTAssertTrue(cached.contains { $0 != 0 })
        candidate.configureAdapterEventScheduleForTesting([birth(256, frame: 48)], runtimeFrameOffset: 0)
        let partial = renderCoreAudioRuntimePCM(candidate, frames: 32)
        XCTAssertTrue(partial.prefix(16).contains { $0 != 0 })
        XCTAssertTrue(partial.dropFirst(16).allSatisfy { $0 == 0 })
        candidate.withRenderLockHeldForTesting {
            XCTAssertEqual(renderCoreAudioRuntimePCM(candidate, frames: 32, initialValue: -1),
                Array(repeating: 0, count: 32))
        }
        // Live loop/plan refresh must not erase the pending record or reopen rendering.
        candidate.clearAdapterEventSchedule()
        candidate.configureAdapterEventScheduleForTesting([birth(500, frame: 48)], runtimeFrameOffset: 0)
        let fault = try XCTUnwrap(candidate.consumeAdmissionFault())
        XCTAssertEqual(fault.eventID, 256)
        XCTAssertEqual(renderCoreAudioRuntimePCM(candidate, frames: 32), Array(repeating: 0, count: 32))
        XCTAssertEqual(candidate.snapshot().currentFrame, 48)
        XCTAssertNil(candidate.consumeAdmissionFault())
        XCTAssertNil(candidate.adapterVoiceDiagnosticForTesting(eventIndex: 500))
        // Explicit stopped transport reset retires the sticky state and advances generation.
        candidate.stopAll()
        fill(candidate)
        XCTAssertTrue(renderCoreAudioRuntimePCM(candidate, frames: 32).contains { $0 != 0 })
        candidate.configureAdapterEventScheduleForTesting([birth(700, frame: 32)], runtimeFrameOffset: 0)
        _ = renderCoreAudioRuntimePCM(candidate, frames: 32)
        let next = try XCTUnwrap(candidate.consumeAdmissionFault())
        XCTAssertNotEqual(next.generation, fault.generation)
        XCTAssertEqual(next.eventID, 700)
    }

    @MainActor
    func testActualCoreAudioCapacityFailurePreservesExactPrefixAndSilencesBothRates() async throws {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        XCTAssertEqual(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device), noErr)
        guard device != kAudioObjectUnknown else { throw XCTSkip("No CoreAudio default output device") }
        let failureFrame = 1537, frames = 4096
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mix-a2-host-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Preserve public generated WAV receipts outside Git for independent inspection.
        print("MIX-A2 CoreAudio receipt directory: \(directory.path); fault bytes=\(MemoryLayout<RuntimeCMixerAdmissionFault>.size), optional stride=\(MemoryLayout<RuntimeCMixerAdmissionFault?>.stride)")
        for rate in [44_100.0, 48_000] {
            let events = (0..<256).map { birth($0, frame: $0 * 4) }
            let timing = PlaybackSongSyntheticAdapter.adapt(makePlaybackSong(orderPatternIndices: [0],
                patternRowCounts: [0: 1]), orderIndex: 0, sampleRate: rate)
            let reference = CSoftwareMixer(config: .init(sampleRate: rate, channelCount: 1))
            for index in 0..<256 {
                XCTAssertNotNil(reference.addScheduledVoice(sample: .init(monoPCM: [0.25, -0.25, 0.5, -0.5]),
                    scheduledStartFrame: index * 4, gain: 0.001,
                    loop: .init(mode: .forward, startFrame: 0, endFrame: 4), sourceOnsetElapsedFrames: 0))
            }
            let expected = try parsePCM16WAV(MixerWAVExporter.pcm16WAVData(from: reference.render(frames: frames))).samples
            var control = [Int16]()
            for failing in [false, true] {
                let url = directory.appendingPathComponent("\(Int(rate))-\(failing ? "failure" : "control").wav")
                let trace = TestRuntimeCMixerTraceWriter()
                let engine = RuntimeCMixerAudioEngine(sampleRate: rate, channelCount: 1,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                    captureConfiguration: .init(url: url, pathName: url.lastPathComponent, seconds: 0.2,
                        secondsPolicy: "test_explicit", configurationWarning: nil),
                    startsOutputHostOnDemand: true, traceWriter: trace)
                defer { engine.reset() }
                let scheduled = failing ? events + [birth(256, frame: failureFrame)] : events
                engine.configureRuntimeAdapterEventPlan(.init(generated: true, sampleRate: rate,
                    plannedSongEndFrame: nil, plannedEventCount: scheduled.count, events: scheduled,
                    categories: ["note_trigger"], plan: timing), generationMS: nil, timingSession: nil)
                engine.consumeRuntimeAdapterEvents(context: .init(orderIndex: 0, patternIndex: 0, rowIndex: 0, tickInRow: 0),
                    patternLoopRange: nil, timingSession: nil)
                XCTAssertEqual(try XCTUnwrap(trace.events.last { $0.runtimeAction == "backend_start" }).runtimeOutputHostStartStatus, 0)
                let deadline = Date().addingTimeInterval(5)
                while engine.snapshotForTesting().capture.capturedFrameCount < frames && Date() < deadline {
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
                let snapshot = engine.snapshotForTesting()
                XCTAssertGreaterThanOrEqual(snapshot.capture.capturedFrameCount, frames)
                XCTAssertGreaterThan(snapshot.renderCallbackCount, 0)
                XCTAssertEqual(snapshot.loadedVoiceCount, 256)
                XCTAssertEqual(snapshot.activeVoiceCount, 256)
                XCTAssertEqual(snapshot.outputBufferCopyFailureCount, 0)
                XCTAssertEqual(snapshot.callbackDiagnosticDropCount, 0)
                let fault = engine.consumeRuntimeAdmissionFailure()
                if failing {
                    XCTAssertEqual(fault?.reason, .voiceCapacity)
                    XCTAssertEqual(fault?.actualFrame, UInt64(failureFrame))
                    XCTAssertEqual(fault?.eventID, 256)
                    XCTAssertEqual(snapshot.currentFrame, UInt64(failureFrame))
                    XCTAssertEqual(snapshot.appliedPlannedEventCount, 256)
                    XCTAssertNil(engine.consumeRuntimeAdmissionFailure())
                } else {
                    XCTAssertNil(fault)
                    XCTAssertGreaterThanOrEqual(snapshot.currentFrame, UInt64(frames))
                }
                engine.stopAll()
                let captured = try parsePCM16WAV(Data(contentsOf: url))
                XCTAssertEqual(captured.sampleRate, UInt32(rate))
                XCTAssertEqual(captured.channelCount, 1)
                if failing {
                    XCTAssertEqual(Array(captured.samples.prefix(failureFrame)), Array(control.prefix(failureFrame)))
                    XCTAssertEqual(Array(captured.samples.prefix(failureFrame)), Array(expected.prefix(failureFrame)))
                    XCTAssertTrue(captured.samples.dropFirst(failureFrame).allSatisfy { $0 == 0 })
                } else {
                    control = captured.samples
                    XCTAssertEqual(Array(control.prefix(frames)), expected)
                    XCTAssertTrue(control.dropFirst(failureFrame).contains { $0 != 0 })
                }
                print("MIX-A2 CoreAudio rate=\(rate) failing=\(failing) captured=\(captured.samples.count) native=\(snapshot.currentFrame) maxMS=\(snapshot.callbackDurationMaxMS ?? -1) lockFailures=\(snapshot.callbackLockFailureCount) diagnosticDrops=\(snapshot.callbackDiagnosticDropCount)")
            }
        }
    }

    func testConcurrentCallbacksCannotReplayAfterFaultPublication() throws {
        let candidate = core()
        fill(candidate)
        XCTAssertTrue(renderCoreAudioRuntimePCM(candidate, frames: 512).contains { $0 != 0 })
        // Admit the overflowing note at the next callback boundary. Only the
        // audio owner can attempt a voice birth while a host is running.
        candidate.configureAdapterEventScheduleForTesting([birth(999, frame: 512)], runtimeFrameOffset: 0)
        candidate.beginHostRendering()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0..<16 {
                let output = renderCoreAudioRuntimePCM(candidate, frames: 512, initialValue: -1)
                XCTAssertTrue(output.allSatisfy { $0 == 0 })
            }
        }
        candidate.endHostRendering()
        XCTAssertEqual(candidate.snapshot().currentFrame, 512)
        let request = AudioVoiceRequest(sample: makePlaybackSample(), note: 49, channel: 999)
        XCTAssertEqual(try XCTUnwrap(candidate.consumeAdmissionFault()).reason, .voiceCapacity)
        XCTAssertNil(candidate.consumeAdmissionFault())
        // All test callbacks have joined before the correctly ordered generation reset.
        candidate.stopAll()
        XCTAssertTrue(candidate.trigger(request))
        XCTAssertTrue(renderCoreAudioRuntimePCM(candidate, frames: 512).contains { $0 != 0 })
    }

    func testDirectAdmissionFailureNeverTagsPublishesOrReopensOnPlanClear() throws {
        let candidate = core()
        fill(candidate)
        let request = AudioVoiceRequest(sample: makePlaybackSample(), note: 49, channel: 999)
        let source = PlaybackPosition(orderIndex: 2, patternIndex: 7, rowIndex: 31)
        XCTAssertFalse(candidate.triggerWithDiagnostics(request, source: source).succeeded)
        let fault = try XCTUnwrap(candidate.consumeAdmissionFault())
        XCTAssertEqual([fault.order, fault.pattern, fault.row], [2, 7, 31])
        XCTAssertEqual(fault.reason, .voiceCapacity)
        XCTAssertEqual(fault.channel, 999)
        XCTAssertEqual(fault.loaded, 256)
        var undersized = [Float](repeating: 1, count: 1)
        undersized.withUnsafeMutableBufferPointer {
            XCTAssertFalse(candidate.render(into: $0, frameCount: 8))
        }
        candidate.clearAdapterEventSchedule()
        XCTAssertFalse(candidate.triggerWithDiagnostics(request).succeeded)
        XCTAssertNil(candidate.consumeAdmissionFault())
        XCTAssertEqual(candidate.snapshot().loadedVoiceCount, 256)
        XCTAssertEqual(renderCoreAudioRuntimePCM(candidate, frames: 8), Array(repeating: 0, count: 8))
        candidate.stopAll()
        XCTAssertTrue(candidate.trigger(request))
        XCTAssertNil(candidate.consumeAdmissionFault())
    }
}

/// Repeated finite PCM ends exercise persistent runtime slots rather than fresh offline windows.
final class EndedSongRetirementRuntimeTests: XCTestCase {
    func test320FiniteNotesPreserveExactWindowedPCMAndGenerationDelivery() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                pcm: (0..<1024).map { Float($0 % 17 - 8) / 32 }, volume: 1, panning: 128,
                relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 0, loopType: 0)
            let cell = PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
            let song = PlaybackSong(title: "Original finite song retirement control",
                orders: (0..<5).map { .init(orderIndex: $0, patternIndex: 0) },
                patternsByIndex: [0: .init(index: 0, rows: (0..<64).map { .init(index: $0, cells: [cell]) })],
                instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), end = Int(plan.diagnostics.rowTiming.last!.rowEndExactFrame)
            let request = PlaybackSongOfflineRenderRequest(song: song, orderCount: 5,
                config: .init(sampleRate: rate), frames: end, maximumFrameCount: end)
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan).renderWindowed(request, windowRows: 64)
            try expected.controlAdmission.requireSuccess()
            let core = RuntimeCMixerRenderCore(config: request.config, maximumRenderFrames: 4096,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var pcm = [Float](), frame = 0
            pcm.reserveCapacity(end * 2)
            let births = runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }
            XCTAssertEqual(births.count, 320)
            for birth in births {
                while frame < birth.scheduledFrame {
                    let count = min(4093, birth.scheduledFrame - frame)
                    pcm.append(contentsOf: renderRuntimePCM(core, frames: count)); frame += count
                }
                pcm.append(contentsOf: renderRuntimePCM(core, frames: 1)); frame += 1
                let index = try XCTUnwrap(birth.activeEventIndex)
                let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                XCTAssertTrue(voice.active)
                XCTAssertEqual(voice.channelTag, 0)
                XCTAssertEqual(voice.samplePosition, plan.pattern.events[index].playbackStep)
                XCTAssertEqual(voice.sourceOnsetElapsedFrames, 1)
                XCTAssertLessThanOrEqual(core.snapshot().loadedVoiceCount, 2)
            }
            while frame < end {
                let count = min(4093, end - frame)
                pcm.append(contentsOf: renderRuntimePCM(core, frames: count)); frame += count
            }
            XCTAssertEqual(pcm, expected.block.interleavedPCM)
            var applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            while true {
                let batch = core.drainAppliedAdapterEventDiagnostics()
                if batch.isEmpty { break }
                applied.append(contentsOf: batch)
            }
            let ordered = RuntimeCMixerAdapterEventStorage(events: runtime.events).ordering.map { runtime.events[$0.eventIndex] }
            XCTAssertEqual(applied.map { $0.event.id }, ordered.filter { $0.scheduledFrame < end }.map(\.id))
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        } }
    }
}

/// Mixed pending traversal commands must reach the native core at the planned physical frame.
final class TraversalPrecedenceRuntimeTests: XCTestCase {
    func testOrderedLoopDelayAndJumpDeliveryKeepExactPCMFramesAndGenerations() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            let song = fixture(linear: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            XCTAssertEqual(plan.diagnostics.rowMappings.map(\.source.rowIndex), [0, 1, 2, 1, 2, 3, 1, 2, 3])
            XCTAssertEqual(plan.diagnostics.rowMappings.map(\.source.orderIndex), [0, 0, 0, 0, 0, 0, 2, 2, 2])
            let end = Int(plan.diagnostics.rowTiming.last!.rowEndExactFrame)
            let config = MixerRenderConfig(sampleRate: rate)
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan)
                .render(.init(song: song, config: config, frames: end))
            try expected.controlAdmission.requireSuccess()
            for blockSize in [17, 4093] {
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), frame = 0
                let births = runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }
                XCTAssertEqual(births.map(\.scheduledFrame), plan.diagnostics.rowTiming.map(\.rowStartFrame))
                for birth in births {
                    while frame < birth.scheduledFrame {
                        let count = min(blockSize, birth.scheduledFrame - frame)
                        pcm += renderRuntimePCM(core, frames: count); frame += count
                    }
                    pcm += renderRuntimePCM(core, frames: 1); frame += 1
                    let index = try XCTUnwrap(birth.activeEventIndex)
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.samplePosition, plan.pattern.events[index].playbackStep, accuracy: 1e-12)
                }
                while frame < end {
                    let count = min(blockSize, end - frame)
                    pcm += renderRuntimePCM(core, frames: count); frame += count
                }
                XCTAssertEqual(pcm, expected.block.interleavedPCM)
                let delivered = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(delivered.allSatisfy { $0.eventFrameDelta == 0 })
                let ordered = RuntimeCMixerAdapterEventStorage(events: runtime.events).ordering
                    .map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end }
                XCTAssertEqual(delivered.map { $0.event.id }, ordered.map(\.id))
                XCTAssertEqual(Set(runtime.events.map(\.id)).count, runtime.events.count)
            }
        } }
    }

    private func fixture(linear: Bool) -> PlaybackSong {
        func c(_ effect: UInt8 = 0, _ parameter: UInt8 = 0, note: UInt8 = 0) -> PlaybackCell {
            .init(note: note, instrument: note == 0 ? 0 : 1, volumeColumn: 0, effectType: effect, effectParam: parameter)
        }
        var first = (0..<4).map { [c(note: UInt8(49 + 2 * $0)), c(), c(), c()] }
        first[2][1] = c(14, 0x61); first[2][2] = c(14, 0xE1)
        first[3][1] = c(13, 2); first[3][2] = c(11, 2); first[3][3] = c(14, 0xE2)
        let plain = (0..<4).map { [c(note: UInt8(49 + 2 * $0)), c(), c(), c()] }
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: (0..<256).map { Float(($0 * 37 + 29) % 127 - 63) / 256 }, volume: 0.75,
            panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 256, loopType: 1)
        return PlaybackSong(title: "Original traversal runtime control",
            orders: (0..<3).map { .init(orderIndex: $0, patternIndex: $0) },
            patternsByIndex: Dictionary(uniqueKeysWithValues: [first, plain, plain].enumerated().map { index, cells in
                (index, .init(index: index, rows: cells.enumerated().map { .init(index: $0.offset, cells: $0.element) }))
            }), instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
    }
}

/// Ordinary held rows keep the native render core on the planner's actual tick clock.
final class PatternDelayRuntimeTests: XCTestCase {
    func testDenseEEFControlsReachTheNativeRuntimeAtTheirExactFrames() throws {
        for rate in [44_100.0, 48_000] {
            let seed = fixture(linear: true, effect: 29, parameter: 0)
            let cells = (0..<32).map { channel in PlaybackCell(note: 49, instrument: 1,
                volumeColumn: 0x20, effectType: channel == 0 ? 14 : 29,
                effectParam: channel == 0 ? 0xEF : 0) }
            let song = PlaybackSong(title: seed.title, orders: seed.orders,
                patternsByIndex: [0: .init(index: 0, rows: [.init(index: 0, cells: cells),
                    .init(index: 1, cells: cells.map { _ in .init(note: 97, instrument: 0,
                        volumeColumn: 0, effectType: 0, effectParam: 0) })])],
                instrumentsByIndex: seed.instrumentsByIndex, restartOrderIndex: 0,
                endBehavior: .stopAtEnd, initialTiming: .init(speed: 31, bpm: 125), usesLinearFrequencyTable: true)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), end = 527 * Int(rate / 50)
            XCTAssertEqual(plan.pattern.events.count, 32)
            XCTAssertEqual(plan.diagnostics.rowTiming[0].actualTickCount, 496)
            let config = MixerRenderConfig(sampleRate: rate)
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan)
                .render(.init(song: song, config: config, frames: end)).block.interleavedPCM
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var pcm = [Float](), frame = 0
            var applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            while frame < end {
                let count = min(4093, end-frame)
                pcm += renderRuntimePCM(core, frames: count); frame += count
                // Drain the bounded diagnostic ring between callbacks, as the host does.
                while true {
                    let batch = core.drainAppliedAdapterEventDiagnostics()
                    if batch.isEmpty { break }
                    applied += batch
                }
            }
            XCTAssertEqual(pcm, expected)
            XCTAssertGreaterThan(applied.count, 4096)
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let ordered = RuntimeCMixerAdapterEventStorage(events: runtime.events).ordering
                .map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end }
            XCTAssertEqual(applied.map { $0.event.id }, ordered.map(\.id))
        }
    }

    func testHeldTremorPCMIDsFramesAndContinuousCursor() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            let song = fixture(linear: linear, effect: 29, parameter: 0x11)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), tick = Int(rate / 50), end = 24 * tick
            let config = MixerRenderConfig(sampleRate: rate)
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan)
                .render(.init(song: song, config: config, frames: end)).block.interleavedPCM
            XCTAssertEqual(plan.pattern.events.count, 1)
            XCTAssertEqual(Set(runtime.events.map(\.id)).count, runtime.events.count)
            for block in [17, 4093] {
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), frame = 0
                // Inspect before, at and after held zero and the quick-ramp endpoint.
                for boundary in [12*tick-1, 12*tick, 12*tick+1, 13*tick+Int(rate*0.005), end] {
                    while frame < boundary {
                        let count = min(block, boundary-frame)
                        pcm += renderRuntimePCM(core, frames: count); frame += count
                    }
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.samplePosition,
                        (Double(frame)*plan.pattern.events[0].playbackStep).truncatingRemainder(dividingBy: 256), accuracy: 1e-8)
                }
                XCTAssertEqual(pcm, expected)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                let ordered = RuntimeCMixerAdapterEventStorage(events: runtime.events).ordering
                    .map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end }
                XCTAssertEqual(applied.map { $0.event.id }, ordered.map(\.id))
            }
        } }
    }

    func testHeldEDAndRetriggerBirthsApplyAsDistinctCursorZeroGenerations() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            for (effect, parameter): (UInt8, UInt8) in [(14, 0xD0), (14, 0xD1), (14, 0x92), (27, 2)] {
                let song = fixture(linear: linear, effect: effect, parameter: parameter)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let plan = try XCTUnwrap(runtime.plan), tick = Int(rate / 50)
                let births = runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }
                XCTAssertGreaterThan(births.count, 1)
                XCTAssertEqual(Set(births.compactMap(\.activeEventIndex)).count, births.count)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate), maximumRenderFrames: 4096,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var frame = 0
                for birth in births {
                    while frame < birth.scheduledFrame {
                        let count = min(257, birth.scheduledFrame-frame)
                        _ = renderRuntimePCM(core, frames: count); frame += count
                    }
                    _ = renderRuntimePCM(core, frames: 1); frame += 1
                    let index = try XCTUnwrap(birth.activeEventIndex)
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.samplePosition, plan.pattern.events[index].playbackStep, accuracy: 1e-12)
                }
                while frame < 24*tick {
                    let count = min(257, 24*tick-frame)
                    _ = renderRuntimePCM(core, frames: count); frame += count
                }
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }
                    .map { $0.event.id }, births.map(\.id))
            }
        } }
    }

    @MainActor
    func testActualCoreAudioE92EE2CaptureMatchesOfflineIncludingAllEightTails() async throws {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        XCTAssertEqual(status, noErr)
        guard status == noErr else { return }
        guard device != kAudioObjectUnknown else { throw XCTSkip("No CoreAudio default output device") }

        let rate = 48_000.0, frames = 30 * 960
        // Dyadic constant PCM avoids an unrelated quantization-boundary residual while exposing every missing tail.
        let song = fixture(linear: true, effect: 14, parameter: 0x92, delay: 2, constantPCM: true)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
        let plan = try XCTUnwrap(runtime.plan)
        XCTAssertEqual(plan.pattern.events.count, 9)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("g21-coreaudio-\(UUID().uuidString).wav")
        let trace = TestRuntimeCMixerTraceWriter()
        let engine = RuntimeCMixerAudioEngine(sampleRate: rate, channelCount: 2,
            outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
            captureConfiguration: .init(url: url, pathName: url.lastPathComponent, seconds: 1,
                secondsPolicy: "test_explicit", configurationWarning: nil),
            songEndTailPolicy: .init(tailSeconds: 0.01, tailPolicy: "test_explicit", configurationWarning: nil),
            startsOutputHostOnDemand: true, traceWriter: trace)
        defer { engine.reset(); try? FileManager.default.removeItem(at: url) }
        engine.configureRuntimeAdapterEventPlan(runtime, generationMS: nil, timingSession: nil)
        let context = AudioRuntimeTraceContext(orderIndex: 0, patternIndex: 0, rowIndex: 0, tickInRow: 0)
        engine.consumeRuntimeAdapterEvents(context: context, patternLoopRange: nil, timingSession: nil)
        let start = try XCTUnwrap(trace.events.last { $0.runtimeAction == "backend_start" })
        XCTAssertEqual(start.runtimeOutputHostStartStatus, 0)
        let deadline = Date().addingTimeInterval(5)
        while engine.snapshotForTesting().capture.capturedFrameCount < frames && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
            engine.consumeRuntimeAdapterEvents(context: context, patternLoopRange: nil, timingSession: nil)
        }
        let snapshot = engine.snapshotForTesting()
        XCTAssertGreaterThanOrEqual(snapshot.capture.capturedFrameCount, frames)
        XCTAssertGreaterThan(snapshot.renderCallbackCount, 0)
        XCTAssertEqual(snapshot.failedRenderCount, 0)
        XCTAssertEqual(snapshot.rampDownStartCount, 8)
        XCTAssertEqual(snapshot.rampDownCompletionCount, 8)
        XCTAssertEqual(snapshot.abruptRampDownStopCount, 0)
        engine.stopAll()
        let captured = try parsePCM16WAV(Data(contentsOf: url))
        let offline = PlaybackSongOfflineRenderer(preparedPlan: plan)
            .render(.init(song: song, config: .init(sampleRate: rate), frames: frames))
        try offline.controlAdmission.requireSuccess()
        let expected = try parsePCM16WAV(MixerWAVExporter.pcm16WAVData(from: offline.block))
        XCTAssertEqual(captured.sampleRate, expected.sampleRate)
        XCTAssertEqual(captured.channelCount, expected.channelCount)
        XCTAssertEqual(Array(captured.samples.prefix(expected.samples.count)), expected.samples)
        let delivered = trace.events.filter { $0.eventFrameDelta != nil }
        let births = runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }
        XCTAssertTrue(delivered.allSatisfy { $0.eventFrameDelta == 0 })
        XCTAssertEqual(delivered.filter { $0.runtimeAction == "c_mixer_add_voice" }.compactMap(\.plannedEventID), births.map(\.id))
        XCTAssertEqual(delivered.filter { $0.runtimeAction == "c_mixer_stop_channel_ramped" }.compactMap(\.plannedEventID), births.dropFirst().map(\.id))
    }

    private func fixture(linear: Bool, effect: UInt8, parameter: UInt8,
                         delay: UInt8 = 1, constantPCM: Bool = false) -> PlaybackSong {
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: constantPCM ? Array(repeating: 0.25, count: 256) : (0..<256).map { Float(($0 * 37 + 29) % 127 - 63) / 256 }, volume: 0.75,
            panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 256, loopType: 1)
        let cells: [[PlaybackCell]] = [
            [.init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
             .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)],
            [.init(note: effect == 14 && parameter >> 4 == 13 ? 49 : 0,
                   instrument: effect == 14 && parameter >> 4 == 13 ? 1 : 0,
                   volumeColumn: 0, effectType: effect, effectParam: parameter),
             .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 14, effectParam: 0xE0 | delay)],
            [.init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0),
             .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]]
        return PlaybackSong(title: "Original ordinary EEx runtime control", orders: [.init(orderIndex: 0, patternIndex: 0)],
            patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map { .init(index: $0.offset, cells: $0.element) })],
            instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
    }
}

/// G37A/G38B pattern-local visits enter the existing runtime schedule as distinct generations.
final class ImplicitPatternLoopRuntimeTests: XCTestCase {
    func testSelectedOrderAndCursorStructuralE60KeepExactNativeBirths() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for cursorStart in [false, true] {
            let wave = [0, 18, 34, 44, 48, 44, 34, 18, 0, -18, -34, -44, -48, -44, -34, -18]
            let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                pcm: (0..<64).map { Float(wave[$0 % 16]) / 128 }, volume: 1,
                panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
                loopStart: 0, loopLength: 64, loopType: 1)
            let notes: [[UInt8]] = [[49, 51, 53, 54], [56, 58, 60, 61]]
            let patterns = notes.enumerated().map { pattern, notes in
                PlaybackPattern(index: pattern, rows: notes.enumerated().map { row, note in
                    let anchor = row == 1 && (pattern == 0 || cursorStart)
                    let repeatLoop = pattern == 1 && row == 2
                    return PlaybackRow(index: row, cells: [PlaybackCell(note: note, instrument: 1,
                        volumeColumn: 0, effectType: anchor || repeatLoop ? 14 : 0,
                        effectParam: anchor ? 0x60 : (repeatLoop ? 0x61 : 0)),
                        PlaybackCell(note: 0, instrument: 0, volumeColumn: 0,
                            effectType: pattern == 1 && row == 0 ? 14 : 0,
                            effectParam: pattern == 1 && row == 0 ? 0x60 : 0)])
                })
            }
            let song = PlaybackSong(title: "Public structural cursor E60 control",
                orders: [.init(orderIndex: 0, patternIndex: 0), .init(orderIndex: 1, patternIndex: 1)],
                patternsByIndex: Dictionary(uniqueKeysWithValues: patterns.map { ($0.index, $0) }),
                instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125),
                usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let rowFrames = 6 * Int(rate / 50), firstGeneration = cursorStart ? 6 : 4
            // VTX cursor audition may discover this pattern/channel's structural E60.
            // It does not grant executed state from unplayed rows or previous patterns.
            let expectedRows = cursorStart ? [2, 1, 2, 3] : [0, 1, 2, 0, 1, 2, 3]
            let expectedIDs = Array(firstGeneration..<(firstGeneration + expectedRows.count))
            let offset = -firstGeneration * rowFrames
            let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate), maximumRenderFrames: 4096,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            let configured = core.configureAdapterEventSchedule(runtime.eventStorage, runtimeFrameOffset: offset)
            XCTAssertTrue(configured.planStorageShared)
            let end = expectedRows.count * rowFrames
            var pcm = [Float](), frame = 0
            while frame < end {
                let count = min(257, end - frame)
                pcm += renderRuntimePCM(core, frames: count); frame += count
            }
            XCTAssertTrue(pcm.contains { $0 != 0 })
            let applied = core.drainAppliedAdapterEventDiagnostics()
            let births = applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }
            XCTAssertEqual(births.map { $0.event.source.rowIndex }, expectedRows)
            XCTAssertEqual(births.map { $0.event.id }, expectedIDs)
            XCTAssertEqual(births.map { $0.event.activeEventIndex }, expectedIDs.map(Optional.some))
            XCTAssertEqual(births.map(\.appliedFrame), expectedRows.indices.map { UInt64($0 * rowFrames) })
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        } } }
    }

    func testImplicitLoopBirthFramesCursorAndPCMMatchWholeOffline() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for boundary in 0..<4 {
            let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                pcm: (0..<256).map { Float(($0 * 37 + 29) % 127 - 63) / 256 }, volume: 0.75,
                panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 256, loopType: 1)
            let rows = (0..<4).map { row in PlaybackRow(index: row, cells: [PlaybackCell(
                note: UInt8(49 + row * 2), instrument: 1, volumeColumn: 0,
                effectType: row == 2 ? 14 : 0, effectParam: row == 2 ? 0x61 : 0),
                PlaybackCell(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]) }
            var first = rows
            let plain = rows.map { PlaybackRow(index: $0.index, cells: $0.cells.map {
                PlaybackCell(note: $0.note, instrument: $0.instrument, volumeColumn: 0, effectType: 0, effectParam: 0)
            }) }
            if boundary == 1 || boundary == 3 {
                var anchor = first[1].cells
                anchor[0] = PlaybackCell(note: 51, instrument: 1, volumeColumn: 0, effectType: 14, effectParam: 0x60)
                first[1] = .init(index: 1, cells: anchor)
                if boundary == 1 { first[2] = plain[2] }
            } else if boundary == 2 {
                first[1] = .init(index: 1, cells: [
                    PlaybackCell(note: 51, instrument: 1, volumeColumn: 0, effectType: 14, effectParam: 0x61),
                    PlaybackCell(note: 0, instrument: 0, volumeColumn: 0, effectType: 11, effectParam: 1)])
            }
            let patterns = boundary == 0 ? [rows] : [first, boundary == 3 ? plain : rows]
            let expectedRows = boundary == 0 ? [0, 1, 2, 0, 1, 2, 3]
                : boundary == 1 ? [0, 1, 2, 3, 0, 1, 2, 0, 1, 2, 3]
                : boundary == 2 ? [0, 1, 0, 1, 2, 0, 1, 2, 3] : [0, 1, 2, 1, 2, 3, 0, 1, 2, 3]
            let song = PlaybackSong(title: "Original G37A/G38B runtime control",
                orders: patterns.indices.map { .init(orderIndex: $0, patternIndex: $0) },
                patternsByIndex: Dictionary(uniqueKeysWithValues: patterns.enumerated().map { ($0.offset, .init(index: $0.offset, rows: $0.element)) }),
                instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), config = MixerRenderConfig(sampleRate: rate)
            let frames = expectedRows.indices.map { $0 * 6 * Int(rate / 50) }, end = expectedRows.count * 6 * Int(rate / 50)
            let births = runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }
            XCTAssertEqual(births.map(\.scheduledFrame), frames)
            XCTAssertEqual(births.map(\.activeEventIndex), expectedRows.indices.map(Optional.some))
            XCTAssertEqual(births.map(\.source.rowIndex), expectedRows)
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan)
                .render(.init(song: song, config: config, frames: end)).block.interleavedPCM
            for block in [17, 4093] {
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), frame = 0
                for (generation, birth) in frames.enumerated() {
                    while frame < birth {
                        let count = min(block, birth - frame)
                        pcm += renderRuntimePCM(core, frames: count); frame += count
                    }
                    pcm += renderRuntimePCM(core, frames: 1); frame += 1
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: generation))
                    XCTAssertTrue(voice.active)
                    // One frame after dispatch must equal one source step from an initial cursor of zero.
                    XCTAssertEqual(voice.samplePosition, plan.pattern.events[generation].playbackStep, accuracy: 1e-12)
                    XCTAssertEqual(voice.sampleStep, plan.pattern.events[generation].playbackStep)
                }
                while frame < end {
                    let count = min(block, end - frame)
                    pcm += renderRuntimePCM(core, frames: count); frame += count
                }
                XCTAssertEqual(pcm, expected)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                let triggered = applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }
                XCTAssertEqual(triggered.map { $0.event.id }, births.map(\.id))
                XCTAssertEqual(triggered.map { $0.event.activeEventIndex }, expectedRows.indices.map(Optional.some))
            }
        } } }
    }
}

/// G34 delivers semantic tremor only through generation-addressed final output.
final class TremorRuntimeTests: XCTestCase {
    func testTremorQuickTargetsKeepExactPCMFramesIDsAndCursorAtEveryBlockSize() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            let song = fixture(linear: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), tick = Int(rate / 50), quick = Int(rate * 0.005)
            let targets = try XCTUnwrap(plan.xmAudibleTimeline?.updates)
            XCTAssertEqual(targets.map(\.scheduledFrame), [0, 3*tick, 5*tick, 8*tick, 10*tick])
            XCTAssertEqual(targets.map(\.amplitude), [0.75, 0, 0.75, 0, 0.75])
            XCTAssertEqual(targets.map(\.durationFrames), [0, quick, quick, quick, quick])
            XCTAssertEqual(plan.diagnostics.voiceStateUpdates.filter {
                if case .txyTremor = $0.command { return true }; return false
            }.count, 10)
            XCTAssertFalse(runtime.events.contains { if case .gainPanUpdate = $0.action { return true }; return false })
            XCTAssertEqual(Set(runtime.events.map(\.id)).count, runtime.events.count)
            let config = MixerRenderConfig(sampleRate: rate), end = 18 * tick
            let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: end)
            let expected = renderer.render(request).block.interleavedPCM
            XCTAssertEqual(expected, renderer.renderWindowed(request, windowRows: 1).block.interleavedPCM)
            for block in [1, 17, 257, 4093] {
                let core = makeCore(config)
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), frame = 0
                for boundary in [1, 3*tick, 3*tick+1, 3*tick+quick/2, 3*tick+quick, 5*tick+1, end] {
                    while frame < boundary {
                        let count = min(block, boundary-frame)
                        pcm.append(contentsOf: renderRuntimePCM(core, frames: count)); frame += count
                    }
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.samplePosition,
                        (Double(frame) * plan.pattern.events[0].playbackStep).truncatingRemainder(dividingBy: 256), accuracy: 1e-9)
                    XCTAssertEqual(voice.sampleStep, plan.pattern.events[0].playbackStep)
                    XCTAssertEqual(voice.gain, 0.75) // T never enters the scalar control queue.
                    XCTAssertNil(voice.gainRamp); XCTAssertNil(voice.panRamp)
                    if boundary > 3*tick && boundary <= 3*tick+quick {
                        let output = try XCTUnwrap(voice.audibleOutputState)
                        XCTAssertEqual(output.durationFrames, quick)
                        XCTAssertEqual(output.positionFrame, min(quick, boundary-3*tick))
                        XCTAssertEqual(output.target, [0, 0, 0])
                    }
                }
                XCTAssertEqual(pcm, expected)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.map { $0.event.id }, ordered(runtime.events).filter { $0.scheduledFrame < end }.map(\.id))
                XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count, 1)
            }
        } }
    }

    func testLateTremorTargetCannotChangeReplacementOrReviveCompletedSource() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for finite in [false, true] {
            let song = fixture(linear: linear, replacement: !finite, finite: finite)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), tick = Int(rate / 50), staleFrame = 6*tick+1
            let config = MixerRenderConfig(sampleRate: rate), end = 18*tick
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan)
                .render(.init(song: song, config: config, frames: end)).block.interleavedPCM
            let source = plan.diagnostics.eventMappings[0].source
            let staleTarget = PlaybackXMAudibleUpdate(eventIndex: 0, channelIndex: 0, source: source,
                tick: 0, scheduledFrame: staleFrame, bpm: 125, speed: 6, amplitude: 1, pan: -1,
                durationFrames: Int(rate * 0.005), intent: "quick_volume")
            let staleID = try XCTUnwrap(runtime.events.map(\.id).max()) + 1
            let stale = RuntimeCMixerAdapterEvent(id: staleID, source: source, channelIndex: 0,
                syntheticTick: 0, scheduledFrame: staleFrame, action: .audibleTargetUpdate(staleTarget),
                categories: ["xm_audible_output_target", "authored_stale_tremor_witness"])
            let events = runtime.events + [stale]
            for block in [1, 17, 257, 4093] {
                let core = makeCore(config)
                core.configureAdapterEventScheduleForTesting(events, runtimeFrameOffset: 0)
                var pcm = [Float](), frame = 0
                while frame < end {
                    let count = min(block, end-frame)
                    pcm.append(contentsOf: renderRuntimePCM(core, frames: count)); frame += count
                }
                XCTAssertEqual(pcm, expected)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.map { $0.event.id }, ordered(events).filter { $0.scheduledFrame < end }.map(\.id))
                let rejected = try XCTUnwrap(applied.first { $0.event.id == staleID })
                guard case let .playbackStateChange(_, accepted) = rejected.result else {
                    XCTFail("Expected final-output application result"); continue
                }
                XCTAssertFalse(accepted)
                if finite {
                    XCTAssertNotEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)?.active, true)
                    XCTAssertTrue(pcm.dropFirst(2*tick).allSatisfy { $0 == 0 })
                } else {
                    let current = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1))
                    XCTAssertTrue(current.active)
                    XCTAssertEqual(current.sampleStep, plan.pattern.events[1].playbackStep)
                    XCTAssertEqual(plan.diagnostics.eventMappings.last?.sampleIndex, 1)
                }
            }
        } } }
    }

    private func makeCore(_ config: MixerRenderConfig) -> RuntimeCMixerRenderCore {
        RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
            outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
    }

    private func ordered(_ events: [RuntimeCMixerAdapterEvent]) -> [RuntimeCMixerAdapterEvent] {
        RuntimeCMixerAdapterEventStorage(events: events).ordering.map { events[$0.eventIndex] }
    }

    private func fixture(linear: Bool, replacement: Bool = false, finite: Bool = false) -> PlaybackSong {
        let samples = (0...1).map { sample in PlaybackSample(instrumentIndex: 1, sampleIndex: sample,
            pcm: (0..<(finite ? 16 : 256)).map { frame in
                Float((frame * (sample == 0 ? 37 : 61) + 29) % 127 - 63) / 256
            }, volume: 0.75, panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
            loopStart: 0, loopLength: finite ? 0 : 256, loopType: finite ? 0 : 1) }
        var map = Array(repeating: 0, count: 96); map[49] = 1
        let cells: [PlaybackCell] = [
            .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 29, effectParam: 0x11),
            .init(note: replacement ? 50 : 0, instrument: replacement ? 1 : 0,
                volumeColumn: 0, effectType: 29, effectParam: replacement ? 0x21 : 0),
            .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]
        return PlaybackSong(title: "Original G34 runtime control", orders: [.init(orderIndex: 0, patternIndex: 0)],
            patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map {
                .init(index: $0.offset, cells: [$0.element])
            })], instrumentsByIndex: [1: .init(index: 1, samples: samples, noteSampleMap: map)],
            restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
    }
}

/// G33 uses the production scheduler and existing final-output state at every block size.
final class PanningSlideRuntimeTests: XCTestCase {
    func testPxyKeepsExactFramesCursorAndOneOutputRampInBothModesAndRates() throws {
        for linear in [true,false] { for rate in [44_100.0,48_000] {
            let samples = (0...1).map { i in PlaybackSample(instrumentIndex:1,sampleIndex:i,
                pcm:Array(repeating:i == 0 ? 0.25 : -0.125,count:256),volume:0.5,panning:128,
                relativeNote:0,finetune:0,baseSampleRate:8363,loopStart:0,loopLength:256,loopType:1) }
            var map = Array(repeating:0,count:96);map[49]=1
            let cells: [PlaybackCell] = [
                .init(note:49,instrument:1,volumeColumn:0,effectType:25,effectParam:52),
                .init(note:0,instrument:0,volumeColumn:0xD1,effectType:25,effectParam:0),
                .init(note:0,instrument:1,volumeColumn:0,effectType:25,effectParam:0),
                .init(note:97,instrument:0,volumeColumn:0,effectType:25,effectParam:0),
                .init(note:50,instrument:1,volumeColumn:0,effectType:25,effectParam:0),
                .init(note:0,instrument:0,volumeColumn:0,effectType:0,effectParam:0)]
            let song = PlaybackSong(title:"Original G33 runtime",orders:[.init(orderIndex:0,patternIndex:0)],
                patternsByIndex:[0:.init(index:0,rows:cells.enumerated().map { .init(index:$0.offset,cells:[$0.element]) })],
                instrumentsByIndex:[1:.init(index:1,samples:samples,noteSampleMap:map)],restartOrderIndex:0,
                endBehavior:.stopAtEnd,initialTiming:.init(speed:6,bpm:125),usesLinearFrequencyTable:linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song:song,sampleRate:rate)
            let plan = try XCTUnwrap(runtime.plan), config = MixerRenderConfig(sampleRate:rate)
            let tick = Int(rate/50), end = 36*tick
            let request = PlaybackSongOfflineRenderRequest(song:song,config:config,frames:end)
            let renderer = PlaybackSongOfflineRenderer(preparedPlan:plan), expected = renderer.render(request).block
            for block in [1,17,257,4093] {
                let core = RuntimeCMixerRenderCore(config:config,maximumRenderFrames:4096,
                    outputPolicy:.resolve(environment:[RuntimeCMixerOutputPolicy.gainEnvironmentKey:"1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset:0)
                var pcm = [Float](), frame = 0
                for boundary in [1,tick,tick+1,end] {
                    while frame < boundary {
                        let count = min(block,boundary-frame)
                        pcm += renderRuntimePCM(core,frames:count);frame += count
                    }
                    if boundary == tick+1 {
                        let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex:0))
                        XCTAssertTrue(voice.active)
                        XCTAssertEqual(voice.samplePosition,Double(frame)*plan.pattern.events[0].playbackStep,accuracy:1e-9)
                        XCTAssertEqual(voice.audibleOutputState?.durationFrames,tick)
                        XCTAssertEqual(voice.audibleOutputState?.positionFrame,1)
                        XCTAssertNil(voice.gainRamp);XCTAssertNil(voice.panRamp)
                    }
                }
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.map { $0.event.id },runtime.events.filter { $0.scheduledFrame < end }.map(\.id))
                XCTAssertEqual(pcm,expected.interleavedPCM)
                let latest = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex:1))
                XCTAssertTrue(latest.active)
                XCTAssertEqual(latest.sampleStep,plan.pattern.events[1].playbackStep)
                XCTAssertEqual(plan.diagnostics.eventMappings.last?.sampleIndex,1)
            }
        } }
    }
}

/// Plain XM admission exercises the production event scheduler and C render core together.
final class XMFinalOutputAdmissionRuntimeTests: XCTestCase {
    func testPlainAndUnityEnvelopeShareBirthTargetsCursorAndScheduledOutput() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
          for bpm in [125, 250] { for profile in MixerMixProfile.allCases {
            var outputs = [[Float]]()
            for unity in [false, true] {
                let song = fixture(linear: linear, bpm: bpm, unity: unity)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let plan = try XCTUnwrap(runtime.plan)
                let config = MixerRenderConfig(sampleRate: rate, mixProfile: profile)
                let tick = Int(rate * 2.5 / Double(bpm)), quick = Int(rate * 0.005)
                let end = tick * 24
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), frame = 0
                for boundary in [1, quick + 1, tick * 6, tick * 6 + 1, tick * 6 + quick,
                                 tick * 12 + 1, tick * 12 + tick, end] {
                    while frame < boundary {
                        let count = min(4093, boundary - frame)
                        pcm += renderRuntimePCM(core, frames: count)
                        frame += count
                    }
                    if boundary == 1 || boundary == tick * 6 + 1 {
                        let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                        XCTAssertTrue(voice.active)
                        XCTAssertEqual(voice.samplePosition, Double(frame) * plan.pattern.events[0].playbackStep, accuracy: 1e-9)
                        XCTAssertEqual(voice.sourceOnsetElapsedFrames, min(frame, quick))
                        XCTAssertNotNil(voice.audibleOutputState)
                        XCTAssertNil(voice.gainRamp)
                        XCTAssertNil(voice.panRamp)
                        if boundary == 1 {
                            XCTAssertEqual(voice.audibleOutputState?.target, [0, 0, 0])
                            XCTAssertEqual(voice.audibleOutputState?.durationFrames, 0)
                        } else {
                            XCTAssertEqual(voice.audibleOutputState?.durationFrames, quick)
                            XCTAssertEqual(voice.audibleOutputState?.positionFrame, 1)
                        }
                    }
                }
                let applied = core.drainAppliedAdapterEventDiagnostics()
                let targets = applied.filter { if case .audibleTargetUpdate = $0.event.action { return true }; return false }
                XCTAssertEqual(targets.count, plan.xmAudibleTimeline?.updates.filter { $0.scheduledFrame < end }.count)
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
                let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: end)
                XCTAssertEqual(pcm, renderer.render(request).block.interleavedPCM)
                outputs.append(pcm)
            }
            XCTAssertEqual(outputs[0], outputs[1])
          } }
        } }
    }

    private func fixture(linear: Bool, bpm: Int, unity: Bool) -> PlaybackSong {
        let sample = makePlaybackSample(pcm: (0..<4096).map { Float(($0 * 79 + 293) % 2048 - 1024) / 4096 },
            volume: 0, baseSampleRate: 100, loopStart: 0, loopLength: 4096, loopType: 1)
        let envelope = PlaybackVolumeEnvelope(enabled: unity, points: [.init(tick: 0, value: 64), .init(tick: 64, value: 64)],
            sustainPointIndex: nil, loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: unity ? 1 : 0, fadeout: 0)
        return makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
            makePlaybackRow(index: 0, note: 49, instrument: 1),
            makePlaybackRow(index: 1, volumeColumn: 0x30, effectType: 8, effectParam: 192),
            makePlaybackRow(index: 2, effectType: 8, effectParam: 32),
            makePlaybackRow(index: 3)]],
            instrumentsByIndex: [1: .init(index: 1, samples: [sample], volumeEnvelope: envelope,
                noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: .init(speed: 6, bpm: bpm), usesLinearFrequencyTable: linear)
    }
}

/// Public, nonconstant PCM controls for ordinary replacement under the song-specific 5 ms policy.
final class R02ReplacementParityTests: XCTestCase {
    func testOrdinaryReplacementRetainsPhysicalPitchAcrossOfflinePaths() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for modulated in [false, true] {
          for tailEnd in (modulated ? [false, true] : [false]) {
            let instruments = Dictionary(uniqueKeysWithValues: (1...2).map { i in
                (i, PlaybackInstrument(index: i, samples: [.init(instrumentIndex: i, sampleIndex: 0,
                    pcm: (0..<(tailEnd && i == 1 ? (linear ? 1981 : 1991) : 4096))
                        .map { Float(($0 * (i == 1 ? 79 : 113) + i * 293) % 2048 - 1024) / 4096 },
                    volume: 0.5, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
                    loopStart: 17, loopLength: 2031, loopType: tailEnd && i == 1 ? 0 : 1)], noteSampleMap: Array(repeating: 0, count: 96)))
            })
            let cells: [PlaybackCell] = [
                .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                .init(note: 0, instrument: 0, volumeColumn: 0, effectType: modulated ? 4 : 0, effectParam: modulated ? 0x48 : 0),
                .init(note: 61, instrument: 2, volumeColumn: 0, effectType: 0, effectParam: 0),
                .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]
            let song = PlaybackSong(title: "Public R02 replacement", orders: [.init(orderIndex: 0, patternIndex: 0)],
                patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map { .init(index: $0.offset, cells: [$0.element]) })],
                instrumentsByIndex: instruments, restartOrderIndex: 0, endBehavior: .stopAtEnd,
                initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), n = 12 * Int(rate / 50), end = n + Int(rate * 0.005) + 64
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: end)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            let ordered = runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }
            if modulated {
                let physical = ordered.filter {
                    guard $0.scheduledFrame == n else { return false }
                    if case .audibleTargetUpdate = $0.action { return false }
                    return true
                }
                XCTAssertEqual(physical.map(\.id), [7, 1])
                XCTAssertEqual(physical.map(\.activeEventIndex), [0, 1])
            }
            let q16 = modulated ? (rate == 48_000 ? (linear ? 10787 : 11013) : (linear ? 11741 : 11986))
                : (rate == 48_000 ? 11418 : 12428)
            var pcm = [Float](), frame = 0
            for boundary in [n, n+1, n+15, n+30, n+31, n+32, n+Int(rate * 0.005)-1, n+Int(rate * 0.005), end] {
                while frame < boundary {
                    let count = min(4093, boundary-frame)
                    pcm += renderRuntimePCM(core, frames: count); frame += count
                }
                if frame == n {
                    let old = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    XCTAssertTrue(old.active)
                    XCTAssertEqual(old.sampleStep, Double(q16) / 65536)
                }
                if frame == n + 15 && tailEnd {
                    XCTAssertFalse(renderer.continuationsForTesting(plan, at: frame, config: config).contains { $0.eventIndex == 0 })
                }
                if frame == n + 1 {
                    let new = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1))
                    XCTAssertEqual(new.samplePosition, plan.pattern.events[1].playbackStep)
                    XCTAssertEqual(new.sampleStep, plan.pattern.events[1].playbackStep)
                }
            }
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertEqual(applied.map(\.event.id), ordered.filter { $0.scheduledFrame < end }.map(\.id))
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let birth = try XCTUnwrap(applied.first { $0.event.activeEventIndex == 1 })
            guard case let .noteTrigger(result) = birth.result else { return XCTFail("Missing replacement trigger") }
            let ramp = try XCTUnwrap(result.channelStopBeforeAdd)
            XCTAssertEqual(ramp.replacementRampStartState?.sampleStep, Double(q16) / 65536)
            XCTAssertEqual(ramp.replacementRampStartState?.gainRampStart, 0.5)
            XCTAssertEqual(ramp.replacementRampTargetGain, 0)
            XCTAssertEqual(ramp.replacementRampFrames, Int(rate * 0.005))
            let paths = [("whole", renderer.render(request).block.interleavedPCM),
                ("indexed", renderer.renderWindowed(request, windowRows: 1).block.interleavedPCM),
                ("scan", renderer.renderWindowedUsingScanPerWindowSchedulingReference(request, windowRows: 1).block.interleavedPCM),
                ("split", renderer.renderWindowedAtFrameBoundariesForTesting(request, boundaries: [n,n+1,n+15,n+30,n+31,n+32]).block.interleavedPCM)]
            for (name, other) in paths {
                let differences = zip(pcm, other).enumerated().filter { abs($0.element.0 - $0.element.1) > 1e-7 }
                let maxError = zip(pcm, other).map { abs($0-$1) }.max() ?? 0
                print("R02 diff path=\(name) linear=\(linear) rate=\(rate) mod=\(modulated) tailEnd=\(tailEnd) N=\(n) first=\(differences.first?.offset as Any) last=\(differences.last?.offset as Any) max=\(maxError)")
                XCTAssertEqual(pcm.count, other.count)
                XCTAssertLessThanOrEqual(maxError, 1e-7, "\(name) linear=\(linear) rate=\(rate) mod=\(modulated)")
            }
        } } } }
    }
}

final class RuntimeCMixerColdPlanAssemblyTests: XCTestCase {
    func testUnchangedEarlyOutputTargetIDDependsOnLaterNoteCount() throws {
        let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125],
            baseSampleRate: 8_363, loopLength: 4, loopType: 1)
        let instrument = PlaybackInstrument(index: 1, samples: [sample],
            noteSampleMap: Array(repeating: 0, count: 96))
        let first = makePlaybackRow(index: 0, note: 49, instrument: 1)
        let empty = makePlaybackRow(index: 1)
        let quietTail = makePlaybackRow(index: 2)
        let noteTail = makePlaybackRow(index: 2, note: 53, instrument: 1)
        func plan(tail: PlaybackRow) -> RuntimeCMixerAdapterEventPlan {
            RuntimeCMixerAdapterEventPlan.make(song: makePlaybackSong(
                orderPatternIndices: [0], patternRowsByIndex: [0: [first, empty, tail]],
                instrumentsByIndex: [1: instrument], initialTiming: .init(speed: 3, bpm: 125)
            ), sampleRate: 48_000)
        }
        let short = plan(tail: quietTail), long = plan(tail: noteTail)
        func earlyTarget(_ plan: RuntimeCMixerAdapterEventPlan) -> RuntimeCMixerAdapterEvent? {
            plan.events.first { event in
                guard event.source.orderIndex == 0, event.source.rowIndex == 0 else { return false }
                if case .audibleTargetUpdate = event.action { return true }
                return false
            }
        }
        let before = try XCTUnwrap(earlyTarget(short))
        let after = try XCTUnwrap(earlyTarget(long))
        XCTAssertEqual(before.source, after.source)
        XCTAssertEqual(before.scheduledFrame, after.scheduledFrame)
        XCTAssertEqual(before.action, after.action)
        XCTAssertEqual(before.categories, after.categories)
        XCTAssertNotEqual(before.id, after.id,
            "Current whole-plan family IDs require knowledge of later events")
    }

    func testRowEffectCategoriesShareStorageAcrossRepeatedOrderedShapes() throws {
        let noteLabels = Set(["note_trigger", "replacement", "sample_offset", "key_off"])
        var sharedGroups = 0
        for name in ["vibrato-semantics", "fine-pitch-directional-memory",
                     "extra-fine-pitch-directional-memory", "fine-volume-directional-memory"] {
            let plan = try categoryFixture(name)
            let selected = plan.events.filter { event in
                switch event.action {
                case .noteTrigger: return event.categories.allSatisfy(noteLabels.contains)
                case .gainPanUpdate: return true
                case .stepUpdate:
                    return event.categories.contains { ["vibrato_update", "e1x_fine_portamento_up",
                        "e2x_fine_portamento_down", "xxy_extra_fine_portamento"].contains($0) }
                default: return false
                }
            }
            for (labels, events) in Dictionary(grouping: selected, by: \.categories) where events.count > 1 {
                sharedGroups += 1
                for next in events.dropFirst() { assertCategoryStorageShared(events[0].categories, next.categories) }
                XCTAssertEqual(events.map(\.categories), Array(repeating: labels, count: events.count))
            }
        }
        XCTAssertGreaterThan(sharedGroups, 8)
    }

    func testSharedCategoryCopyMutationCannotChangePublishedPlanOrQueue() throws {
        let plan = try categoryFixture("vibrato-semantics")
        let original = try XCTUnwrap(plan.events.first { $0.categories.contains("vibrato_update") })
        let expected = original.categories
        let json = try JSONEncoder().encode(plan.events.map(\.categories))
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 48_000), maximumRenderFrames: 4096)
        let configured = core.configureAdapterEventSchedule(plan.eventStorage, runtimeFrameOffset: 0)
        XCTAssertTrue(configured.planStorageShared)
        XCTAssertEqual(configured.fullQueuedEventCopyCount, 0)
        let retained = core.adapterEventScheduleForTesting()
        let queued = try XCTUnwrap(retained.events.first { $0.id == original.id })
        assertCategoryStorageShared(original.categories, queued.categories)
        var clientCopy = original.categories
        clientCopy[0] = "client_only"
        clientCopy.append("client_only")
        XCTAssertEqual(queued.categories, expected)
        XCTAssertEqual(try JSONEncoder().encode(plan.events.map(\.categories)), json)
        original.categories.withUnsafeBufferPointer { source in
            clientCopy.withUnsafeBufferPointer { changed in XCTAssertNotEqual(source.baseAddress, changed.baseAddress) }
        }
        core.clearAdapterEventSchedule()
        XCTAssertEqual(queued.categories, expected)
        XCTAssertEqual(plan.events.first { $0.id == original.id }?.categories, expected)
    }

    func testEmptyDuplicateAndRareCategoriesSurviveAssemblyNativeDiagnosticsAndJSON() throws {
        let labels = [[], ["dup", "dup"], ["step_update", "vibrato_update", "effect_memory_reused",
            "6xy_vibrato_memory_applied", "vibrato_volume_slide_6xy"]]
        let input = labels.enumerated().map { index, categories in
            let update = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 1, sampleIndex: nil,
                sourceEventIndex: nil, source: .init(orderIndex: 0, patternIndex: 0, rowIndex: index),
                tick: 0, scheduledFrame: index, bpm: 125, speed: 6, state: .init(), selectionFrame: index)
            return event(index, index, categories: categories, action: .channelSemanticUpdate(update))
        }
        let result = assemble(Array(input.reversed()))
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 8)
        let configured = core.configureAdapterEventSchedule(RuntimeCMixerAdapterEventStorage(events: result.events), runtimeFrameOffset: 0)
        XCTAssertTrue(configured.planStorageShared)
        XCTAssertTrue(renderRuntimePCM(core, frames: 4).allSatisfy { $0 == 0 })
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.map { $0.event.categories }, labels)
        XCTAssertEqual(applied.map(\.appliedFrame), [0, 1, 2])
        XCTAssertEqual(try JSONEncoder().encode(applied.map { $0.event.categories }), try JSONEncoder().encode(labels))
        var emptyCopy = result.events[0].categories
        var duplicateCopy = result.events[1].categories
        emptyCopy.append("client_only"); duplicateCopy.removeLast()
        XCTAssertEqual(result.events.map(\.categories), labels)
    }

    func testRareAmigaNoteMetadataRetainsExactOrderedCategoryValues() throws {
        let plan = try categoryFixture("amiga-fine-extra-fine-finetune")
        let notes = plan.events.filter { if case .noteTrigger = $0.action { return true }; return false }
        let expected: [[String]: Int] = [
            ["note_trigger", "amiga_frequency_table", "amiga_period_sample_step"]: 14,
            ["note_trigger", "amiga_frequency_table", "amiga_period_sample_step", "key_off"]: 5,
            ["note_trigger", "replacement", "amiga_frequency_table", "amiga_period_sample_step"]: 4,
            ["note_trigger", "replacement", "e1x_fine_portamento_up", "amiga_frequency_table", "amiga_period_sample_step"]: 2,
            ["note_trigger", "replacement", "e2x_fine_portamento_down", "amiga_frequency_table", "amiga_period_sample_step"]: 2,
            ["note_trigger", "replacement", "e5x_set_finetune", "amiga_frequency_table", "amiga_period_sample_step"]: 21,
            ["note_trigger", "replacement", "xxy_extra_fine_portamento", "x1x_extra_fine_portamento_up",
                "amiga_frequency_table", "amiga_period_sample_step"]: 2,
            ["note_trigger", "replacement", "xxy_extra_fine_portamento", "x2x_extra_fine_portamento_down",
                "amiga_frequency_table", "amiga_period_sample_step"]: 2,
        ]
        XCTAssertEqual(Dictionary(grouping: notes, by: \.categories).mapValues(\.count), expected)
    }

    private func categoryFixture(_ name: String) throws -> RuntimeCMixerAdapterEventPlan {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = root.appendingPathComponent("tests/reference-xm/generated/\(name).xm").path
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: path), modulePath: path)
        return RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
    }

    private func assertCategoryStorageShared(_ lhs: [String], _ rhs: [String],
                                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(lhs.isEmpty, file: file, line: line)
        lhs.withUnsafeBufferPointer { a in
            rhs.withUnsafeBufferPointer { b in XCTAssertEqual(a.baseAddress, b.baseAddress, file: file, line: line) }
        }
    }

    func testRareChannelPayloadDoesNotDetermineEveryEventSlotWidth() {
        XCTAssertLessThan(MemoryLayout<RuntimeCMixerAdapterEventAction>.stride,
            MemoryLayout<PlaybackXMChannelUpdate>.stride)
        XCTAssertLessThanOrEqual(MemoryLayout<RuntimeCMixerAdapterEvent>.stride, 192)
    }

    func testRareChannelPayloadRetainsValueEqualityAndEveryOptionalField() {
        for populated in [false, true] {
            let source = PlaybackPosition(orderIndex: 3, patternIndex: 7, rowIndex: 9)
            var update = PlaybackXMChannelUpdate(channelIndex: 2, instrumentIndex: 4,
                sampleIndex: populated ? 15 : nil, sourceEventIndex: populated ? 31 : nil,
                source: source, tick: 3, scheduledFrame: 12, bpm: 137, speed: 5,
                state: .init(volumeTick: 17, panTick: 23, keyOn: false,
                    fadeoutAccumulator: 12345, volumeValue: 0.375, panValue: 0.75),
                carriedInstrumentIndex: populated ? 6 : nil,
                cachedDefaultVolume: populated ? 0 : nil,
                cachedDefaultPan: populated ? 255 : nil, selectionFrame: 8)
            let original = RuntimeCMixerAdapterEvent(id: 11, source: source, channelIndex: 2,
                syntheticTick: 3, scheduledFrame: 12, action: .channelSemanticUpdate(update),
                categories: ["xm_channel_semantic_tick", "duplicate", "duplicate"],
                effectType: 14, effectParam: 0, volumeColumn: populated ? 255 : nil)
            XCTAssertEqual(original.action, .channelSemanticUpdate(update))
            let result = assemble([original, event(2, 0)])
            XCTAssertEqual(result.events, [event(2, 0), original])
            XCTAssertEqual(result.events[1].activeEventIndex, update.sourceEventIndex)
            guard case let .channelSemanticUpdate(retained) = result.events[1].action else {
                return XCTFail("Missing channel semantic value")
            }
            XCTAssertEqual(retained, update)
            XCTAssertEqual(result.events[1].categories, original.categories)
            update.selectionFrame += 1
            XCTAssertNotEqual(original.action, .channelSemanticUpdate(update))
        }
    }

    func testRareChannelPayloadSharesQueueStorageAndDispatchesWithoutInventingAVoice() throws {
        let update = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 3, sampleIndex: nil,
            sourceEventIndex: nil, source: .init(orderIndex: 1, patternIndex: 2, rowIndex: 3),
            tick: 1, scheduledFrame: 6, bpm: 125, speed: 6, state: .init(),
            carriedInstrumentIndex: 3, cachedDefaultVolume: 0, cachedDefaultPan: 255, selectionFrame: 6)
        let original = event(7, 6, categories: ["xm_channel_semantic_tick"],
            action: .channelSemanticUpdate(update))
        let storage = RuntimeCMixerAdapterEventStorage(events: [original])
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        let configured = core.configureAdapterEventSchedule(storage, runtimeFrameOffset: 0)
        XCTAssertTrue(configured.planStorageShared)
        XCTAssertEqual(configured.fullQueuedEventCopyCount, 0)
        let retained = core.adapterEventScheduleForTesting()
        storage.events.withUnsafeBufferPointer { source in
            retained.events.withUnsafeBufferPointer { queued in XCTAssertEqual(source.baseAddress, queued.baseAddress) }
        }
        XCTAssertTrue(renderRuntimePCM(core, frames: 8).allSatisfy { $0 == 0 })
        let applied = try XCTUnwrap(core.drainAppliedAdapterEventDiagnostics().first)
        XCTAssertEqual(applied.event, original)
        XCTAssertEqual(applied.appliedFrame, 6)
        XCTAssertEqual(applied.eventFrameDelta, 0)
        XCTAssertEqual(core.channelSemanticStateForTesting(0), update)
        XCTAssertEqual(core.snapshot().activeVoiceCount, 0)
    }

    func testTriggerPayloadRemainsCompactAndSharesPCMThroughPermutation() {
        let original = event(4, 2, action: trigger())
        let result = assemble([original, event(1, 0)])
        XCTAssertEqual(result.events, [event(1, 0), original])
        XCTAssertLessThan(MemoryLayout<RuntimeCMixerAdapterEvent>.stride,
            MemoryLayout<SyntheticTrackerEvent>.stride + MemoryLayout<PlaybackSongSyntheticEventMapping>.stride)
        guard case let .noteTrigger(_, before, beforeMapping) = original.action,
              case let .noteTrigger(_, after, afterMapping) = result.events[1].action else {
            return XCTFail("Trigger payload must survive physical reordering")
        }
        XCTAssertEqual(before, after)
        XCTAssertEqual(beforeMapping, afterMapping)
        before.sample.monoPCM.withUnsafeBufferPointer { source in
            after.sample.monoPCM.withUnsafeBufferPointer { retained in
                XCTAssertEqual(source.baseAddress, retained.baseAddress)
            }
        }
    }

    func testCompactKeysPreserveExactColdComparatorAndPayloads() {
        let input = [event(9, 12, tick: 1), event(7, 8, tick: 2, action: .stepUpdate(activeEventIndex: 0, playbackStep: 2)),
            event(6, 8, tick: 1, order: 1, row: 4), event(4, 8, tick: 1, row: 5),
            event(3, 8, tick: 1, row: 2), event(2, 8, order: 3, row: 1, action: trigger())]
        let result = assemble(input)
        XCTAssertEqual(result.events, legacyColdOrder(input))
        XCTAssertEqual(result.events.map(\.id), [2, 3, 4, 6, 7, 9])
        XCTAssertEqual(result.metrics.wideEventSortCount, 0)
        XCTAssertEqual(result.metrics.orderingRecordSortCount, 1)
    }

    func testIdenticalKeysRetainWriterOrderWithoutPatternOrChannelTieKeys() {
        let input = [event(5, 0, pattern: 9, channel: 3), event(5, 0, pattern: 2, channel: 1),
                     event(5, 0, pattern: 4, channel: 0)]
        let result = assemble(input)
        XCTAssertEqual(result.events, input)
        XCTAssertEqual(result.events, legacyColdOrder(input))
        XCTAssertEqual(result.metrics.fullWidthPlanCopyCount, 0)
    }

    func testSameFrameActionPrioritiesMatchTheLegacyColdComparator() {
        let source = PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0)
        let channel = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 1, sampleIndex: 0,
            sourceEventIndex: 0, source: source, tick: 0, scheduledFrame: 0, bpm: 125, speed: 6, state: .init())
        let audible = PlaybackXMAudibleUpdate(eventIndex: 0, channelIndex: 0, source: source, tick: 0,
            scheduledFrame: 0, bpm: 125, speed: 6, amplitude: 0.5, pan: 0, durationFrames: 1, intent: "test")
        let actions: [RuntimeCMixerAdapterEventAction] = [
            .audibleTargetUpdate(audible), .channelSemanticUpdate(channel),
            .envelopeSemanticUpdate(activeEventIndex: 0, state: .init()),
            .envelopePositionUpdate(activeEventIndex: 0, positionFrame: 1),
            .playbackStateChange(activeEventIndex: 0, change: .reset(.init(volumeEnvelope: true))),
            trigger(), .sourceStop(activeEventIndex: 0), .noteCut(activeEventIndex: 0),
            .stepUpdate(activeEventIndex: 0, playbackStep: 2), .gainPanUpdate(activeEventIndex: 0, gain: 0.5, pan: nil)
        ]
        let input = actions.enumerated().map { event($0.offset, 0, action: $0.element) }
        XCTAssertEqual(assemble(input).events, legacyColdOrder(input))
        XCTAssertEqual(assemble(input).events.map(\.id), [8, 9, 6, 7, 5, 4, 3, 1, 2, 0])
    }

    func testCategoriesPreserveLexicalUnionAndSkipOnlyIdenticalConsecutiveRuns() {
        let lists = [["βeta", "Alpha", "dup", "dup"], ["βeta", "Alpha", "dup", "dup"],
                     ["dup", "Alpha"], [], ["βeta"]]
        let input = lists.enumerated().map { event($0.offset, $0.offset, categories: $0.element) }
        let result = assemble(input)
        XCTAssertEqual(result.categories, Array(Set(input.flatMap(\.categories))).sorted())
        XCTAssertEqual(result.events.map(\.categories), lists)
        XCTAssertEqual(result.metrics.categoryUnionCount, 4)
        XCTAssertEqual(result.metrics.categoryFlatMapCount, 0)
    }

    func testNontrivialInversionReusesStorageAndMovesOnlyDisplacedEvents() {
        let input = [event(0, 0), event(1, 4), event(2, 3), event(3, 7)]
        let result = assemble(input)
        XCTAssertEqual(result.events, legacyColdOrder(input))
        XCTAssertEqual(result.events.map(\.id), [0, 2, 1, 3])
        XCTAssertEqual(result.metrics.fullWidthPlanCopyCount, 0)
        XCTAssertEqual(result.metrics.wideEventMoveCount, 2)
    }

    func testLongPermutationCyclePreservesIndirectPayloadsAndUnicodeCategories() {
        let count = 257
        let input = (0..<count).map { index in
            event(index * 7 + 3, (index + count - 1) % count,
                categories: ["owned-\(index)-\(String(repeating: "音", count: 40))"], action: trigger())
        }
        let result = assemble(input)
        XCTAssertEqual(result.events, legacyColdOrder(input))
        XCTAssertEqual(result.metrics.wideEventMoveCount, count)
        for value in result.events {
            let original = input[(value.id - 3) / 7]
            assertCategoryStorageShared(value.categories, original.categories)
            guard case let .noteTrigger(_, actual, _) = value.action,
                  case let .noteTrigger(_, expected, _) = original.action else {
                return XCTFail("An indirect payload changed during permutation")
            }
            XCTAssertEqual(actual, expected)
        }
    }

    func testAssemblyCopyKeepsIndependentNonInvolutionPermutationAndRangeRemoval() {
        let source = PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0)
        let channel = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 1, sampleIndex: 0,
            sourceEventIndex: nil, source: source, tick: 0, scheduledFrame: 0,
            bpm: 125, speed: 6, state: .init())
        let frames = [2, 0, 1, 4, 3, 5] // A 3-cycle, a 2-cycle and a fixed point.
        let input = frames.enumerated().map { index, frame in
            event(index, frame, categories: ["copy-\(index)-\(String(repeating: "category", count: 8))"],
                action: index.isMultiple(of: 2) ? trigger() : .channelSemanticUpdate(channel))
        }
        var first = RuntimeCMixerAdapterPlanAssembly(initialCapacity: input.count)
        for value in input { first.append(value) }
        var copy = first
        let bounded = first.finish(admittedFrames: 1..<5)
        let full = copy.finish()
        XCTAssertEqual(full.events, legacyColdOrder(input))
        XCTAssertEqual(bounded.events, full.events.filter { (1..<5).contains($0.scheduledFrame) })
        XCTAssertEqual(full.metrics.wideEventMoveCount, 5)
        XCTAssertEqual(bounded.categories, full.categories)
    }

    func testSingleOwnerPermutationRemainsValidAfterConstructionScopeIsReleased() {
        func construct() -> RuntimeCMixerAdapterPlanAssembly.Result {
            var assembly = RuntimeCMixerAdapterPlanAssembly(initialCapacity: 31)
            for index in 0..<31 {
                assembly.append(event(index, (index + 30) % 31,
                    categories: ["single-\(index)-\(String(repeating: "retained", count: 16))"], action: trigger()))
            }
            return assembly.finish(admittedFrames: 1..<30)
        }
        for _ in 0..<16 {
            let result = construct()
            XCTAssertEqual(result.events.map(\.id), Array(2..<31))
            for value in result.events {
                XCTAssertEqual(value.categories, ["single-\(value.id)-\(String(repeating: "retained", count: 16))"])
                guard case let .noteTrigger(_, payload, _) = value.action else {
                    return XCTFail("A sole-owner payload did not survive construction")
                }
                XCTAssertFalse(payload.sample.monoPCM.isEmpty)
            }
        }
    }

    func testEmptyAndSingleEventPlansReuseTheirConstructionStorage() {
        let empty = assemble([])
        XCTAssertTrue(empty.events.isEmpty)
        XCTAssertTrue(empty.categories.isEmpty)
        XCTAssertTrue(empty.runtimeOrderingEntries.isEmpty)
        XCTAssertEqual(empty.metrics.orderingRecordSortCount, 0)
        XCTAssertEqual(empty.metrics.fullWidthPlanCopyCount, 0)
        let single = event(4, -1, tick: 2, order: 3, categories: ["only"])
        let result = assemble([single])
        XCTAssertEqual(result.events, [single])
        XCTAssertEqual(result.categories, ["only"])
        XCTAssertEqual(result.metrics.fullWidthPlanCopyCount, 0)
        XCTAssertEqual(result.metrics.orderingRecordSortCount, 0)
    }

    func testLargeSyntheticPlanPinsCompactSortCopyAndCategoryWork() {
        let count = 8_192
        var assembly = RuntimeCMixerAdapterPlanAssembly(initialCapacity: 0)
        XCTAssertTrue(assembly.reserveAdditionalCapacity([count]))
        for index in (0..<count).reversed() { assembly.append(event(index, index, categories: ["stress"])) }
        let result = assembly.finish()
        XCTAssertEqual(result.events.map(\.id), Array(0..<count))
        XCTAssertEqual(result.metrics.eventCount, count)
        XCTAssertEqual(result.runtimeOrderingEntries.count, count)
        XCTAssertEqual(result.metrics.orderingRecordSortCount, 1)
        XCTAssertEqual(result.metrics.fullWidthPlanCopyCount, 0)
        XCTAssertEqual(result.metrics.wideEventMoveCount, count)
        XCTAssertEqual(result.metrics.wideEventSortCount, 0)
        XCTAssertEqual(result.metrics.categoryUnionCount, 1)
        XCTAssertEqual(result.metrics.categoryFlatMapCount, 0)
        XCTAssertEqual(result.metrics.reservedCapacity, count)
        XCTAssertLessThanOrEqual(MemoryLayout<RuntimeCMixerAdapterPlanAssembly.OrderingRecord>.stride, 64)
    }

    func testCapacityOverflowDoesNotAllocateOrLoseAnExistingEvent() {
        var assembly = RuntimeCMixerAdapterPlanAssembly(initialCapacity: 1)
        let expected = event(0, 0)
        assembly.append(expected)
        XCTAssertFalse(assembly.reserveAdditionalCapacity([Int.max]))
        XCTAssertEqual(assembly.finish().events, [expected])
    }

    func testLoopRangeCompactionPreservesRawIDsWriterTiesCategoriesAndRuntimeKeys() {
        let input = [event(91, 12, categories: ["after"]), event(8, 5), event(8, 5),
            event(3, 4, categories: ["before"]), event(42, 9, tick: 1), event(7, 5)]
        let full = assemble(input)
        for range in [5..<10, 0..<0, 0..<20] {
            var assembly = RuntimeCMixerAdapterPlanAssembly(initialCapacity: input.count)
            for value in input { assembly.append(value) }
            let bounded = assembly.finish(admittedFrames: range)
            let expected = full.events.filter { range.contains($0.scheduledFrame) }
            XCTAssertEqual(bounded.events, expected)
            XCTAssertEqual(bounded.categories, full.categories, "Out-of-range diagnostic categories remain visible")
            XCTAssertEqual(bounded.metrics.fullWidthPlanCopyCount, 0)
            let compactStorage = RuntimeCMixerAdapterEventStorage(events: bounded.events,
                orderingEntries: bounded.runtimeOrderingEntries, scheduleMetadata: bounded.scheduleMetadata)
            XCTAssertEqual(compactStorage, RuntimeCMixerAdapterEventStorage(events: expected))
        }
    }

    func testResultingRuntimeKeysRetainTheDistinctComparatorAndCachedStorage() {
        XCTAssertEqual(MemoryLayout<RuntimeCMixerAdapterPlanAssembly.OrderingRecord>.stride, 56)
        XCTAssertEqual(MemoryLayout<RuntimeCMixerAdapterEventStorage.OrderEntry>.stride, 32)
        XCTAssertEqual(MemoryLayout<RuntimeCMixerEventCategories>.stride, 2)
        let input = [event(3, 6, categories: ["key_off", "hxy_global_volume"], action: trigger()),
                     event(2, 6, tick: 2, categories: ["key_off_fadeout", "global_volume_update"],
                           action: .gainPanUpdate(activeEventIndex: 0, gain: 0.5, pan: nil))]
        let result = assemble(input)
        XCTAssertEqual(result.events.map(\.id), [3, 2])
        let plan = RuntimeCMixerAdapterEventPlan(generated: true, sampleRate: 100, plannedSongEndFrame: 10,
            plannedEventCount: result.events.count, events: result.events, categories: result.categories, plan: nil,
            runtimeOrderingEntries: result.runtimeOrderingEntries, scheduleMetadata: result.scheduleMetadata)
        XCTAssertEqual(plan.eventStorage, RuntimeCMixerAdapterEventStorage(events: result.events))
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        for _ in 0..<2 {
            let configured = core.configureAdapterEventSchedule(plan.eventStorage, runtimeFrameOffset: 0)
            XCTAssertTrue(configured.planStorageShared)
            XCTAssertEqual(configured.fullQueuedEventCopyCount, 0)
            let snapshot = core.adapterEventScheduleForTesting()
            XCTAssertEqual(snapshot.references.map { snapshot.events[$0.planEventIndex].id }, [2, 3])
            XCTAssertEqual(snapshot.references.map(\.hasKeyOff), [false, true])
            XCTAssertEqual(snapshot.references.map(\.hasGlobalVolumeUpdate), [true, false])
            XCTAssertEqual(snapshot.references.map(\.categoryMask), [6, 6])
            XCTAssertEqual(snapshot.references.map(\.preparedBirthIndex), [-1, 0])
            plan.events.withUnsafeBufferPointer { original in
                snapshot.events.withUnsafeBufferPointer { retained in XCTAssertEqual(original.baseAddress, retained.baseAddress) }
            }
            core.clearAdapterEventSchedule()
        }
        core.configureAdapterEventSchedule(plan.eventStorage, runtimeFrameOffset: 0)
        _ = renderRuntimePCM(core, frames: 7)
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.map { $0.event.id }, [2, 3])
        XCTAssertEqual(applied.map(\.appliedFrame), [6, 6])
        XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
    }

    private func assemble(_ input: [RuntimeCMixerAdapterEvent]) -> RuntimeCMixerAdapterPlanAssembly.Result {
        var assembly = RuntimeCMixerAdapterPlanAssembly(initialCapacity: input.count)
        for event in input { assembly.append(event) }
        return assembly.finish()
    }

    private func event(_ id: Int, _ frame: Int, tick: Int = 0, order: Int = 0, row: Int = 0,
                       pattern: Int = 0, channel: Int = 0, categories: [String] = ["test"],
                       action: RuntimeCMixerAdapterEventAction = .noteCut(activeEventIndex: nil)) -> RuntimeCMixerAdapterEvent {
        .init(id: id, source: .init(orderIndex: order, patternIndex: pattern, rowIndex: row), channelIndex: channel,
              syntheticTick: tick, scheduledFrame: frame, action: action, categories: categories)
    }

    private func trigger() -> RuntimeCMixerAdapterEventAction {
        .noteTrigger(eventIndex: 0, event: .init(row: 0, scheduledStartFrame: 0,
            sample: .init(monoPCM: Array(repeating: 1, count: 64)), gain: 1), mapping: makeSyntheticEventMapping())
    }

    // Independent tiny-input oracle retains the previous wide-value comparator verbatim.
    private func legacyColdOrder(_ input: [RuntimeCMixerAdapterEvent]) -> [RuntimeCMixerAdapterEvent] {
        input.sorted { lhs, rhs in
            if lhs.scheduledFrame != rhs.scheduledFrame { return lhs.scheduledFrame < rhs.scheduledFrame }
            if lhs.syntheticTick != rhs.syntheticTick { return lhs.syntheticTick < rhs.syntheticTick }
            if priority(lhs.action) != priority(rhs.action) { return priority(lhs.action) < priority(rhs.action) }
            if lhs.source.orderIndex != rhs.source.orderIndex { return lhs.source.orderIndex < rhs.source.orderIndex }
            if lhs.source.rowIndex != rhs.source.rowIndex { return lhs.source.rowIndex < rhs.source.rowIndex }
            return lhs.id < rhs.id
        }
    }

    private func priority(_ action: RuntimeCMixerAdapterEventAction) -> Int {
        switch action {
        case .gainPanUpdate, .stepUpdate: return 0
        case .noteCut, .sourceStop: return 1
        case .noteTrigger: return 2
        case .playbackStateChange: return 3
        case .envelopePositionUpdate: return 4
        case .envelopeSemanticUpdate, .channelSemanticUpdate: return 5
        case .audibleTargetUpdate: return 6
        }
    }
}

final class RuntimeCMixerQueueReferenceTests: XCTestCase {
    private struct QueueValue: Equatable {
        let event: RuntimeCMixerAdapterEvent
        let frame: Int
    }

    func testAlreadyOrderedInputMatchesLegacyQueueWithoutFullEventCopies() {
        let events = [event(0, 0), event(1, 4), event(2, 9)]
        let core = makeCore()
        let result = core.configureAdapterEventSchedule(events, runtimeFrameOffset: 0)
        XCTAssertEqual(queue(core), legacyQueue(events, offset: 0))
        XCTAssertEqual(result.fullQueuedEventCopyCount, 0)
        XCTAssertEqual(result.fullEventSortCount, 0)
        XCTAssertEqual(result.descriptorSortCount, 0)
        XCTAssertLessThanOrEqual(result.descriptorStride, 64)
        XCTAssertTrue(result.planStorageShared)
    }

    func testSmallInversionIsStillOrderedExactly() {
        let events = [event(0, 4), event(1, 3), event(2, 5), event(3, 7)]
        let core = makeCore()
        core.configureAdapterEventSchedule(events, runtimeFrameOffset: 0)
        XCTAssertEqual(queue(core), legacyQueue(events, offset: 0))
        XCTAssertEqual(queue(core).map { $0.event.id }, [1, 0, 2, 3])
    }

    func testSameFrameActionsRetainRuntimePriorityBeforeIdentity() {
        let actions: [RuntimeCMixerAdapterEventAction] = [
            .envelopePositionUpdate(activeEventIndex: 0, positionFrame: 2),
            triggerAction(), .noteCut(activeEventIndex: 0),
            .gainPanUpdate(activeEventIndex: 0, gain: 0.5, pan: nil),
            .stepUpdate(activeEventIndex: 0, playbackStep: 2),
            .playbackStateChange(activeEventIndex: 0, change: .reset(.init(volumeEnvelope: true)))
        ]
        let events = actions.enumerated().map { event($0.offset, 0, action: $0.element) }
        let core = makeCore()
        core.configureAdapterEventSchedule(events, runtimeFrameOffset: 0)
        XCTAssertEqual(queue(core), legacyQueue(events, offset: 0))
        XCTAssertEqual(queue(core).map { $0.event.id }, [3, 4, 2, 1, 5, 0])
    }

    func testEqualFrameIdentityTiesRetainOriginalWriterOrder() {
        let events = [8, 2, 2, 5].enumerated().map { event($0.element, 0, channel: $0.offset) }
        let core = makeCore()
        core.configureAdapterEventSchedule(events, runtimeFrameOffset: 0)
        XCTAssertEqual(queue(core), legacyQueue(events, offset: 0))
        XCTAssertEqual(queue(core).map { $0.event.channelIndex }, [1, 2, 3, 0])
    }

    func testNonzeroStartFiltersPrefixAndRetainsAllBoundaryEvents() {
        let events = [event(0, 2), event(1, 10, action: triggerAction()),
                      event(2, 10, action: .stepUpdate(activeEventIndex: 0, playbackStep: 2)), event(3, 12)]
        let core = makeCore()
        let result = core.configureAdapterEventSchedule(events, runtimeFrameOffset: -10)
        XCTAssertEqual(queue(core), legacyQueue(events, offset: -10))
        XCTAssertEqual(queue(core).map(\.frame), [0, 0, 2])
        XCTAssertEqual(queue(core).map { $0.event.id }, [2, 1, 3])
        XCTAssertEqual(result.skippedNegativeRuntimeFrameCount, 1)
        XCTAssertEqual(result.skippedOverflowCount, 0)
    }

    func testPositiveAndNegativeOffsetOverflowIsRejectedBeforePrefixFiltering() {
        let events = [event(0, Int.min), event(1, -1), event(2, 0), event(3, Int.max)]
        for offset in [Int.max, Int.min] {
            let core = makeCore()
            let result = core.configureAdapterEventSchedule(events, runtimeFrameOffset: offset)
            XCTAssertEqual(queue(core), legacyQueue(events, offset: offset))
            XCTAssertEqual(result.skippedOverflowCount, offset == Int.max ? 1 : 2)
            XCTAssertEqual(result.skippedNegativeRuntimeFrameCount, offset == Int.max ? 1 : 2)
        }
    }

    func testSecondConfigurationSharesTheSameImmutablePlanStorage() {
        let events = [event(0, 0), event(1, 3)]
        let plan = RuntimeCMixerAdapterEventPlan(generated: true, sampleRate: 100, plannedSongEndFrame: 5,
            plannedEventCount: events.count, events: events, categories: [], plan: nil)
        let core = makeCore()
        for _ in 0..<2 {
            let result = core.configureAdapterEventSchedule(plan.eventStorage, runtimeFrameOffset: 0)
            XCTAssertTrue(result.planStorageShared)
            let snapshot = core.adapterEventScheduleForTesting()
            plan.events.withUnsafeBufferPointer { source in
                snapshot.events.withUnsafeBufferPointer { retained in
                    XCTAssertEqual(source.baseAddress, retained.baseAddress)
                }
            }
            XCTAssertEqual(queue(core), legacyQueue(plan.events, offset: 0))
            core.clearAdapterEventSchedule()
            XCTAssertTrue(core.adapterEventScheduleForTesting().events.isEmpty)
        }
    }

    func testCallerMutationCannotChangeRetainedEventPayloads() {
        var events = [event(7, 0, action: triggerAction())]
        let expected = events
        let core = makeCore()
        core.configureAdapterEventSchedule(events, runtimeFrameOffset: 0)
        events[0] = event(99, 4)
        XCTAssertEqual(queue(core), legacyQueue(expected, offset: 0))
        _ = renderRuntimePCM(core, frames: 1)
        XCTAssertEqual(core.drainAppliedAdapterEventDiagnostics().map { $0.event }, expected)
    }

    func testGenerationReplacementAndClearInvalidateOldReferences() {
        let core = makeCore()
        core.configureAdapterEventSchedule([event(10, 1, action: triggerAction())], runtimeFrameOffset: 0)
        let replacement = event(21, 2, action: triggerAction())
        core.configureAdapterEventSchedule([replacement], runtimeFrameOffset: 0)
        _ = renderRuntimePCM(core, frames: 3)
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.map(\.event), [replacement])
        XCTAssertEqual(applied.map(\.appliedFrame), [2])
        core.configureAdapterEventSchedule([event(30, 4)], runtimeFrameOffset: 0)
        core.clearAdapterEventSchedule()
        _ = renderRuntimePCM(core, frames: 3)
        XCTAssertTrue(core.drainAppliedAdapterEventDiagnostics().isEmpty)
        XCTAssertTrue(core.adapterEventScheduleForTesting().references.isEmpty)
    }

    func testLoopReferencesUseTheirOwnStorageAndPreserveIterationBoundaries() {
        let initial = [event(3, 0, action: triggerAction())]
        let loopEvents = [event(4, 0, action: .gainPanUpdate(activeEventIndex: 0, gain: 0.5, pan: nil)), event(5, 2)]
        let position = PlaybackPosition(orderIndex: 1, patternIndex: 2, rowIndex: 0)
        let loop = RuntimeCMixerAdapterEventLoopRange(playbackRange: .init(
            orderEntry: .init(orderIndex: 1, patternIndex: 2), firstPosition: position, lastPosition: position, rowCount: 1),
            plannedStartFrame: 0, plannedEndFrame: 4, events: loopEvents)
        let core = makeCore()
        let result = core.configureAdapterEventSchedule(initial, runtimeFrameOffset: 0, loopRange: loop)
        XCTAssertEqual(queue(core), legacyQueue(initial, offset: 0) + legacyQueue(loopEvents, offset: 4))
        XCTAssertEqual(result.descriptorSortCount, 0)
        _ = renderRuntimePCM(core, frames: 11)
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.map { $0.event.id }, [3, 4, 5, 4, 5])
        XCTAssertEqual(applied.map(\.plannedRuntimeFrame), [0, 4, 6, 8, 10])
        XCTAssertEqual(applied.map(\.appliedFrame), [0, 4, 6, 8, 10])
        XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        core.clearAdapterEventSchedule()
        _ = renderRuntimePCM(core, frames: 8)
        XCTAssertTrue(core.drainAppliedAdapterEventDiagnostics().isEmpty)
    }

    func testRuntimeReferencesMatchOfflinePCMAndEveryAppliedFrame() throws {
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        let song = makePlaybackSong(orderPatternIndices: [0, 0], patternRowsByIndex: [0: [
            makePlaybackRow(index: 0, note: 49, instrument: 1),
            makePlaybackRow(index: 1, effectType: 12, effectParam: 32),
            makePlaybackRow(index: 2, note: 53, instrument: 1)
        ]], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 1, bpm: 25))
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let core = makeCore()
        core.configureAdapterEventSchedule(runtime.events, runtimeFrameOffset: 0)
        let expected = legacyQueue(runtime.events, offset: 0)
        XCTAssertEqual(queue(core), expected)
        let offline = PlaybackSongOfflineRenderer().render(.init(song: song, startOrderIndex: 0, orderCount: song.orders.count, config: core.config, rows: 6))
        var pcm = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
        while pcm.count < offline.block.interleavedPCM.count {
            pcm += renderRuntimePCM(core, frames: min(7, offline.block.frameCount - pcm.count))
            applied += core.drainAppliedAdapterEventDiagnostics()
        }
        XCTAssertEqual(applied.map(\.event), expected.map(\.event))
        XCTAssertEqual(applied.map(\.plannedRuntimeFrame), expected.map(\.frame))
        XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.plannedRuntimeFrame) && $0.eventFrameDelta == 0 })
        XCTAssertEqual(pcm.count, offline.block.interleavedPCM.count)
        XCTAssertLessThanOrEqual(zip(pcm, offline.block.interleavedPCM).map { abs($0 - $1) }.max() ?? 0, 1e-7)
    }

    private func event(_ id: Int, _ frame: Int, channel: Int = 0,
                       action: RuntimeCMixerAdapterEventAction = .noteCut(activeEventIndex: nil)) -> RuntimeCMixerAdapterEvent {
        .init(id: id, source: .init(orderIndex: 1, patternIndex: 2, rowIndex: id), channelIndex: channel,
              syntheticTick: id % 3, scheduledFrame: frame, action: action, categories: ["queue_test"])
    }

    private func triggerAction() -> RuntimeCMixerAdapterEventAction {
        .noteTrigger(eventIndex: 0, event: .init(row: 0, scheduledStartFrame: 0,
            sample: .init(monoPCM: Array(repeating: 1, count: 64)), gain: 1), mapping: makeSyntheticEventMapping())
    }

    private func makeCore() -> RuntimeCMixerRenderCore {
        .init(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64,
              outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
    }

    private func queue(_ core: RuntimeCMixerRenderCore) -> [QueueValue] {
        let snapshot = core.adapterEventScheduleForTesting()
        return snapshot.references.map { reference in
            QueueValue(event: (reference.usesLoopStorage ? snapshot.loopEvents : snapshot.events)[reference.planEventIndex],
                       frame: reference.plannedRuntimeFrame)
        }
    }

    // Independent small-input oracle preserves the previous wide-value queue's comparator/filter.
    private func legacyQueue(_ events: [RuntimeCMixerAdapterEvent], offset: Int) -> [QueueValue] {
        events.compactMap { event -> QueueValue? in
            let adjusted = event.scheduledFrame.addingReportingOverflow(offset)
            guard !adjusted.overflow, adjusted.partialValue >= 0 else { return nil }
            return QueueValue(event: event, frame: adjusted.partialValue)
        }.sorted { left, right in
            if left.frame != right.frame { return left.frame < right.frame }
            if priority(left.event.action) != priority(right.event.action) {
                return priority(left.event.action) < priority(right.event.action)
            }
            return left.event.id < right.event.id
        }
    }

    private func priority(_ action: RuntimeCMixerAdapterEventAction) -> Int {
        switch action {
        case .gainPanUpdate, .stepUpdate: return 0
        case .noteCut, .sourceStop: return 1
        case .noteTrigger: return 2
        case .playbackStateChange: return 3
        case .envelopePositionUpdate: return 4
        case .envelopeSemanticUpdate, .channelSemanticUpdate: return 5
        case .audibleTargetUpdate: return 6
        }
    }
}

final class RuntimeCMixerTests: XCTestCase {
    func testHeaderZeroC20RevealsContinuingLoopCursorWithoutRetriggerAtBothRates() throws {
        let source = (0..<257).map { Float($0) / 512 - 0.25 }
        for rate in [44_100.0, 48_000] {
            let sample = makePlaybackSample(pcm: source, volume: 0, baseSampleRate: rate,
                loopStart: 0, loopLength: source.count, loopType: 1)
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                makePlaybackRow(index: 0, note: 49, instrument: 1), makePlaybackRow(index: 1),
                makePlaybackRow(index: 2, effectType: 12, effectParam: 32), makePlaybackRow(index: 3)
            ]], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                initialTiming: .init(speed: 6, bpm: 125))
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 4)
            let renderer = PlaybackSongOfflineRenderer(), offline = renderer.render(request)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), row = Int(rate * 0.12), reveal = 2 * row
            XCTAssertEqual(plan, offline.plan)
            XCTAssertEqual(plan.pattern.events.count, 1)
            XCTAssertEqual(plan.pattern.events[0].gain, 0)
            XCTAssertEqual(plan.pattern.events[0].playbackStep, 1)
            XCTAssertTrue(offline.block.interleavedPCM[..<reveal].allSatisfy { $0 == 0 })
            for rows in [1, 2, 3] {
                XCTAssertEqual(renderer.renderWindowed(request, windowRows: rows).block.interleavedPCM, offline.block.interleavedPCM)
            }
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var pcm = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            // Stop immediately before C20 to inspect a live source that has progressed while silent.
            for boundary in [reveal, reveal + 1, offline.block.frameCount] {
                while pcm.count < boundary {
                    pcm += renderRuntimePCM(core, frames: min(997, boundary - pcm.count))
                    applied += core.drainAppliedAdapterEventDiagnostics()
                }
                let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertTrue(voice.active)
                XCTAssertEqual(core.snapshot().activeVoiceCount, 1)
                XCTAssertEqual(voice.samplePosition, Double(boundary % source.count), accuracy: 1e-8)
            }
            XCTAssertEqual(pcm, offline.block.interleavedPCM)
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            XCTAssertEqual(applied.filter { if case .noteTrigger = $0.result { return true }; return false }.count, 1)
            let witness = 3 * row + 23
            XCTAssertEqual(pcm[witness], source[witness % source.count] * 0.5)
            XCTAssertNotEqual(pcm[witness], source[(witness - reveal) % source.count] * 0.5)
        }
    }

    func testSongHeaderGainOwnershipMatchesRuntimeOfflineAndWindowsAtBothRates() throws {
        for header in [0, 16, 64] {
            let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 256), volume: Float(header) / 64,
                baseSampleRate: 8_363, loopStart: 0, loopLength: 256, loopType: 1)
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                makePlaybackRow(index: 0, note: 49, instrument: 1), makePlaybackRow(index: 1),
                makePlaybackRow(index: 2, effectType: 12, effectParam: 32), makePlaybackRow(index: 3),
                makePlaybackRow(index: 4, instrument: 1), makePlaybackRow(index: 5),
                makePlaybackRow(index: 6, note: 49), makePlaybackRow(index: 7),
            ]], instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                initialTiming: .init(speed: 6, bpm: 125))
            for rate in [44_100.0, 48_000] {
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 8)
                let renderer = PlaybackSongOfflineRenderer(), offline = renderer.render(request)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let plan = try XCTUnwrap(runtime.plan), row = Int(rate * 0.12)
                XCTAssertEqual(plan, offline.plan)
                XCTAssertEqual(plan.pattern.events.map(\.gain), [Float(header) / 64, Float(header) / 64])
                XCTAssertEqual(plan.pattern.events.map(\.scheduledStartFrame), [0, 6 * row])
                XCTAssertEqual(plan.diagnostics.eventMappings.map(\.sampleIndex), [0, 0])
                XCTAssertEqual(plan.playbackStateEvents.map(\.scheduledFrame), [4 * row])
                for rows in [1, 2, 3] {
                    XCTAssertEqual(renderer.renderWindowed(request, windowRows: rows).block.interleavedPCM, offline.block.interleavedPCM)
                }
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
                while pcm.count < offline.block.frameCount {
                    pcm += renderRuntimePCM(core, frames: min(997, offline.block.frameCount - pcm.count))
                    applied += core.drainAppliedAdapterEventDiagnostics()
                }
                XCTAssertEqual(pcm, offline.block.interleavedPCM)
                XCTAssertEqual(applied.map(\.event.id), runtime.events.filter { $0.scheduledFrame < pcm.count }.map(\.id))
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 && $0.appliedFrame == UInt64($0.event.scheduledFrame) })
                for (index, gain) in [(1, Float(header) / 64), (3, 0.5), (5, Float(header) / 64), (7, Float(header) / 64)] {
                    XCTAssertTrue(pcm[(index * row)..<((index + 1) * row)].allSatisfy { $0 == 0.25 * gain })
                }
                XCTAssertEqual(pcm.map(abs).max(), header == 64 ? 0.25 : 0.125)
                XCTAssertEqual(core.snapshot().clippingSampleCount, 0)
                XCTAssertEqual(core.snapshot().overrangeSampleCount, 0)
            }
        }
    }

    func testNoteOnlyRoutingAppliesNewGenerationsAndSourceCursorsAtExactFrames() throws {
        let fixture = try referenceXMFixtureURL("generated/note-only-routing.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), config = MixerRenderConfig(sampleRate: rate)
            let mappings = plan.diagnostics.eventMappings.filter { $0.channelIndex == 0 }
            XCTAssertEqual(mappings.map(\.source.rowIndex), [0, 2, 3, 6, 8, 18, 24, 29])
            XCTAssertEqual(mappings.map(\.instrumentIndex), [1, 1, 1, 2, 2, 2, 2, 2])
            XCTAssertEqual(mappings.map(\.sampleIndex), [0, 0, 1, 0, 1, 1, 0, 0])
            XCTAssertEqual(mappings.map(\.mappedSampleIndex), [0, 0, 1, 0, 1, 1, 0, 0])
            let renderer = PlaybackSongOfflineRenderer()
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 48)
            let offline = renderer.render(request)
            XCTAssertEqual(offline.plan, plan)
            for rows in [1, 2, 3, 5, 7] {
                let windowed = renderer.renderWindowed(request, windowRows: rows).block.interleavedPCM
                XCTAssertLessThanOrEqual(zip(windowed, offline.block.interleavedPCM).map { abs($0 - $1) }.max() ?? 0, 1e-7)
            }
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var cursor = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            let boundaries = Set((plan.xmEnvelopeTimeline?.channelUpdates.map { $0.scheduledFrame + 1 } ?? []) + plan.pattern.events.compactMap(\.scheduledStartFrame).map { $0 + 1 } + [offline.block.frameCount]).sorted()
            for boundary in boundaries {
                while cursor < boundary {
                    let count = min(997, boundary - cursor)
                    assertFixturePCMEqual(renderRuntimePCM(core, frames: count), offline.block.interleavedPCM[(cursor * 2)..<((cursor + count) * 2)])
                    cursor += count
                    applied += core.drainAppliedAdapterEventDiagnostics()
                }
                if let update = plan.xmEnvelopeTimeline?.channelState(channelIndex: 0, atOrBefore: boundary - 1) {
                    XCTAssertEqual(core.channelSemanticStateForTesting(0), update)
                    if (27...28).contains(update.source.rowIndex) {
                        XCTAssertNil(update.sourceEventIndex)
                        XCTAssertEqual(core.snapshot().activeVoiceCount, 0)
                        XCTAssertEqual(update.cachedDefaultVolume, 40)
                        XCTAssertEqual(update.cachedDefaultPan, 128)
                    }
                    if update.source.rowIndex == 29 && update.tick == 0 {
                        XCTAssertEqual(update.state.volumeTick, 6)
                        XCTAssertEqual(update.state.volumeValue, 0.75)
                    }
                }
                for mapping in plan.diagnostics.eventMappings {
                    let event = plan.pattern.events[mapping.eventIndex]
                    guard event.scheduledStartFrame == boundary - 1 else { continue }
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.samplePosition, event.playbackStep, accuracy: 1e-8)
                    XCTAssertEqual(voice.channelTag, mapping.channelIndex)
                    XCTAssertEqual(voice.envelopeSemanticState, plan.xmEnvelopeTimeline?.updatesByEvent[mapping.eventIndex]?.first?.state)
                }
            }
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let triggers = applied.filter { if case .noteTrigger = $0.result { return true }; return false }
            XCTAssertEqual(triggers.count, 11)
            XCTAssertEqual(triggers.map(\.adapterCurrentEventIndexAfter), plan.diagnostics.eventMappings.map { Optional($0.eventIndex) })
            for trigger in triggers {
                guard case let .noteTrigger(result) = trigger.result else { return XCTFail("Missing trigger") }
                XCTAssertTrue(result.succeeded)
                XCTAssertNotNil(result.newVoiceIndex)
                XCTAssertEqual(trigger.appliedFrame, UInt64(trigger.event.scheduledFrame))
            }
            XCTAssertEqual(core.snapshot().clippingSampleCount, 0)
            XCTAssertEqual(core.snapshot().overrangeSampleCount, 0)
        }
    }

    func testEmptySlotRuntimeAppliesSilentStateWithoutCVoiceAndMatchesOfflineWindows() throws {
        let fixture = try referenceXMFixtureURL("generated/empty-slot-playback-state.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for rate in [44_100.0, 48_000] {
            let config = MixerRenderConfig(sampleRate: rate)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, rows: 24))
            XCTAssertEqual(offline.plan.xmEnvelopeTimeline?.channelUpdates, plan.xmEnvelopeTimeline?.channelUpdates)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var cursor = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            for update in plan.xmEnvelopeTimeline!.channelUpdates {
                while cursor <= update.scheduledFrame {
                    let count = min(997, update.scheduledFrame + 1 - cursor)
                    let pcm = renderRuntimePCM(core, frames: count)
                    let expected = offline.block.interleavedPCM[(cursor * 2)..<((cursor + count) * 2)]
                    XCTAssertLessThan(zip(pcm, expected).map { abs($0 - $1) }.max() ?? 0, 1e-7)
                    cursor += count
                    applied += core.drainAppliedAdapterEventDiagnostics()
                }
                XCTAssertEqual(core.channelSemanticStateForTesting(update.channelIndex), update)
                if update.channelIndex == 0 && [2, 4, 5].contains(update.source.rowIndex) {
                    XCTAssertEqual(core.snapshot().activeVoiceCount, 0)
                    XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                }
                if update.channelIndex == 1 && update.source.rowIndex == 4 {
                    XCTAssertNotEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)?.active, true)
                    XCTAssertEqual(update.instrumentIndex, 2) // Carried I01 does not replace the source owner.
                }
            }
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let stopped = applied.filter { $0.event.categories.contains("empty_route_source_stop") }
            XCTAssertEqual(stopped.map(\.event.scheduledFrame), plan.xmEmptyRoutes.filter { $0.stoppedEventIndex != nil }.map(\.scheduledFrame))
            XCTAssertEqual(applied.filter { $0.event.primaryCategory == "note_trigger" }.count, plan.pattern.events.count)
        }
    }

    func testOrdinaryMappedEmptyEDDispatchCutsOnlyOldGenerationAtItsExactFrame() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for delay in [0, 1, 3, 5, 6] {
            func cell(_ note: UInt8 = 0, _ instrument: UInt8 = 0, _ parameter: UInt8 = 0) -> PlaybackCell {
                .init(note: note, instrument: instrument, volumeColumn: 0, effectType: parameter == 0 ? 0 : 14, effectParam: parameter)
            }
            let first = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                pcm: (0..<32_768).map { Float(($0 % 128 - 64) * 192) / 32_768 },
                volume: 20.0 / 64, panning: 48, relativeNote: 0, finetune: 0, baseSampleRate: 8363)
            let next = PlaybackSample(instrumentIndex: 2, sampleIndex: 0, pcm: Array(repeating: -0.1875, count: 512),
                volume: 28.0 / 64, panning: 80, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
                loopStart: 0, loopLength: 512, loopType: 1)
            let cells = [cell(49, 1), cell(49, 2, UInt8(0xD0 | delay)), cell(), cell(61), cell()]
            let song = PlaybackSong(title: "Original exact empty runtime", orders: [.init(orderIndex: 0, patternIndex: 0)],
                patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map { .init(index: $0, cells: [$1]) })],
                instrumentsByIndex: [1: .init(index: 1, samples: [first], noteSampleMap: Array(repeating: 0, count: 96)),
                    2: .init(index: 2, samples: [next], noteSampleMap: (0..<96).map { $0 == 60 ? 0 : 2 })],
                restartOrderIndex: 0, endBehavior: .stopAtEnd, usesLinearFrequencyTable: linear,
                xmSampleSlotProvenanceByInstrument: [2: [.init(sampleIndex: 2, decodedPayloadLength: 0,
                    isCanonicalEmptySlotHeader: false, volume: 44, panning: 208, finetune: -17, relativeNote: -5)]])
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), frame = (6 + delay) * Int(rate / 50), later = 18 * Int(rate / 50)
            let config = MixerRenderConfig(sampleRate: rate), end = later + 2
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, frames: end))
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var cursor = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            for boundary in [frame - 1, frame, frame + 1, later, later + 1, end] {
                while cursor < boundary {
                    let count = min(997, boundary - cursor), pcm = renderRuntimePCM(core, frames: count)
                    XCTAssertLessThanOrEqual(zip(pcm, offline.block.interleavedPCM[(cursor * 2)..<((cursor + count) * 2)]).map { abs($0 - $1) }.max() ?? 0, 1e-7)
                    cursor += count; applied += core.drainAppliedAdapterEventDiagnostics()
                }
                if boundary <= frame {
                    XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)?.samplePosition,
                        Double(boundary) * plan.pattern.events[0].playbackStep)
                    XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)?.active, true)
                } else if boundary == frame + 1 && delay < 6 {
                    XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    XCTAssertEqual(core.snapshot().activeVoiceCount, 0)
                    XCTAssertEqual(core.channelSemanticStateForTesting(0)?.instrumentIndex, 2)
                    XCTAssertEqual(core.channelSemanticStateForTesting(0)?.sampleIndex, 2)
                    XCTAssertNil(core.channelSemanticStateForTesting(0)?.sourceEventIndex)
                }
                if boundary == later + 1 {
                    XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)?.samplePosition, plan.pattern.events[1].playbackStep)
                    XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)?.active, true)
                }
            }
            XCTAssertEqual(applied.map { $0.event.id }, runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end }.map(\.id))
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let cuts = applied.filter { $0.event.categories.contains("empty_route_source_stop") }
            XCTAssertEqual(cuts.map { $0.event.scheduledFrame }, delay < 6 ? [frame] : [])
            XCTAssertEqual(cuts.map { $0.event.activeEventIndex }, delay < 6 ? [0] : [])
            XCTAssertEqual(core.snapshot().renderedFrameCount, UInt64(end))
            XCTAssertEqual(applied.filter { $0.event.primaryCategory == "note_trigger" }.count, 2)
        } } }
    }

    func testAnOlderSilentSelectionCannotOverwriteItsSilentReplacement() throws {
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        let position = PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0)
        let old = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 1, sampleIndex: 1, sourceEventIndex: nil,
            source: position, tick: 0, scheduledFrame: 0, bpm: 125, speed: 6, state: .init(), selectionFrame: 0)
        let current = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 2, sampleIndex: 2, sourceEventIndex: nil,
            source: position, tick: 0, scheduledFrame: 2, bpm: 125, speed: 6, state: .init(volumeValue: 0.25), selectionFrame: 2)
        core.configureAdapterEventScheduleForTesting([(0, old), (2, current), (3, old)].enumerated().map { index, item in
            .init(id: index, source: position, channelIndex: 0, syntheticTick: 0, scheduledFrame: item.0,
                action: .channelSemanticUpdate(item.1), categories: ["silent_generation"])
        }, runtimeFrameOffset: 0)
        XCTAssertTrue(renderRuntimePCM(core, frames: 4).allSatisfy { $0 == 0 })
        XCTAssertEqual(core.snapshot().activeVoiceCount, 0)
        XCTAssertEqual(core.channelSemanticStateForTesting(0), current)
        let last = try XCTUnwrap(core.drainAppliedAdapterEventDiagnostics().last)
        guard case let .playbackStateChange(_, accepted) = last.result else { return XCTFail("expected semantic result") }
        XCTAssertFalse(accepted)
    }

    func testEmptySlotSemanticAndStopEventsRejectStaleGenerationsAndCannotReviveCompletedVoice() throws {
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        let mapping = makeSyntheticEventMapping()
        let event = SyntheticTrackerEvent(row: 0, sample: .init(monoPCM: [1, 1, 1]), playbackStep: 1)
        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(event, eventIndex: 0, mapping: mapping).succeeded)
        let state = MixerEnvelopeSemanticState(volumeTick: 8, panTick: 4, keyOn: false, fadeoutAccumulator: 16_384, volumeValue: 0.25)
        let silent = PlaybackXMChannelUpdate(channelIndex: 0, instrumentIndex: 1, sampleIndex: 1, sourceEventIndex: nil,
            source: mapping.source, tick: 0, scheduledFrame: 3, bpm: 125, speed: 6, state: state)
        let actions: [(Int, RuntimeCMixerAdapterEventAction)] = [
            (3, .envelopeSemanticUpdate(activeEventIndex: 0, state: state)),
            (3, .sourceStop(activeEventIndex: 0)), (3, .channelSemanticUpdate(silent)),
            (4, .noteTrigger(eventIndex: 1, event: event, mapping: makeSyntheticEventMapping(eventIndex: 1))),
            (5, .sourceStop(activeEventIndex: 0)), (5, .channelSemanticUpdate(silent)),
            (5, .envelopeSemanticUpdate(activeEventIndex: 0, state: state)),
        ]
        core.configureAdapterEventScheduleForTesting(actions.enumerated().map { index, action in
            .init(id: index, source: mapping.source, channelIndex: 0, syntheticTick: 0,
                scheduledFrame: action.0, action: action.1, categories: ["empty_state_safety"])
        }, runtimeFrameOffset: 0)
        _ = renderRuntimePCM(core, frames: 4)
        XCTAssertEqual(core.snapshot().activeVoiceCount, 0)
        XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
        XCTAssertEqual(core.channelSemanticStateForTesting(0), silent)
        _ = core.drainAppliedAdapterEventDiagnostics()
        _ = renderRuntimePCM(core, frames: 2)
        XCTAssertEqual(core.snapshot().activeVoiceCount, 1)
        XCTAssertTrue(try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)).active)
        let rejected = core.drainAppliedAdapterEventDiagnostics().filter { $0.plannedRuntimeFrame == 5 }
        XCTAssertEqual(rejected.count, 3)
        for item in rejected {
            guard case let .playbackStateChange(_, accepted) = item.result else { return XCTFail("expected state rejection") }
            XCTAssertFalse(accepted)
        }
    }

    func testInstrumentOnlyFixturePreservesGenerationsAtExactRuntimeFramesAndHeadroom() throws {
        let fixture = try referenceXMFixtureURL("generated/instrument-only-volume-semantics.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            XCTAssertEqual(plan.pattern.events.count, 4) // The final note-only row now retriggers.
            let config = MixerRenderConfig(sampleRate: rate)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 24)
            let offline = PlaybackSongOfflineRenderer().render(request).block.interleavedPCM
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var cursor = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            for reset in plan.playbackStateEvents {
                while cursor < reset.scheduledFrame {
                    let count = min(997, reset.scheduledFrame - cursor)
                    assertFixturePCMEqual(renderRuntimePCM(core, frames: count), offline[(cursor * 2)..<((cursor + count) * 2)])
                    cursor += count
                    applied += core.drainAppliedAdapterEventDiagnostics()
                }
                if cursor > reset.scheduledFrame { continue } // Another channel at this same frame.
                let before = core.adapterVoiceDiagnosticForTesting(eventIndex: reset.activeEventIndex)
                assertFixturePCMEqual(renderRuntimePCM(core, frames: 1), offline[(cursor * 2)..<(cursor * 2 + 2)])
                cursor += 1
                applied += core.drainAppliedAdapterEventDiagnostics()
                if reset.channelIndex == 0 {
                    let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: reset.activeEventIndex))
                    XCTAssertEqual(after.samplePosition, before!.samplePosition + before!.sampleStep, accuracy: 1e-8)
                    XCTAssertEqual(after.pingPongDirection, before?.pingPongDirection)
                    XCTAssertEqual(after.audibleOutputState?.start, before?.audibleOutputState?.current)
                    XCTAssertEqual(after.audibleOutputState?.durationFrames, Int(rate * 0.005))
                    XCTAssertTrue(after.keyOn)
                    XCTAssertEqual(after.fadeoutValue, 1)
                }
                if reset.scheduledFrame == Int(rate * 0.48) {
                    XCTAssertNotEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)?.active, true)
                }
            }
            while cursor < offline.count / 2 {
                let count = min(997, offline.count / 2 - cursor)
                assertFixturePCMEqual(renderRuntimePCM(core, frames: count), offline[(cursor * 2)..<((cursor + count) * 2)])
                cursor += count
                applied += core.drainAppliedAdapterEventDiagnostics()
            }
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let output = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [:]))
            output.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var pcm = [Float]()
            while pcm.count < offline.count {
                pcm += renderRuntimePCM(output, frames: min(997, (offline.count - pcm.count) / 2))
            }
            XCTAssertEqual(pcm.map(abs).max() ?? 0,
                (offline.map(abs).max() ?? 0) * Float(pow(10.0, -12.0 / 20.0)), accuracy: 1e-7)
            XCTAssertLessThan(pcm.map(abs).max() ?? 0, 1)
            XCTAssertEqual(output.snapshot().overrangeSampleCount, 0)
            XCTAssertEqual(output.snapshot().clippingSampleCount, 0)
        }
    }

    func testInstrumentOnlyStressKeepsFixedRuntimeHeadroomWithoutClipping() throws {
        let fixture = try referenceXMFixtureURL("generated/instrument-only-volume-semantics.xm")
        let source = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        let rows = try XCTUnwrap(source.patternsByIndex[0]).rows.map {
            PlaybackRow(index: $0.index, cells: Array(repeating: $0.cells[0], count: 12))
        }
        let song = PlaybackSong(title: "Instrument-only stress", orders: source.orders,
            patternsByIndex: [0: .init(index: 0, rows: rows)], instrumentsByIndex: source.instrumentsByIndex,
            restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: source.initialTiming, usesLinearFrequencyTable: true)
        let config = MixerRenderConfig(sampleRate: 48_000)
        let raw = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, rows: rows.count)).block.interleavedPCM
        let rawPeak = raw.map(abs).max() ?? 0
        XCTAssertGreaterThan(rawPeak, 1)
        let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [:]))
        core.configureAdapterEventScheduleForTesting(RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000).events, runtimeFrameOffset: 0)
        var peak: Float = 0, frames = 0
        while frames < raw.count / 2 {
            let count = min(997, raw.count / 2 - frames)
            peak = max(peak, renderRuntimePCM(core, frames: count).map(abs).max() ?? 0)
            frames += count
        }
        XCTAssertEqual(peak, rawPeak * Float(pow(10.0, -12.0 / 20.0)), accuracy: 1e-6)
        XCTAssertLessThan(peak, 1)
        XCTAssertEqual(core.snapshot().runtimeFixedHeadroomDB, -12)
        XCTAssertFalse(core.snapshot().runtimeAutoHeadroomEnabled)
        XCTAssertEqual(core.snapshot().clippingSampleCount, 0)
        XCTAssertEqual(core.snapshot().overrangeSampleCount, 0)
    }

    func testNonretriggeringAudibleResetUsesCurrentOutputAtExactRuntimeFrames() throws {
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 256), baseSampleRate: 100,
            loopStart: 0, loopLength: 256, loopType: 1)
        let envelope = PlaybackVolumeEnvelope(enabled: true,
            points: [.init(tick: 0, value: 64), .init(tick: 3, value: 16), .init(tick: 20, value: 16)],
            sustainPointIndex: nil, loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: 1, fadeout: 1024)
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
            makePlaybackRow(index: 0, note: 49, instrument: 1), makePlaybackRow(index: 1),
            makePlaybackRow(index: 2, note: 97), makePlaybackRow(index: 3, volumeColumn: 0x30, effectType: 8, effectParam: 224),
            makePlaybackRow(index: 4, effectType: 15, effectParam: 250), makePlaybackRow(index: 5, effectType: 15, effectParam: 3),
            makePlaybackRow(index: 6, note: 49, instrument: 1), makePlaybackRow(index: 7)]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: .init(speed: 6, bpm: 125))
        for rate in [44_100.0, 48_000] {
            for profile in MixerMixProfile.allCases {
                var plan = PlaybackSongSyntheticAdapter.adapt(song, orderIndex: 0, sampleRate: rate)
                let tick = Int(rate / 50), frames = [tick + tick / 2, tick * 18]
                let reset = MixerPlaybackReset(volumeEnvelope: true, panEnvelope: true, keyOn: true, fadeout: true)
                plan.playbackStateEvents = (frames + [plan.xmEnvelopeTimeline!.timing.frameFor(row: 6)]).map {
                    .init(activeEventIndex: 0, channelIndex: 0, scheduledFrame: $0, change: .reset(reset))
                }
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate, preparedPlan: plan)
                let targets = try XCTUnwrap(plan.xmAudibleTimeline?.updates)
                XCTAssertEqual(targets.filter(\.rebaseFromCurrent).map(\.scheduledFrame), frames)
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 2, mixProfile: profile)
                let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
                let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 8)
                let offline = renderer.render(request).block
                XCTAssertEqual(renderer.renderWindowed(request, windowRows: 1).block.interleavedPCM, offline.interleavedPCM)
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var cursor = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
                for frame in Set(targets.map(\.scheduledFrame)).sorted() {
                    while cursor < frame {
                        let count = min(997, frame - cursor)
                        XCTAssertEqual(renderRuntimePCM(core, frames: count), Array(offline.interleavedPCM[(cursor * 2)..<((cursor + count) * 2)]))
                        cursor += count
                        applied += core.drainAppliedAdapterEventDiagnostics()
                    }
                    let before = core.adapterVoiceDiagnosticForTesting(eventIndex: 0)
                    XCTAssertEqual(renderRuntimePCM(core, frames: 1), Array(offline.interleavedPCM[(frame * 2)..<(frame * 2 + 2)]))
                    cursor += 1
                    applied += core.drainAppliedAdapterEventDiagnostics()
                    if frames.contains(frame) {
                        let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                        XCTAssertEqual(after.audibleOutputState?.start, before?.audibleOutputState?.current)
                        XCTAssertEqual(after.audibleOutputState?.durationFrames, Int(rate * 0.005))
                        XCTAssertEqual(after.audibleOutputState?.positionFrame, 1)
                        XCTAssertEqual(after.samplePosition, before!.samplePosition + before!.sampleStep, accuracy: 1e-10)
                        XCTAssertEqual(after.pingPongDirection, before?.pingPongDirection)
                        XCTAssertTrue(after.keyOn)
                        XCTAssertEqual(after.fadeoutValue, 1)
                    }
                }
                let publications = applied.filter { if case .audibleTargetUpdate = $0.event.action { return true }; return false }
                XCTAssertEqual(publications.count, targets.count)
                XCTAssertTrue(publications.allSatisfy { $0.eventFrameDelta == 0 && $0.adapterChannelAssociationRetained })
            }
        }
    }

    func testPlainVoiceBirthAndFirstReleaseUseSharedRuntimeOutput() throws {
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 256), baseSampleRate: 100,
            loopStart: 0, loopLength: 256, loopType: 1)
        let envelope = PlaybackVolumeEnvelope(enabled: false, points: [], sustainPointIndex: nil,
            loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: 0, fadeout: 1024)
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
            makePlaybackRow(index: 0, note: 49, instrument: 1),
            makePlaybackRow(index: 1, volumeColumn: 0x30, effectType: 8, effectParam: 192),
            makePlaybackRow(index: 2, note: 97), makePlaybackRow(index: 3)]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 6, bpm: 125))
        for profile in MixerMixProfile.allCases {
            let config = MixerRenderConfig(sampleRate: 100, channelCount: 2, mixProfile: profile)
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, rows: 4))
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
            let targets = try XCTUnwrap(runtime.plan?.xmAudibleTimeline?.updates)
            XCTAssertEqual(targets.first?.scheduledFrame, 0)
            XCTAssertNil(targets.first?.activation)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 64,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            XCTAssertEqual(renderRuntimePCM(core, frames: offline.block.frameCount), offline.block.interleavedPCM)
            let applied = core.drainAppliedAdapterEventDiagnostics().filter {
                if case .audibleTargetUpdate = $0.event.action { return true }; return false
            }
            XCTAssertEqual(applied.count, targets.count)
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        }
    }

    func testXMEnvelopeFixtureAppliesSharedSemanticTargetsAtExactRuntimeFrames() throws {
        let fixture = try referenceXMFixtureURL("generated/envelope-release-fadeout-timing.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixture.path)
        let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixture.path)
        try assertXMEnvelopeRuntimeParity(song)
        try assertXMEnvelopeRuntimeParity(makePanningEnvelopeControl())
        try assertXMEnvelopeRuntimeParity(makePanningEnvelopeControl(volumeFlags: 3, positions: true))
        try assertXMEnvelopeRuntimeParity(makePanningEnvelopeControl(volumeFlags: 2, positions: true))
    }

    @MainActor
    func testVolumeEnvelopeQ8FixtureSharesExactRuntimeTargetsAndWindowState() throws {
        let fixture = try referenceXMFixtureURL("generated/volume-envelope-q8.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        try assertXMEnvelopeRuntimeParity(song)
    }

    func testPanQ8AndRaw64ShareExactCoreTargetsAndCanonicalFramesInBothModes() throws {
        for linear in [true, false] {
            try assertXMEnvelopeRuntimeParity(makePanningEnvelopeControl(volumeFlags: 2, positions: true,
                panPoints: [(0,13),(7,64),(20,17),(25,61)], linear: linear))
        }
    }

    func testLogicalPanSustainReleaseSharesExactCoreFramesTargetsAndPCM() throws {
        for linear in [true, false] {
            let song = makePanningEnvelopeControl(panPoints: [(0,32),(4,16),(8,48),(12,32)],
                linear: linear, sustainRelease: true)
            let plan = PlaybackSongSyntheticAdapter.adapt(song, orderIndex: 0, sampleRate: 48_000)
            let states = try XCTUnwrap(plan.xmEnvelopeTimeline?.updatesByEvent[0])
            XCTAssertEqual(states[6].state.panTick, 4)
            XCTAssertEqual(states[6].state.panValue, 4096.0 / 16384)
            XCTAssertEqual(states[7].state.panTick, 5)
            XCTAssertEqual(states[7].state.panValue, 6144.0 / 16384)
            XCTAssertEqual(states[7].scheduledFrame, 6720)
            try assertXMEnvelopeRuntimeParity(song)
        }
    }

    @MainActor
    func testColdVolumeEnvelopeSharesRuntimeTargetsAndWindowState() throws {
        let fixture = try referenceXMFixtureURL("generated/cold-volume-envelope-start.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        try assertXMEnvelopeRuntimeParity(song)
    }

    func testWarmVolumeResetSharesExactCoreFramesTargetsAndRetainedSource() throws {
        func control(linear: Bool, kind: Int, reset: Bool = true) -> PlaybackSong {
            func envelope(_ points: [(Int, Int)]) -> PlaybackVolumeEnvelope {
                .init(enabled: true, points: points.map { .init(tick: $0.0, value: $0.1) }, sustainPointIndex: nil,
                    loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: 1, fadeout: 0)
            }
            let next = envelope([(3, 48), (10, 16)])
            let old = kind == 2 ? next : envelope(kind == 0 ? [(0, 20), (12, 56), (24, 8)] : [(0, 64), (12, 16), (24, 56)])
            let instruments = Dictionary(uniqueKeysWithValues: [1, 2].map { index in
                let sample = PlaybackSample(instrumentIndex: index, sampleIndex: 0,
                    pcm: Array(repeating: index == 1 ? 0.25 : -0.5, count: 65536), volume: 1, panning: 128,
                    relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 65536, loopType: 1)
                return (index, PlaybackInstrument(index: index, samples: [sample], volumeEnvelope: index == 1 ? old : next,
                    noteSampleMap: Array(repeating: 0, count: 96)))
            })
            return .init(title: "Public warm reset core control", orders: [.init(orderIndex: 0, patternIndex: 0)],
                patternsByIndex: [0: .init(index: 0, rows: [makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: reset && kind != 2 ? 49 : 0, instrument: reset ? 2 : 0),
                    makePlaybackRow(index: 2)])], instrumentsByIndex: instruments, restartOrderIndex: 0,
                endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
        }
        for linear in [true, false] { for kind in 0..<3 {
            let song = control(linear: linear, kind: kind)
            try assertXMEnvelopeRuntimeParity(song) // Mono/stereo, both rates/profiles, exact C delivery and zero frame delta.
            guard kind == 2 else { continue }
            for rate in [44_100.0, 48_000] {
                let config = MixerRenderConfig(sampleRate: rate), frame = 6 * Int(rate / 50)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let plan = try XCTUnwrap(runtime.plan)
                XCTAssertEqual(plan.pattern.events.count, 1)
                XCTAssertEqual(runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }.count, 1)
                XCTAssertEqual(plan.diagnostics.eventMappings.map(\.instrumentIndex), [1])
                XCTAssertEqual(plan.diagnostics.eventMappings.map(\.sampleIndex), [0])
                XCTAssertEqual(plan.pattern.events[0].sample.monoPCM, song.instrumentsByIndex[1]?.samples[0].pcm)
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                let blank = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                blank.configureAdapterEventScheduleForTesting(RuntimeCMixerAdapterEventPlan.make(
                    song: control(linear: linear, kind: kind, reset: false), sampleRate: rate).events, runtimeFrameOffset: 0)
                var cursor = 0
                while cursor < frame {
                    let count = min(997, frame - cursor)
                    _ = renderRuntimePCM(core, frames: count); _ = renderRuntimePCM(blank, frames: count)
                    cursor += count
                }
                let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                _ = renderRuntimePCM(core, frames: 1); _ = renderRuntimePCM(blank, frames: 1)
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                let unchanged = try XCTUnwrap(blank.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertEqual(after.samplePosition, before.samplePosition + before.sampleStep)
                XCTAssertEqual(after.samplePosition, unchanged.samplePosition)
                XCTAssertEqual(after.sampleStep, before.sampleStep)
                XCTAssertEqual(after.sampleStep, unchanged.sampleStep)
                XCTAssertEqual(after.sourceOnsetElapsedFrames, unchanged.sourceOnsetElapsedFrames)
                XCTAssertEqual(after.channelTag, before.channelTag)
                XCTAssertEqual(core.snapshot().activeVoiceCount, 1)
                XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 1))
                XCTAssertEqual(after.envelopeSemanticState?.volumeValue, 0.75)
                XCTAssertEqual(after.audibleOutputState?.start, before.audibleOutputState?.current)
                XCTAssertEqual(after.audibleOutputState?.target, [0.75, 0.75, 0.75])
                XCTAssertEqual(after.audibleOutputState?.durationFrames, Int(rate * 0.005))
            }
        } }
    }

    @MainActor
    func testVolumeLxxLoopEndSharesExactCoreTargetsFramesAndSourceCursors() throws {
        let fixture = try referenceXMFixtureURL("generated/volume-lxx-loop-end.xm")
        let original = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for linear in [true, false] {
            let song = PlaybackSong(title: original.title, orders: original.orders, patternsByIndex: original.patternsByIndex,
                instrumentsByIndex: original.instrumentsByIndex, restartOrderIndex: 0, endBehavior: .stopAtEnd,
                initialTiming: original.initialTiming, usesLinearFrequencyTable: linear,
                xmSampleSlotProvenanceByInstrument: original.xmSampleSlotProvenanceByInstrument)
            try assertXMEnvelopeRuntimeParity(song)
            let blankPatterns = song.patternsByIndex.mapValues { pattern in
                PlaybackPattern(index: pattern.index, rows: pattern.rows.map { row in
                    PlaybackRow(index: row.index, cells: row.cells.map { cell in
                        cell.effectType == 21 ? PlaybackCell(note: cell.note, instrument: cell.instrument,
                            volumeColumn: cell.volumeColumn, effectType: 0, effectParam: 0) : cell
                    })
                })
            }
            let blank = PlaybackSong(title: song.title, orders: song.orders, patternsByIndex: blankPatterns,
                instrumentsByIndex: song.instrumentsByIndex, restartOrderIndex: 0, endBehavior: .stopAtEnd,
                initialTiming: song.initialTiming, usesLinearFrequencyTable: linear,
                xmSampleSlotProvenanceByInstrument: song.xmSampleSlotProvenanceByInstrument)
            for rate in [44_100.0, 48_000] {
                let config = MixerRenderConfig(sampleRate: rate)
                let policy = RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"])
                let actual = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024, outputPolicy: policy)
                let control = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024, outputPolicy: policy)
                let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                actual.configureAdapterEventScheduleForTesting(plan.events, runtimeFrameOffset: 0)
                control.configureAdapterEventScheduleForTesting(RuntimeCMixerAdapterEventPlan.make(song: blank, sampleRate: rate).events, runtimeFrameOffset: 0)
                var cursor = 0
                let ticks = Int(rate / 50)
                for (row, position) in [(1, 9), (2, 3), (3, 12), (5, 0), (7, 255), (8, 9), (9, 15), (10, 0), (12, 10), (13, 12)] {
                    let end = row * 6 * ticks + 1
                    while cursor < end {
                        let count = min(997, end - cursor)
                        _ = renderRuntimePCM(actual, frames: count); _ = renderRuntimePCM(control, frames: count)
                        cursor += count
                    }
                    for event in 0..<2 {
                        let a = try XCTUnwrap(actual.adapterVoiceDiagnosticForTesting(eventIndex: event))
                        let b = try XCTUnwrap(control.adapterVoiceDiagnosticForTesting(eventIndex: event))
                        XCTAssertTrue(a.active)
                        XCTAssertEqual(a.channelTag, event)
                        XCTAssertEqual(a.sampleStep, b.sampleStep)
                        XCTAssertEqual(a.samplePosition.rounded(.down), b.samplePosition.rounded(.down))
                        XCTAssertEqual(a.samplePosition - a.samplePosition.rounded(.down), b.samplePosition - b.samplePosition.rounded(.down))
                        XCTAssertEqual(a.sourceOnsetElapsedFrames, b.sourceOnsetElapsedFrames)
                        XCTAssertEqual(a.envelopeSemanticState?.volumeTick, position)
                    }
                    let empty = try XCTUnwrap(actual.channelSemanticStateForTesting(2))
                    XCTAssertNil(empty.sourceEventIndex)
                    XCTAssertEqual(empty.sampleIndex, 2)
                    XCTAssertEqual(empty.state.volumeTick, position)
                }
            }
        }
    }

    @MainActor
    func testVolumeColumnSlidesUseExactSharedFramesInRuntimeCoreAndPlaybackEngine() throws {
        let fixture = try referenceXMFixtureURL("generated/volume-column-slide-timing.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        try assertXMEnvelopeRuntimeParity(song)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let end = try XCTUnwrap(runtime.plannedSongEndFrame)
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: .init(sampleRate: rate), frames: end))
            let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: rate, channelCount: 2)
            harness.engine.load(song: song)
            harness.engine.play(from: nil)
            defer { harness.engine.stop() }
            var cursor = 0
            while cursor < end {
                let count = min(997, end - cursor)
                assertFixturePCMEqual(harness.audioEngine.renderForTesting(frameCount: count),
                    offline.block.interleavedPCM[(cursor * 2)..<((cursor + count) * 2)])
                cursor += count
            }
            let columns = runtime.events.filter { $0.categories.contains("volume_column_update") && $0.syntheticTick > 0 }
            XCTAssertFalse(columns.isEmpty)
            for planned in columns {
                let actual = try XCTUnwrap(harness.traceWriter.events.first { $0.plannedEventID == planned.id })
                XCTAssertEqual(actual.plannedEventFrame, planned.scheduledFrame)
                XCTAssertEqual(actual.eventAppliedFrame, UInt64(planned.scheduledFrame))
                XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
                guard case let .gainPanUpdate(_, gain, _) = planned.action else { return XCTFail("Missing column gain") }
                XCTAssertEqual(actual.gainAfter, gain)
            }
        }
    }

    func testVolumeColumnPanSlidesUseExactSharedRuntimeTargetsWithPanningEnvelope() throws {
        let fixture = try referenceXMFixtureURL("generated/volume-column-pan-slide-timing.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        try assertXMEnvelopeRuntimeParity(song)
        try assertXMEnvelopeRuntimeParity(makePanningEnvelopeControl(volumeFlags: 3, positions: true, panSlides: true))
    }

    func testVolumeColumnCxMappingUsesSharedRuntimeTargetsAndLxxAtBothRates() throws {
        try assertXMEnvelopeRuntimeParity(makePanningEnvelopeControl(volumeFlags: 3, columnPans: true))
    }

    private func assertXMEnvelopeRuntimeParity(_ song: PlaybackSong) throws {
        for (rate, channels, profile) in [(44_100.0, 1, MixerMixProfile.vtx), (48_000, 1, .vtx),
            (44_100, 2, .ft2), (48_000, 2, .ft2), (44_100, 2, .vtx), (48_000, 2, .vtx)] {
            let config = MixerRenderConfig(sampleRate: rate, channelCount: channels, mixProfile: profile)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            let states = try XCTUnwrap(plan.xmEnvelopeTimeline?.updates)
            let renderer = PlaybackSongOfflineRenderer()
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: song.patternsByIndex[0]!.rows.count)
            let offline = renderer.render(request)
            XCTAssertEqual(offline.plan, plan)
            for window in [1, 2, 3, 5] {
                let windowed = renderer.renderWindowed(request, windowRows: window).block.interleavedPCM
                // Existing source-cursor reconstruction may round the interpolated sample;
                // semantic state and runtime application frames below remain exact.
                let maximumError = zip(windowed, offline.block.interleavedPCM).map { abs($0 - $1) }.max() ?? 0
                XCTAssertLessThanOrEqual(maximumError, 0.0000001)
            }
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var diagnostics = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            var cursor = 0
            for frame in Set(states.map(\.scheduledFrame)).sorted() {
                while cursor <= frame {
                    let count = min(997, frame + 1 - cursor)
                    XCTAssertEqual(renderRuntimePCM(core, frames: count), Array(offline.block.interleavedPCM[(cursor * channels)..<((cursor + count) * channels)]))
                    cursor += count
                    diagnostics += core.drainAppliedAdapterEventDiagnostics()
                }
                for update in states where update.scheduledFrame == frame {
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: update.eventIndex))
                    XCTAssertEqual(voice.channelTag, update.channelIndex)
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.envelopeSemanticState, update.state)
                    XCTAssertEqual(voice.keyOn, update.state.keyOn)
                    XCTAssertEqual(voice.fadeoutValue, update.state.fadeoutValue)
                    XCTAssertEqual(voice.audibleOutputState, plan.xmAudibleTimeline?.state(
                        eventIndex: update.eventIndex, before: frame + 1, config: config))
                }
            }
            let outputApplied = diagnostics.filter {
                if case .audibleTargetUpdate = $0.event.action { return true }; return false
            }
            let targets = try XCTUnwrap(plan.xmAudibleTimeline?.updates)
            XCTAssertEqual(outputApplied.count, targets.count)
            for (actual, expected) in zip(outputApplied, targets) {
                XCTAssertEqual(actual.adapterActiveEventIndex, expected.eventIndex)
                XCTAssertEqual(actual.plannedRuntimeFrame, expected.scheduledFrame)
                XCTAssertEqual(actual.appliedFrame, UInt64(expected.scheduledFrame))
                XCTAssertEqual(actual.eventFrameDelta, 0)
                guard case let .playbackStateChange(_, accepted) = actual.result else { return XCTFail("Missing audible publication") }
                XCTAssertTrue(accepted)
            }
            let applied = diagnostics.filter {
                if case .envelopeSemanticUpdate = $0.event.action { return true }; return false
            }
            XCTAssertEqual(applied.count, states.count)
            for (actual, expected) in zip(applied, states) {
                XCTAssertEqual(actual.event.source, expected.source)
                XCTAssertEqual(actual.event.syntheticTick, expected.tick)
                XCTAssertEqual(actual.adapterActiveEventIndex, expected.eventIndex)
                XCTAssertEqual(actual.plannedRuntimeFrame, expected.scheduledFrame)
                XCTAssertEqual(actual.appliedFrame, UInt64(expected.scheduledFrame))
                XCTAssertEqual(actual.eventFrameDelta, 0)
                guard case let .playbackStateChange(_, accepted) = actual.result else { return XCTFail("Missing semantic application") }
                XCTAssertTrue(accepted)
            }
        }
    }

    private func makePanningEnvelopeControl(volumeFlags: UInt8 = 1, positions: Bool = false,
                                           panSlides: Bool = false, columnPans: Bool = false,
                                           panPoints: [(Int, Int)]? = nil, linear: Bool = true,
                                           sustainRelease: Bool = false) -> PlaybackSong {
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: Array(repeating: 0.25, count: 256),
            volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363, loopStart: 0, loopLength: 256, loopType: 1)
        let volume = PlaybackVolumeEnvelope(enabled: volumeFlags & 1 != 0, points: [.init(tick: 0, value: 64), .init(tick: 100, value: 64)],
            sustainPointIndex: volumeFlags & 2 == 0 ? nil : 1, loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: volumeFlags, fadeout: 0)
        let pan = PlaybackPanningEnvelope(enabled: true,
            points: (panPoints ?? [(0,32),(2,16),(6,48),(10,32)]).map { .init(tick: $0.0, value: $0.1) },
            sustainPointIndex: sustainRelease ? 1 : nil, loopStartPointIndex: sustainRelease ? nil : 1,
            loopEndPointIndex: sustainRelease ? nil : 2, typeFlags: sustainRelease ? 3 : 5)
        var commands: [Int: PlaybackCell] = [
            0: .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
            1: .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 8, effectParam: 224),
            2: .init(note: 0, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
            3: .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 15, effectParam: 250),
            4: .init(note: 97, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]
        if sustainRelease {
            commands = [0: commands[0]!, 1: .init(note: 97, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]
        }
        if positions {
            commands[2] = .init(note: 0, instrument: 1, volumeColumn: 0, effectType: 0x15, effectParam: 4)
            commands[4] = .init(note: 97, instrument: 0, volumeColumn: 0, effectType: 0x15, effectParam: 8)
            for (row, position): (Int, UInt8) in [(5, 0), (6, 8), (7, 16)] {
                commands[row] = .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x15, effectParam: position)
            }
        }
        if panSlides {
            commands[0] = .init(note: 49, instrument: 1, volumeColumn: 0xD1, effectType: 0, effectParam: 0)
            commands[1] = .init(note: 0, instrument: 0, volumeColumn: 0xE1, effectType: 0x15, effectParam: 8)
            commands[3] = .init(note: 0, instrument: 0, volumeColumn: 0xD0, effectType: 15, effectParam: 3)
            commands[5] = .init(note: 0, instrument: 0, volumeColumn: 0xE0, effectType: 0x15, effectParam: 0)
        }
        if columnPans {
            commands.removeAll()
            for row in 0..<16 {
                commands[row] = PlaybackCell(note: row == 0 ? 49 : 0, instrument: row == 0 ? 1 : 0,
                    volumeColumn: UInt8(0xC0 + row), effectType: row == 8 ? 0x15 : 0, effectParam: row == 8 ? 8 : 0)
            }
        }
        return PlaybackSong(title: "Public G06 control", orders: [.init(orderIndex: 0, patternIndex: 0)],
            patternsByIndex: [0: .init(index: 0, rows: (0..<(columnPans ? 16 : 8)).map { row in
                .init(index: row, cells: [commands[row] ?? .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)])
            })], instrumentsByIndex: [1: .init(index: 1, samples: [sample], volumeEnvelope: volume, panningEnvelope: pan, noteSampleMap: Array(repeating: 0, count: 96))],
            restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
    }

    func testXMEnvelopeSemanticUpdateRejectsStaleGenerationAndCompletedSource() throws {
        let mapping = makeSyntheticEventMapping()
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        let event = SyntheticTrackerEvent(row: 0, sample: .init(monoPCM: [1, 1, 1]), playbackStep: 1)
        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(event, eventIndex: 0, mapping: mapping).succeeded)
        let semantic = MixerEnvelopeSemanticState(volumeTick: 8, panTick: 4, keyOn: false, fadeoutAccumulator: 16_384, volumeValue: 0.25)
        func output(_ event: Int, reset: Bool = false) -> RuntimeCMixerAdapterEventAction {
            .audibleTargetUpdate(.init(eventIndex: event, channelIndex: 0, source: mapping.source,
                tick: 0, scheduledFrame: 0, bpm: 125, speed: 6, amplitude: 0.125, pan: 0,
                durationFrames: 2, intent: "test", rebaseFromCurrent: reset))
        }
        let actions: [(Int, RuntimeCMixerAdapterEventAction)] = [
            (3, .envelopeSemanticUpdate(activeEventIndex: 0, state: semantic)), (3, output(0)), (3, output(0, reset: true)),
            (4, .noteTrigger(eventIndex: 1, event: event, mapping: makeSyntheticEventMapping(eventIndex: 1))),
            (4, .envelopeSemanticUpdate(activeEventIndex: 0, state: semantic)), (4, output(0)), (4, output(0, reset: true)),
            (5, .envelopeSemanticUpdate(activeEventIndex: 1, state: semantic)), (5, output(1)), (5, output(1, reset: true))]
        core.configureAdapterEventScheduleForTesting(actions.enumerated().map { index, action in
            .init(id: index, source: mapping.source, channelIndex: 0, syntheticTick: 0,
                scheduledFrame: action.0, action: action.1, categories: ["xm_envelope_semantic_tick"])
        }, runtimeFrameOffset: 0)
        _ = renderRuntimePCM(core, frames: 6)
        let updates = core.drainAppliedAdapterEventDiagnostics().compactMap { diagnostic -> Bool? in
            guard case let .playbackStateChange(_, accepted) = diagnostic.result else { return nil }
            XCTAssertEqual(diagnostic.eventFrameDelta, 0)
            return accepted
        }
        XCTAssertEqual(updates, [false, false, false, false, false, false, true, true, true])
        XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)?.envelopeSemanticState, semantic)
    }

    func testExplicitTriggerDefaultsIgnoreEditorFocusAndApplyAtExactRuntimeFrames() throws {
        let full = makePlaybackSample(pcm: Array(repeating: 1, count: 256))
        let quiet = makePlaybackSample(sampleIndex: 1, pcm: Array(repeating: 1, count: 256), volume: 0.25)
        let second = makePlaybackSample(instrumentIndex: 2, pcm: Array(repeating: 1, count: 256), volume: 0.5)
        let instrument = PlaybackInstrument(index: 1, samples: [quiet, full],
            noteSampleMap: Array(repeating: 0, count: 48) + Array(repeating: 1, count: 48))
        var pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 6, channels: 1)
        pattern.rows[0][0] = .init(note: 0, instrument: 1, volumeColumn: 0, effectType: 12, effectParam: 0)
        pattern.rows[1][0] = .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
        pattern.rows[2][0] = .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 12, effectParam: 4)
        pattern.rows[3][0] = .init(note: 37, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
        pattern.rows[4][0] = .init(note: 49, instrument: 2, volumeColumn: 0, effectType: 0, effectParam: 0)
        var document = BlankTrackerDocument(title: "Explicit trigger defaults", songLength: 1, currentPosition: 0,
            restartPosition: 0, currentPatternIndex: 0, tempo: 250, speed: 1, orderTable: [0],
            selection: .init(selectedInstrument: 1, selectedSample: 1),
            instrumentPalette: [1: instrument, 2: .init(index: 2, samples: [second], noteSampleMap: Array(repeating: 0, count: 96))],
            patterns: [pattern])
        let song = EditablePlaybackSongBuilder.build(from: document)
        document.selection = .init(selectedInstrument: 1, selectedSample: 2)
        XCTAssertEqual(EditablePlaybackSongBuilder.build(from: document), song)
        let config = MixerRenderConfig(sampleRate: 48_000, channelCount: 1)
        let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 6)
        let renderer = PlaybackSongOfflineRenderer()
        let offline = renderer.render(request)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        XCTAssertEqual(runtime.plan, offline.plan)
        XCTAssertEqual(renderer.renderWindowed(request, windowRows: 1).block.interleavedPCM, offline.block.interleavedPCM)
        XCTAssertEqual(offline.diagnostics.eventMappings.map(\.instrumentIndex), [1, 1, 2])
        XCTAssertEqual(offline.diagnostics.eventMappings.map(\.sampleIndex), [1, 0, 0])
        XCTAssertEqual(offline.diagnostics.eventMappings.map(\.sampleVolumeRawEstimate), [16, 64, 32])
        XCTAssertEqual(offline.diagnostics.eventMappings.map(\.effectiveVolumeValue), [16, 64, 32])
        let triggers = runtime.events.filter { if case .noteTrigger = $0.action { return true }; return false }
        XCTAssertEqual(triggers.map(\.scheduledFrame), [480, 1440, 1920])
        XCTAssertEqual(triggers.map(\.activeEventIndex), [0, 1, 2])
        XCTAssertEqual(offline.plan.pattern.events.map(\.gain), [0.25, 1, 0.5])
        let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
        core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
        var frame = 0
        for boundary in [480, 481, 1440, 1441, 1920, 1921, 2880] {
            while frame < boundary {
                let count = min(997, boundary - frame)
                XCTAssertEqual(renderRuntimePCM(core, frames: count), Array(offline.block.interleavedPCM[frame..<(frame + count)]))
                frame += count
            }
            if let index = [481, 1441, 1921].firstIndex(of: boundary) {
                let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                XCTAssertTrue(voice.active)
                XCTAssertEqual(voice.gain, offline.plan.pattern.events[index].gain)
                XCTAssertEqual(voice.samplePosition, offline.plan.pattern.events[index].playbackStep)
            }
        }
        XCTAssertTrue(offline.block.interleavedPCM[..<480].allSatisfy { $0 == 0 })
        XCTAssertEqual(offline.block.interleavedPCM[480], 0)
        XCTAssertGreaterThan(offline.block.interleavedPCM[481], 0)
        let applied = core.drainAppliedAdapterEventDiagnostics().filter { if case .noteTrigger = $0.result { return true }; return false }
        XCTAssertEqual(applied.count, 3)
        for (actual, planned) in zip(applied, triggers) {
            XCTAssertEqual(actual.plannedRuntimeFrame, planned.scheduledFrame)
            XCTAssertEqual(actual.appliedFrame, UInt64(planned.scheduledFrame))
            XCTAssertEqual(actual.eventFrameDelta, 0)
            guard case let .noteTrigger(result) = actual.result else { return XCTFail("Missing trigger application") }
            XCTAssertTrue(result.succeeded)
            XCTAssertNotNil(result.newVoiceIndex)
        }
    }

    func testNonretriggeringResetPlanMatchesBoundedWindowedAndRuntimeAtExactFrames() throws {
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        let song = makePlaybackSong(orderPatternIndices: [0],
            patternRowsByIndex: [0: (0..<40).map { makePlaybackRow(index: $0, note: $0 == 0 ? 49 : 0, instrument: $0 == 0 ? 1 : 0) }],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 1, bpm: 250))
        let baseline = PlaybackSongSyntheticAdapter.adapt(song, orderIndex: 0, sampleRate: 100)
        let event = SyntheticTrackerEvent(row: 0, scheduledStartFrame: 0, sample: .init(monoPCM: (0..<8).map { Float($0) / 8 }),
            playbackStep: 0.75, loop: .init(mode: .pingPong, startFrame: 1, endFrame: 5),
            volumeEnvelope: .init(points: [.init(positionFrame: 0, value: 0.25), .init(positionFrame: 4, value: 0.75)], sustainFrame: 4),
            panEnvelope: .init(points: [.init(positionFrame: 0, value: 0), .init(positionFrame: 3, value: 0)], sustainFrame: 3),
            keyOffFrame: 2, fadeoutFrameDecrement: 0.0625)
        let reset = MixerPlaybackReset(volumeEnvelope: true, panEnvelope: true, keyOn: true, fadeout: true)
        var plan = PlaybackSongSyntheticPlan(timingConfig: baseline.timingConfig, pattern: .init(rowCount: 40, events: [event]), diagnostics: baseline.diagnostics)
        plan.playbackStateEvents = [
            .init(activeEventIndex: 0, channelIndex: 0, scheduledFrame: 7, change: .reset(reset)),
            .init(activeEventIndex: 0, channelIndex: 0, scheduledFrame: 13, change: .keyOff(fadeoutDecrement: 0.0625)),
            .init(activeEventIndex: 0, channelIndex: 0, scheduledFrame: 31, change: .reset(reset))]
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100, preparedPlan: plan)
        XCTAssertEqual(runtime.events.map(\.scheduledFrame), [0, 7, 13, 31])
        XCTAssertEqual(runtime.events.map(\.activeEventIndex), [0, 0, 0, 0])
        XCTAssertEqual(runtime.events.map(\.channelIndex), [0, 0, 0, 0])
        let config = MixerRenderConfig(sampleRate: 100, channelCount: 1)
        let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
        let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: 40)
        let bounded = renderer.render(request).block.interleavedPCM
        XCTAssertEqual(renderer.renderWindowed(request, windowRows: 7).block.interleavedPCM, bounded)
        let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 64,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
        core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
        let direct = CSoftwareMixer(config: config)
        _ = SyntheticPatternScheduler(config: plan.timingConfig).schedule(plan.pattern, on: direct)
        PlaybackSongOfflineRenderer.schedulePlaybackStateEvents(plan, voiceIndexByEventIndex: [0: 0], on: direct)
        var frame = 0
        for count in [2, 4, 1, 1, 5, 1, 2, 13, 3, 8] {
            let pcm = renderRuntimePCM(core, frames: count)
            XCTAssertEqual(pcm, Array(bounded[frame..<(frame + count)]))
            XCTAssertEqual(pcm, direct.render(frames: count).interleavedPCM)
            frame += count
            let actual = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
            let expected = try XCTUnwrap(direct.voiceDiagnostic(forVoiceAt: 0))
            XCTAssertEqual(actual.samplePosition, expected.samplePosition)
            XCTAssertEqual(actual.sampleStep, expected.sampleStep)
            XCTAssertEqual(actual.pingPongDirection, expected.pingPongDirection)
            XCTAssertEqual(actual.volumeEnvelopePositionFrame, expected.volumeEnvelopePositionFrame)
            XCTAssertEqual(actual.panEnvelopePositionFrame, expected.panEnvelopePositionFrame)
            XCTAssertEqual(actual.keyOn, expected.keyOn)
            XCTAssertEqual(actual.fadeoutValue, expected.fadeoutValue)
            XCTAssertEqual(actual.active, expected.active)
            if frame == 7 { XCTAssertEqual(actual.samplePosition, 4.75); XCTAssertFalse(actual.keyOn) }
            if frame == 8 { XCTAssertEqual(actual.samplePosition, 4); XCTAssertTrue(actual.keyOn); XCTAssertEqual(actual.fadeoutValue, 1) }
        }
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.count, 4)
        for (index, item) in applied.enumerated() {
            XCTAssertEqual(item.plannedRuntimeFrame, runtime.events[index].scheduledFrame)
            XCTAssertEqual(item.appliedFrame, UInt64(runtime.events[index].scheduledFrame))
            XCTAssertEqual(item.eventFrameDelta, 0)
            if index > 0 {
                guard case let .playbackStateChange(voice, accepted) = item.result else { return XCTFail("Missing state transition") }
                XCTAssertEqual(accepted, index < 3)
                XCTAssertEqual(voice, index < 3 ? 0 : nil)
                XCTAssertTrue(item.adapterChannelAssociationRetained)
            }
        }
    }

    func testNonretriggeringResetUsesCurrentRowTickAfterDelayedTriggerBeforeSameFrameLxx() throws {
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        let envelope = PlaybackVolumeEnvelope(enabled: true, points: [.init(tick: 0, value: 16), .init(tick: 4, value: 48)],
            sustainPointIndex: nil, loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: 1, fadeout: 0)
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
            makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xD2),
            makePlaybackRow(index: 1, effectType: 0x15, effectParam: 1), makePlaybackRow(index: 2)]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: .init(speed: 3, bpm: 125))
        var plan = PlaybackSongSyntheticAdapter.adapt(song, orderIndex: 0, sampleRate: 100)
        plan.playbackStateEvents = [.init(activeEventIndex: 0, channelIndex: 0, scheduledFrame: 6,
            change: .reset(.init(volumeEnvelope: true, keyOn: true, fadeout: true)))]
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100, preparedPlan: plan)
        let reset = try XCTUnwrap(runtime.events.first { if case .envelopeSemanticUpdate = $0.action { return $0.scheduledFrame == 6 }; return false })
        XCTAssertEqual(reset.source.rowIndex, 1)
        XCTAssertEqual(reset.syntheticTick, 0)
        XCTAssertEqual(runtime.events.filter { $0.scheduledFrame == 6 }.map(\.primaryCategory), ["lxx_set_envelope_position", "xm_envelope_semantic_tick", "xm_audible_output_target"])
        let config = MixerRenderConfig(sampleRate: 100, channelCount: 1)
        let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
        let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: 18)
        let expected = renderer.render(request).block.interleavedPCM
        XCTAssertEqual(renderer.renderWindowed(request, windowRows: 1).block.interleavedPCM, expected)
        let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 32,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
        core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
        XCTAssertEqual(renderRuntimePCM(core, frames: 18), expected)
        XCTAssertTrue(core.drainAppliedAdapterEventDiagnostics().allSatisfy { $0.eventFrameDelta == 0 })
    }

    func testNonretriggeringResetRejectsStaleGenerationAroundReplacement() throws {
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        let reset = MixerPlaybackReset(volumeEnvelope: true, panEnvelope: true, keyOn: true, fadeout: true)
        let old = SyntheticTrackerEvent(row: 0, sample: .init(monoPCM: Array(repeating: 1, count: 64)), playbackStep: 0.75)
        let mapping = makeSyntheticEventMapping()
        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(old, eventIndex: 0, mapping: mapping).succeeded)
        let replacement = SyntheticTrackerEvent(row: 1, scheduledStartFrame: 4, sample: old.sample, playbackStep: 0.25,
            keyOffFrame: 8, fadeoutFrameDecrement: 0.125)
        let replacementMapping = makeSyntheticEventMapping(eventIndex: 1)
        let actions: [(Int, RuntimeCMixerAdapterEventAction)] = [
            (4, .noteTrigger(eventIndex: 1, event: replacement, mapping: replacementMapping)),
            (4, .playbackStateChange(activeEventIndex: 0, change: .reset(reset))),
            (5, .playbackStateChange(activeEventIndex: 0, change: .keyOff(fadeoutDecrement: 1))),
            (6, .playbackStateChange(activeEventIndex: 1, change: .reset(reset)))]
        core.configureAdapterEventScheduleForTesting(actions.enumerated().map { index, pair in
            RuntimeCMixerAdapterEvent(id: index, source: mapping.source, channelIndex: 0, syntheticTick: 0,
                scheduledFrame: pair.0, action: pair.1, categories: ["reset_test"])
        }, runtimeFrameOffset: 0)
        _ = renderRuntimePCM(core, frames: 8)
        let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1))
        XCTAssertEqual(voice.samplePosition, 1)
        XCTAssertEqual(voice.sampleStep, 0.25)
        XCTAssertTrue(voice.keyOn)
        XCTAssertEqual(voice.fadeoutValue, 1)
        _ = renderRuntimePCM(core, frames: 1)
        XCTAssertFalse(try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)).keyOn)
        XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)?.fadeoutValue, 0.875)
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.count, 4)
        for (index, item) in applied.enumerated() {
            XCTAssertEqual(item.eventFrameDelta, 0)
            if index > 0 {
                guard case let .playbackStateChange(_, accepted) = item.result else { return XCTFail("Missing state transition") }
                XCTAssertEqual(accepted, index == 3)
                XCTAssertEqual(item.adapterCurrentEventIndexAfter, 1)
            }
        }
    }

    func testHeldGainPublicationRejectsRetiredGenerationAfterReplacement() throws {
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 100, channelCount: 1), maximumRenderFrames: 64)
        let old = SyntheticTrackerEvent(row: 0, sample: .init(monoPCM: Array(repeating: 1, count: 64)), gain: 1)
        let mapping = makeSyntheticEventMapping()
        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(old, eventIndex: 0, mapping: mapping).succeeded)
        let replacement = SyntheticTrackerEvent(row: 1, scheduledStartFrame: 4, sample: old.sample, gain: 0.5)
        let actions: [(Int, RuntimeCMixerAdapterEventAction)] = [
            (2, .gainPanUpdate(activeEventIndex: 0, gain: 0.25, pan: nil)),
            (4, .noteTrigger(eventIndex: 1, event: replacement, mapping: makeSyntheticEventMapping(eventIndex: 1))),
            (5, .gainPanUpdate(activeEventIndex: 1, gain: 0.125, pan: nil)),
            (6, .gainPanUpdate(activeEventIndex: 0, gain: 0, pan: nil))]
        core.configureAdapterEventScheduleForTesting(actions.enumerated().map { index, pair in
            RuntimeCMixerAdapterEvent(id: index, source: mapping.source, channelIndex: 0, syntheticTick: 0,
                scheduledFrame: pair.0, action: pair.1, categories: ["gxx_generation_test"])
        }, runtimeFrameOffset: 0)
        _ = renderRuntimePCM(core, frames: 8)
        XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
        XCTAssertEqual(try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1)).gain, 0.125)
        let applied = core.drainAppliedAdapterEventDiagnostics()
        XCTAssertEqual(applied.count, 4)
        XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        for index in [0, 2, 3] {
            guard case let .gainPanUpdate(result) = applied[index].result else { return XCTFail("Missing gain publication") }
            XCTAssertEqual(result.disposition, index == 3 ? "update_deferred_no_active_voice" : "update_applied")
        }
    }

    func testZeroStepPlannedHoldResumeMatchesOfflineAtExactFrames() throws {
        for mode in [MixerSampleLoopMode.none, .forward, .pingPong] {
            let config = MixerRenderConfig(sampleRate: 48_000, channelCount: 1)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 64,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            let sample = MixerSampleBuffer(monoPCM: (0..<8).map { Float($0) / 8 })
            let loop = MixerSampleLoop(mode: mode, startFrame: 1, endFrame: 5)
            let event = SyntheticTrackerEvent(row: 0, sample: sample, playbackStep: 0.75, loop: loop)
            XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(event, eventIndex: 0, mapping: makeSyntheticEventMapping()).succeeded)
            let offline = CSoftwareMixer(config: config)
            let voice = offline.addVoice(sample: sample, playbackStep: 0.75, loop: loop, sourceOnsetElapsedFrames: 0)
            let updates = [(7, 0.0), (23, 0.25)]
            core.configureAdapterEventScheduleForTesting(updates.enumerated().map { index, update in
                RuntimeCMixerAdapterEvent(id: index, source: PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0),
                    channelIndex: 0, syntheticTick: index + 1, scheduledFrame: update.0,
                    action: .stepUpdate(activeEventIndex: 0, playbackStep: update.1), categories: ["step_update"])
            }, runtimeFrameOffset: 0)
            for (frame, step) in updates {
                XCTAssertTrue(offline.scheduleVoicePlaybackStepUpdate(voiceIndex: voice, scheduledFrame: frame, playbackStep: step).wasAccepted)
            }
            let frozenPosition = mode == .none ? 5.25 : (mode == .forward ? 1.25 : 4.75)
            for (index, count) in [3, 6, 12, 3, 3].enumerated() {
                XCTAssertEqual(renderRuntimePCM(core, frames: count), offline.render(frames: count).interleavedPCM)
                let runtimeVoice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                let offlineVoice = try XCTUnwrap(offline.voiceDiagnostic(forVoiceAt: voice))
                XCTAssertEqual(runtimeVoice.samplePosition, offlineVoice.samplePosition)
                XCTAssertEqual(runtimeVoice.sampleStep, offlineVoice.sampleStep)
                XCTAssertTrue(runtimeVoice.active)
                if index == 0 { XCTAssertEqual(runtimeVoice.samplePosition, 2.25) }
                if index == 1 || index == 2 {
                    XCTAssertEqual(runtimeVoice.samplePosition, frozenPosition)
                    XCTAssertEqual(runtimeVoice.sampleStep, 0)
                }
                if index == 3 {
                    XCTAssertEqual(runtimeVoice.samplePosition, frozenPosition + (mode == .pingPong ? -0.25 : 0.25))
                }
            }
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertEqual(applied.count, 2)
            for (index, diagnostic) in applied.enumerated() {
                XCTAssertEqual(diagnostic.plannedRuntimeFrame, updates[index].0)
                XCTAssertEqual(diagnostic.appliedFrame, UInt64(updates[index].0))
                XCTAssertEqual(diagnostic.eventFrameDelta, 0)
                XCTAssertEqual(diagnostic.eventApplicationTiming, "exact_frame")
                XCTAssertEqual(diagnostic.inCallbackOffset, index == 0 ? 4 : 2)
                guard case let .stepUpdate(result) = diagnostic.result else { return XCTFail("Missing explicit step update") }
                XCTAssertTrue(result.stepApplied)
                XCTAssertEqual(result.targetVoiceIndex, voice)
                XCTAssertEqual(result.sampleStepBefore, index == 0 ? 0.75 : 0)
                XCTAssertEqual(result.sampleStepAfter, updates[index].1)
                let trace = RuntimeCMixerTraceEvent(runtimeAction: result.traceAction, runtimeAudioBackend: "c_mixer",
                    sampleStepBefore: result.sampleStepBefore, sampleStepAfter: result.sampleStepAfter,
                    sampleStepRequested: result.sampleStepRequested)
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: RuntimeCMixerTraceJSONLFormatter.line(for: trace)) as? [String: Any])
                XCTAssertEqual(object["sampleStepAfter"] as? Double, updates[index].1)
                XCTAssertEqual(object["sampleStepRequested"] as? Double, updates[index].1)
            }
        }
    }

    func testZeroStepRuntimeHoldResumeCrossesEpsilonAndRejectsInvalidValues() throws {
        let core = RuntimeCMixerRenderCore(config: MixerRenderConfig(sampleRate: 48_000, channelCount: 1), maximumRenderFrames: 16)
        let tiny = RuntimeCMixerRenderCore.updateEpsilon / 2
        let event = SyntheticTrackerEvent(row: 0, sample: MixerSampleBuffer(monoPCM: [0, 0.5, 1]), playbackStep: tiny)
        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(event, eventIndex: 0, mapping: makeSyntheticEventMapping()).succeeded)
        _ = renderRuntimePCM(core, frames: 1)
        for step in [0.0, tiny, -0.0, tiny] {
            let result = core.applyAdapterStepUpdateWithDiagnostics(channel: 0, activeEventIndex: 0, playbackStep: step)
            XCTAssertTrue(result.stepApplied)
            XCTAssertFalse(result.epsilonSuppressedStep)
            let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)).samplePosition
            _ = renderRuntimePCM(core, frames: 1)
            let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
            XCTAssertEqual(after.sampleStep, step)
            XCTAssertEqual(after.samplePosition, before + step)
        }
        for step in [Double.nan, .infinity, -.infinity, -0.25, Double(UInt32.max) + 1] {
            let result = core.applyAdapterStepUpdateWithDiagnostics(channel: 0, activeEventIndex: 0, playbackStep: step)
            XCTAssertFalse(result.stepApplied)
            XCTAssertEqual(result.succeeded, false)
            XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)?.sampleStep, tiny)
        }
        // A gain-only event carries no step update, including while the voice is held.
        XCTAssertTrue(core.applyAdapterStepUpdateWithDiagnostics(channel: 0, activeEventIndex: 0, playbackStep: 0).stepApplied)
        _ = renderRuntimePCM(core, frames: 1)
        let held = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)).samplePosition
        XCTAssertTrue(core.applyAdapterGainPanUpdateWithDiagnostics(channel: 0, activeEventIndex: 0, gain: 0.5, pan: nil).gainPanApplied)
        _ = renderRuntimePCM(core, frames: 4)
        XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)?.samplePosition, held)
        XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 0)?.sampleStep, 0)
    }

    func testRuntimeCMixerAdapterEventPlanReportsLxxEnvelopePositionMetadata() throws {
        let envelope = makePlaybackVolumeEnvelope(points: [
            PlaybackEnvelopePoint(tick: 0, value: 64),
            PlaybackEnvelopePoint(tick: 1, value: 32),
            PlaybackEnvelopePoint(tick: 2, value: 0),
        ])
        let sample = makePlaybackSample(
            pcm: [1],
            baseSampleRate: 100,
            loopStart: 0,
            loopLength: 1,
            loopType: 1
        )
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x15, effectParam: 0x02),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let sameFrameEvents = plan.events.filter { $0.scheduledFrame == 0 }
        let lxx = try XCTUnwrap(sameFrameEvents.first { $0.categories.contains("lxx_set_envelope_position") })

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("lxx_set_envelope_position"))
        XCTAssertEqual(sameFrameEvents.map(\.primaryCategory), ["note_trigger", "lxx_set_envelope_position", "xm_envelope_semantic_tick", "xm_audible_output_target"])
        XCTAssertEqual(lxx.effectType, 0x15)
        XCTAssertEqual(lxx.effectParam, 0x02)
        if case let .envelopePositionUpdate(activeEventIndex, positionFrame) = lxx.action {
            XCTAssertEqual(activeEventIndex, 0)
            XCTAssertEqual(positionFrame, 2)
        } else {
            XCTFail("Expected Lxx runtime event to bridge as envelope-position update")
        }
    }

    func testRuntimeCMixerAdapterEventPlanReportsE5xSetFinetuneMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0x5F),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))]
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first { $0.categories.contains("note_trigger") })
        let adaptedPlan = try XCTUnwrap(plan.plan)
        let mapping = try XCTUnwrap(adaptedPlan.diagnostics.eventMappings.first)
        let diagnostic = try XCTUnwrap(adaptedPlan.diagnostics.setFinetuneEffects.first)

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("e5x_set_finetune"))
        XCTAssertTrue(noteTrigger.categories.contains("e5x_set_finetune"))
        XCTAssertEqual(noteTrigger.effectType, 0x0E)
        XCTAssertEqual(noteTrigger.effectParam, 0x5F)
        XCTAssertEqual(mapping.effectType, 0x0E)
        XCTAssertEqual(mapping.effectParam, 0x5F)
        XCTAssertEqual(mapping.effectiveFinetune, 112)
        XCTAssertEqual(diagnostic.status, .applied)
    }

    func testRuntimeCMixerAdapterEventPlanReportsKxxKeyOffMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1),
                makePlaybackRow(index: 1, effectType: 0x14, effectParam: 0x01),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first { $0.categories.contains("note_trigger") })
        let keyOff = try XCTUnwrap(try XCTUnwrap(plan.plan).diagnostics.keyOffEvents.first)

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("key_off"))
        XCTAssertTrue(plan.categories.contains("kxx_key_off"))
        XCTAssertTrue(noteTrigger.categories.contains("key_off"))
        XCTAssertTrue(noteTrigger.categories.contains("kxx_key_off"))
        XCTAssertEqual(noteTrigger.effectType, 0x14)
        XCTAssertEqual(noteTrigger.effectParam, 0x01)
        XCTAssertEqual(keyOff.effectType, 0x14)
        XCTAssertEqual(keyOff.scheduledFrame, 5)
    }

    func testRuntimeCMixerAdapterEventPlanReportsSampleOffset900MemoryMetadata() throws {
        let sample = makeRampPlaybackSample(frameCount: 300)
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x09, effectParam: 0x01),
                makePlaybackRow(index: 1, note: 49, instrument: 1, effectType: 0x09, effectParam: 0x00),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let memoryTrigger = try XCTUnwrap(plan.events.first {
            $0.categories.contains("note_trigger") &&
                $0.categories.contains("900_sample_offset_memory_applied")
        })

        XCTAssertTrue(plan.categories.contains("effect_memory_reused"))
        XCTAssertTrue(memoryTrigger.categories.contains("sample_offset"))
        XCTAssertTrue(memoryTrigger.categories.contains("effect_memory_reused"))
        XCTAssertEqual(memoryTrigger.effectType, 0x09)
        XCTAssertEqual(memoryTrigger.effectParam, 0x00)
    }

    func testRuntimeCMixerAdapterEventPlanReportsPortamentoSlideMemoryMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1),
                makePlaybackRow(index: 1, effectType: 0x01, effectParam: 0x20),
                makePlaybackRow(index: 2, effectType: 0x01, effectParam: 0x00),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let memoryUpdates = plan.events.filter {
            $0.categories.contains("step_update") &&
                $0.categories.contains("portamento_1xx_memory_reused")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("portamento_1xx_memory_reused"))
        XCTAssertTrue(plan.categories.contains("effect_memory_reused"))
        XCTAssertEqual(memoryUpdates.count, 3)
        XCTAssertTrue(memoryUpdates.allSatisfy { $0.categories.contains("portamento_update") })
        XCTAssertTrue(memoryUpdates.allSatisfy { $0.effectType == 0x01 })
        XCTAssertTrue(memoryUpdates.allSatisfy { $0.effectParam == 0x00 })
    }

    func testRuntimeCMixerAdapterEventPlanReportsE1xMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0x1F),
                makePlaybackRow(index: 1, effectType: 0x0E, effectParam: 0x11),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first { $0.categories.contains("note_trigger") })
        let update = try XCTUnwrap(plan.events.first { $0.categories.contains("e1x_fine_portamento_up") && $0.categories.contains("step_update") })

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("e1x_fine_portamento_up"))
        XCTAssertTrue(noteTrigger.categories.contains("e1x_fine_portamento_up"))
        XCTAssertEqual(noteTrigger.effectType, 0x0E)
        XCTAssertEqual(noteTrigger.effectParam, 0x1F)
        XCTAssertEqual(update.effectType, 0x0E)
        XCTAssertEqual(update.effectParam, 0x11)
        XCTAssertEqual(update.scheduledFrame, 4)
    }

    func testRuntimeCMixerAdapterEventPlanReportsE2xMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0x2F),
                makePlaybackRow(index: 1, effectType: 0x0E, effectParam: 0x21),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first { $0.categories.contains("note_trigger") })
        let update = try XCTUnwrap(plan.events.first { $0.categories.contains("e2x_fine_portamento_down") && $0.categories.contains("step_update") })

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("e2x_fine_portamento_down"))
        XCTAssertTrue(noteTrigger.categories.contains("e2x_fine_portamento_down"))
        XCTAssertEqual(noteTrigger.effectType, 0x0E)
        XCTAssertEqual(noteTrigger.effectParam, 0x2F)
        XCTAssertEqual(update.effectType, 0x0E)
        XCTAssertEqual(update.effectParam, 0x21)
        XCTAssertEqual(update.scheduledFrame, 4)
    }

    func testRuntimeCMixerAdapterEventPlanReportsXxyMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x21, effectParam: 0x1F),
                makePlaybackRow(index: 1, effectType: 0x21, effectParam: 0x21),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first { $0.categories.contains("note_trigger") })
        let update = try XCTUnwrap(plan.events.first { $0.categories.contains("x2x_extra_fine_portamento_down") && $0.categories.contains("step_update") })

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("xxy_extra_fine_portamento"))
        XCTAssertTrue(plan.categories.contains("x1x_extra_fine_portamento_up"))
        XCTAssertTrue(plan.categories.contains("x2x_extra_fine_portamento_down"))
        XCTAssertTrue(noteTrigger.categories.contains("xxy_extra_fine_portamento"))
        XCTAssertTrue(noteTrigger.categories.contains("x1x_extra_fine_portamento_up"))
        XCTAssertEqual(noteTrigger.effectType, 0x21)
        XCTAssertEqual(noteTrigger.effectParam, 0x1F)
        XCTAssertEqual(update.effectType, 0x21)
        XCTAssertEqual(update.effectParam, 0x21)
        XCTAssertEqual(update.scheduledFrame, 4)
    }

    func testRuntimeCMixerAdapterEventPlanReportsFineVolumeSlideMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30, effectType: 0x0E, effectParam: 0xAF),
                makePlaybackRow(index: 1, effectType: 0x0E, effectParam: 0xA1),
                makePlaybackRow(index: 2, effectType: 0x0E, effectParam: 0xB1),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first { $0.categories.contains("note_trigger") })
        let eaxUpdate = try XCTUnwrap(plan.events.first { $0.categories.contains("eax_fine_volume_slide_up") && $0.categories.contains("gain_pan_update") })
        let ebxUpdate = try XCTUnwrap(plan.events.first { $0.categories.contains("ebx_fine_volume_slide_down") && $0.categories.contains("gain_pan_update") })

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("eax_fine_volume_slide_up"))
        XCTAssertTrue(plan.categories.contains("ebx_fine_volume_slide_down"))
        XCTAssertTrue(noteTrigger.categories.contains("eax_fine_volume_slide_up"))
        XCTAssertEqual(noteTrigger.effectType, 0x0E)
        XCTAssertEqual(noteTrigger.effectParam, 0xAF)
        XCTAssertEqual(eaxUpdate.effectType, 0x0E)
        XCTAssertEqual(eaxUpdate.effectParam, 0xA1)
        XCTAssertEqual(eaxUpdate.scheduledFrame, 1)
        XCTAssertEqual(ebxUpdate.effectType, 0x0E)
        XCTAssertEqual(ebxUpdate.effectParam, 0xB1)
        XCTAssertEqual(ebxUpdate.scheduledFrame, 2)
    }

    func testRuntimeCMixerAdapterEventPlanReportsAxyTickLevelGainUpdateMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30, effectType: 0x0A, effectParam: 0x0F),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 3, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first {
            $0.categories.contains("note_trigger") && $0.categories.contains("axy_volume_slide")
        })
        let gainUpdates = plan.events.filter {
            $0.categories.contains("gain_pan_update") && $0.categories.contains("axy_volume_slide")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("axy_volume_slide"))
        XCTAssertEqual(noteTrigger.effectType, 0x0A)
        XCTAssertEqual(noteTrigger.effectParam, 0x0F)
        XCTAssertEqual(gainUpdates.map(\.syntheticTick), [1, 2])
        XCTAssertEqual(gainUpdates.map(\.scheduledFrame), [1, 2])
        XCTAssertTrue(gainUpdates.allSatisfy { $0.effectType == 0x0A })
        XCTAssertTrue(gainUpdates.allSatisfy { $0.effectParam == 0x0F })
    }

    func testRuntimeCMixerAdapterEventPlanReportsAxyVolumeSlideMemoryMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30, effectType: 0x0A, effectParam: 0x01),
                makePlaybackRow(index: 1, note: 52, instrument: 1, effectType: 0x0A, effectParam: 0x00),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 3, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let memoryTrigger = try XCTUnwrap(plan.events.first {
            $0.categories.contains("note_trigger") &&
                $0.categories.contains("axy_volume_slide_memory_reused")
        })
        let memoryUpdates = plan.events.filter {
            $0.categories.contains("gain_pan_update") &&
                $0.categories.contains("axy_volume_slide_memory_reused")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("effect_memory_reused"))
        XCTAssertTrue(plan.categories.contains("axy_volume_slide_memory_reused"))
        XCTAssertEqual(memoryTrigger.effectType, 0x0A)
        XCTAssertEqual(memoryTrigger.effectParam, 0x00)
        XCTAssertEqual(memoryUpdates.map(\.syntheticTick), [1, 2])
        XCTAssertEqual(memoryUpdates.map(\.effectType), [0x0A, 0x0A])
        XCTAssertEqual(memoryUpdates.map(\.effectParam), [0x00, 0x00])
    }

    func testRuntimeCMixerAdapterEventPlanReportsTonePortamentoVolumeSlide5xyMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30),
                makePlaybackRow(index: 1, note: 73, instrument: 1, effectType: 0x03, effectParam: 0x40),
                makePlaybackRow(index: 2, effectType: 0x05, effectParam: 0x02),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let stepUpdates = plan.events.filter {
            $0.categories.contains("step_update") &&
                $0.categories.contains("tone_portamento_volume_slide_5xy")
        }
        let gainUpdates = plan.events.filter {
            $0.categories.contains("gain_pan_update") &&
                $0.categories.contains("tone_portamento_volume_slide_5xy")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("tone_portamento_volume_slide_5xy"))
        XCTAssertEqual(stepUpdates.map(\.effectType), [0x05, 0x05, 0x05])
        XCTAssertEqual(stepUpdates.map(\.effectParam), [0x02, 0x02, 0x02])
        XCTAssertEqual(stepUpdates.map(\.scheduledFrame), [9, 10, 11])
        XCTAssertEqual(gainUpdates.map(\.effectType), [0x05, 0x05, 0x05])
        XCTAssertEqual(gainUpdates.map(\.effectParam), [0x02, 0x02, 0x02])
        XCTAssertEqual(gainUpdates.map(\.scheduledFrame), [9, 10, 11])
    }

    func testRuntimeCMixerAdapterEventPlanReportsVolumeColumnTonePortamentoMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1),
                makePlaybackRow(index: 1, note: 73, instrument: 1, effectType: 0x03, effectParam: 0x40),
                makePlaybackRow(index: 2, volumeColumn: 0xF4),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let stepUpdates = plan.events.filter {
            $0.categories.contains("step_update") &&
                $0.categories.contains("volume_column_tone_portamento")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("volume_column_tone_portamento"))
        XCTAssertTrue(stepUpdates.allSatisfy { $0.categories.contains("portamento_update") })
        XCTAssertTrue(stepUpdates.allSatisfy { $0.effectType == nil })
        XCTAssertTrue(stepUpdates.allSatisfy { $0.effectParam == nil })
        XCTAssertEqual(stepUpdates.map(\.volumeColumn), [0xF4, 0xF4, 0xF4])
        XCTAssertEqual(stepUpdates.map(\.scheduledFrame), [9, 10, 11])
    }

    func testRuntimeCMixerAdapterEventPlanReports500VolumeSlideMemoryMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30),
                makePlaybackRow(index: 1, effectType: 0x05, effectParam: 0x02),
                makePlaybackRow(index: 2, effectType: 0x05, effectParam: 0x00),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 3, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let memoryUpdates = plan.events.filter {
            $0.categories.contains("gain_pan_update") &&
                $0.categories.contains("tone_portamento_volume_slide_5xy_500_memory_reused")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("effect_memory_reused"))
        XCTAssertTrue(plan.categories.contains("tone_portamento_volume_slide_5xy_memory_reused"))
        XCTAssertTrue(plan.categories.contains("tone_portamento_volume_slide_5xy_500_memory_reused"))
        XCTAssertEqual(memoryUpdates.map(\.syntheticTick), [1, 2])
        XCTAssertEqual(memoryUpdates.map(\.effectType), [0x05, 0x05])
        XCTAssertEqual(memoryUpdates.map(\.effectParam), [0x00, 0x00])
    }

    func testRuntimeCMixerAdapterEventPlanReportsRxyMultiRetriggerMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x1B, effectParam: 0xA2),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 6, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let rxyTriggers = plan.events.filter {
            $0.categories.contains("note_trigger") &&
                $0.categories.contains("rxy_multi_retrigger")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("rxy_multi_retrigger"))
        XCTAssertEqual(rxyTriggers.map(\.syntheticTick), [0, 1, 3, 5])
        XCTAssertTrue(rxyTriggers.allSatisfy { $0.categories.contains("retrigger") })
        XCTAssertTrue(rxyTriggers.allSatisfy { $0.effectType == 0x1B })
        XCTAssertTrue(rxyTriggers.allSatisfy { $0.effectParam == 0xA2 })
    }

    func testRuntimeCMixerAdapterEventPlanIncludesVibrato4xyStepUpdates() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x04, effectParam: 0x48),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let vibratoUpdates = plan.events.filter { $0.categories.contains("vibrato_update") }

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(vibratoUpdates.count, 3)
        XCTAssertTrue(plan.categories.contains("vibrato_update"))
        XCTAssertTrue(plan.categories.contains("step_update"))
        XCTAssertEqual(vibratoUpdates.map(\.effectType), [0x04, 0x04, 0x04])
        XCTAssertEqual(vibratoUpdates.map(\.effectParam), [0x48, 0x48, 0x48])
    }

    func testRuntimeCMixerAdapterEventPlanReportsVibrato4xyMemoryMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x04, effectParam: 0x48),
                makePlaybackRow(index: 1, effectType: 0x04, effectParam: 0x00),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let memoryUpdates = plan.events.filter {
            $0.categories.contains("step_update") &&
                $0.categories.contains("4xy_vibrato_memory_applied")
        }

        XCTAssertEqual(memoryUpdates.count, 3)
        XCTAssertTrue(plan.categories.contains("effect_memory_reused"))
        XCTAssertTrue(memoryUpdates.allSatisfy { $0.categories.contains("effect_memory_reused") })
        XCTAssertTrue(memoryUpdates.allSatisfy { $0.effectType == 0x04 })
        XCTAssertTrue(memoryUpdates.allSatisfy { $0.effectParam == 0x00 })
    }

    func testRuntimeCMixerAdapterEventPlanReportsVibratoVolumeSlide6xyMetadata() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x04, effectParam: 0x48),
                makePlaybackRow(index: 1, note: 52, instrument: 1, effectType: 0x06, effectParam: 0x02),
                makePlaybackRow(index: 2, effectType: 0x06, effectParam: 0x01),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makeRampPlaybackSample(frameCount: 600, baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 250)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTrigger = try XCTUnwrap(plan.events.first {
            $0.categories.contains("note_trigger") && $0.categories.contains("vibrato_volume_slide_6xy")
        })
        let gainUpdate = try XCTUnwrap(plan.events.first {
            $0.categories.contains("gain_pan_update") && $0.categories.contains("vibrato_volume_slide_6xy")
        })
        let stepUpdates = plan.events.filter {
            $0.categories.contains("step_update") && $0.categories.contains("vibrato_volume_slide_6xy")
        }

        XCTAssertTrue(plan.generated)
        XCTAssertTrue(plan.categories.contains("vibrato_volume_slide_6xy"))
        XCTAssertEqual(noteTrigger.effectType, 0x06)
        XCTAssertEqual(noteTrigger.effectParam, 0x02)
        XCTAssertEqual(gainUpdate.effectType, 0x06)
        XCTAssertEqual(gainUpdate.effectParam, 0x02)
        XCTAssertEqual(gainUpdate.scheduledFrame, 5)
        XCTAssertEqual(stepUpdates.count, 6)
        XCTAssertTrue(stepUpdates.allSatisfy { $0.effectType == 0x06 })
        XCTAssertTrue(stepUpdates.allSatisfy { $0.categories.contains("effect_memory_reused") })
        XCTAssertTrue(stepUpdates.allSatisfy { $0.categories.contains("6xy_vibrato_memory_applied") })
    }

    func testRuntimeCMixerTraceConfigurationParsesDebugPath() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vtx-c-runtime-trace-\(UUID().uuidString).jsonl")

        XCTAssertEqual(
            RuntimeCMixerTraceConfiguration.traceURL(environment: [
                RuntimeCMixerTraceConfiguration.pathEnvironmentKey: url.path
            ])?.path,
            url.path
        )
        XCTAssertNil(RuntimeCMixerTraceConfiguration.traceURL(environment: [:]))
    }

    func testRuntimeCMixerTraceConfigurationCanBeDisabledByEnvironment() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("disabled-c-runtime-trace-\(UUID().uuidString).jsonl")

        XCTAssertNil(RuntimeCMixerTraceConfiguration.traceURL(environment: [
            RuntimeCMixerTraceConfiguration.pathEnvironmentKey: url.path,
            RuntimeCMixerDiagnosticEnvironment.disableTraceEnvironmentKey: "1"
        ]))
        XCTAssertNil(RuntimeCMixerTraceConfiguration.traceURL(environment: [
            RuntimeCMixerTraceConfiguration.pathEnvironmentKey: url.path,
            RuntimeCMixerDiagnosticEnvironment.minimalCallbackEnvironmentKey: "1"
        ]))
    }

    @MainActor
    func testRuntimeMixerMetricsTraceConfigurationDisabledByDefaultAndParsesEnabledValues() {
        XCTAssertFalse(RuntimeMixerMetricsTraceConfiguration.makeWriter(environment: [:]).isEnabled)
        XCTAssertFalse(RuntimeMixerMetricsTraceConfiguration.makeWriter(environment: [
            RuntimeMixerMetricsTraceConfiguration.enabledEnvironmentKey: "0"
        ]).isEnabled)

        for value in ["1", "true", "yes", "on"] {
            XCTAssertTrue(RuntimeMixerMetricsTraceConfiguration.makeWriter(environment: [
                RuntimeMixerMetricsTraceConfiguration.enabledEnvironmentKey: value
            ]).isEnabled)
        }
    }

    func testRuntimeMixerMetricsTraceFormatterRedactsPathLikeValues() {
        let record = RuntimeMixerMetricsTraceRecord(
            phase: "stop_summary",
            fields: [
                RuntimeMixerMetricsTraceField("local\\path", "C:\\local\\private.xm"),
                RuntimeMixerMetricsTraceField("module_title", "private-local-title"),
                RuntimeMixerMetricsTraceField("output_peak", Float(0.5)),
            ]
        )

        let line = RuntimeMixerMetricsTraceFormatter.line(for: record)

        XCTAssertTrue(line.hasPrefix("vtx_runtime_mixer_metrics schema=1 phase=stop_summary"))
        XCTAssertTrue(line.contains("local_path=redacted"))
        XCTAssertTrue(line.contains("module_title=redacted"))
        XCTAssertTrue(line.contains("output_peak=0.500000"))
        XCTAssertFalse(line.contains("C:\\"))
        XCTAssertFalse(line.contains("private-local-title"))
    }

    func testRuntimeMixerMetricsContinuityClassificationTreatsAdjacentJumpsAsWatch() {
        XCTAssertEqual(
            RuntimeMixerMetricsClassification.continuityStatus(
                outputDiscontinuityCount: 0,
                adjacentJumpCountGT025: 3,
                maxOutputAdjacentSampleJump: 0.42
            ),
            "watch"
        )
    }

    func testRuntimeMixerMetricsContinuityClassificationTreatsDiscontinuitiesAsConcern() {
        XCTAssertEqual(
            RuntimeMixerMetricsClassification.continuityStatus(
                outputDiscontinuityCount: 1,
                adjacentJumpCountGT025: 3,
                maxOutputAdjacentSampleJump: 0.9
            ),
            "possible_discontinuity"
        )
    }

    func testRuntimeMixerMetricsLevelClassificationIsSeparateFromContinuity() {
        XCTAssertEqual(
            RuntimeMixerMetricsClassification.continuityStatus(
                outputDiscontinuityCount: 0,
                adjacentJumpCountGT025: 0,
                maxOutputAdjacentSampleJump: 0.1
            ),
            "clean"
        )
        XCTAssertEqual(
            RuntimeMixerMetricsClassification.outputLevelStatus(
                overrangeSampleCount: 2,
                clippingSampleCount: 0,
                clippingDetected: false
            ),
            "level_concern"
        )
        XCTAssertEqual(
            RuntimeMixerMetricsClassification.outputLevelStatus(
                overrangeSampleCount: 0,
                clippingSampleCount: 0,
                clippingDetected: false
            ),
            "clean"
        )
    }

    @MainActor
    func testRuntimeMixerMetricsTraceDisabledWriterEmitsNoStopSummary() {
        let writer = TestRuntimeMixerMetricsTraceWriter(isEnabled: false)
        let engine = RuntimeCMixerAudioEngine(
            sampleRate: 100,
            startsOutputHostOnDemand: false,
            runtimeMixerMetricsTraceWriter: writer
        )
        let sample = makePlaybackSample(pcm: [1, -1, 1, -1], baseSampleRate: 100)

        engine.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0))
        _ = engine.renderForTesting(frameCount: 4)
        engine.stopAll(context: nil, reason: "transport_stop")

        XCTAssertTrue(writer.records.isEmpty)
        XCTAssertEqual(writer.flushCount, 0)
    }

    @MainActor
    func testRuntimeMixerMetricsTraceRecordsSanitizedStopSummaryFromInjectedWriter() throws {
        let writer = TestRuntimeMixerMetricsTraceWriter()
        let outputPolicy = RuntimeCMixerOutputPolicy(
            outputGain: 0.5,
            headroomPolicy: "test_runtime_headroom",
            gainPolicySource: "test",
            fixedHeadroomDB: -6
        )
        let engine = RuntimeCMixerAudioEngine(
            sampleRate: 100,
            outputPolicy: outputPolicy,
            startsOutputHostOnDemand: false,
            runtimeMixerMetricsTraceWriter: writer
        )
        let sample = makePlaybackSample(pcm: [1, -1, 1, -1], baseSampleRate: 100)

        engine.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0))
        _ = engine.renderForTesting(frameCount: 4)
        engine.stopAll(context: nil, reason: "transport_stop")

        let record = try XCTUnwrap(writer.records.last)
        let fields = Dictionary(uniqueKeysWithValues: record.fields.map { ($0.key, $0.value) })
        let line = try XCTUnwrap(writer.lines.last)

        XCTAssertEqual(record.phase, "stop_summary")
        XCTAssertEqual(fields["runtime_audio_backend"], "c_mixer")
        XCTAssertEqual(fields["runtime_output_host_type"], "coreaudio_default_output_unit")
        XCTAssertEqual(fields["stop_reason"], "transport_stop")
        XCTAssertEqual(fields["sample_rate"], "100.000000")
        XCTAssertEqual(fields["channel_count"], "2")
        XCTAssertEqual(fields["rendered_frame_count"], "4")
        XCTAssertEqual(fields["render_callback_count"], "1")
        XCTAssertNotNil(fields["output_peak"])
        XCTAssertNotNil(fields["output_rms"])
        XCTAssertEqual(fields["overrange_sample_count"], "0")
        XCTAssertEqual(fields["clipping_sample_count"], "0")
        XCTAssertEqual(fields["clipping_detected"], "false")
        XCTAssertNotNil(fields["output_discontinuity_count"])
        XCTAssertNotNil(fields["adjacent_jump_count_gt_0_25"])
        XCTAssertNotNil(fields["adjacent_jump_count_gt_0_35"])
        XCTAssertNotNil(fields["adjacent_jump_count_gt_0_50"])
        XCTAssertNotNil(fields["max_output_adjacent_sample_jump"])
        XCTAssertNotNil(fields["continuity_status"])
        XCTAssertEqual(fields["output_level_status"], "clean")
        XCTAssertEqual(fields["runtime_output_gain"], "0.500000")
        XCTAssertEqual(fields["runtime_headroom_policy"], "test_runtime_headroom")
        XCTAssertEqual(fields["runtime_fixed_headroom_db"], "-6.000000")
        XCTAssertEqual(fields["runtime_auto_headroom_enabled"], "false")
        XCTAssertEqual(writer.flushCount, 1)
        XCTAssertTrue(line.hasPrefix("vtx_runtime_mixer_metrics schema=1 phase=stop_summary"))
        XCTAssertFalse(line.contains("/"))
        XCTAssertFalse(line.contains("module_title"))
    }

    func testRuntimeCMixerCaptureConfigurationIsDisabledByDefault() {
        XCTAssertNil(RuntimeCMixerCaptureConfiguration.resolve(environment: [:]))
    }

    func testRuntimeCMixerCaptureConfigurationCanBeDisabledByEnvironment() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("disabled-capture-\(UUID().uuidString).wav")

        XCTAssertNil(RuntimeCMixerCaptureConfiguration.resolve(environment: [
            RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: url.path,
            RuntimeCMixerDiagnosticEnvironment.disableCaptureEnvironmentKey: "1"
        ]))
    }

    func testRuntimeCMixerMinimalCallbackModeDisablesNewOutputBufferVerification() {
        let configuration = RuntimeCMixerCallbackDiagnosticsConfiguration.resolve(environment: [
            RuntimeCMixerDiagnosticEnvironment.minimalCallbackEnvironmentKey: "1"
        ])

        XCTAssertTrue(configuration.minimalCallbackMode)
        XCTAssertFalse(configuration.outputBufferVerificationEnabled)
    }

    func testRuntimeCMixerCaptureConfigurationParsesPathAndSecondsCap() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vtx-c-runtime-capture-\(UUID().uuidString).wav")

        let configured = RuntimeCMixerCaptureConfiguration.resolve(environment: [
            RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: url.path,
            RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "0.25"
        ])
        let capped = RuntimeCMixerCaptureConfiguration.resolve(environment: [
            RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: url.path,
            RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "999"
        ])

        XCTAssertEqual(configured?.url.path, url.path)
        XCTAssertEqual(configured?.pathName, url.lastPathComponent)
        XCTAssertEqual(configured?.seconds, 0.25)
        XCTAssertEqual(configured?.secondsPolicy, "env_runtime_capture_seconds")
        XCTAssertNil(configured?.configurationWarning)
        XCTAssertEqual(configured?.frameLimit(sampleRate: 100), 25)
        XCTAssertEqual(capped?.seconds, RuntimeCMixerCaptureConfiguration.maximumCaptureSeconds)
        XCTAssertEqual(capped?.configurationWarning, "runtime_capture_seconds_capped")
    }

    func testRuntimeCMixerDeviceIdentityHashIsDeterministicAndRedacted() {
        let first = RuntimeCMixerDeviceIdentityRedactor.hashedStableID("local-device-uid")
        let second = RuntimeCMixerDeviceIdentityRedactor.hashedStableID("local-device-uid")
        let different = RuntimeCMixerDeviceIdentityRedactor.hashedStableID("other-local-device-uid")

        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, "local-device-uid")
        XCTAssertEqual(first?.count, 16)
        XCTAssertNotEqual(first, different)
        XCTAssertNil(RuntimeCMixerDeviceIdentityRedactor.hashedStableID("  "))
    }

    func testRuntimeCMixerRouteLabelSanitizesSafeManualLabels() {
        XCTAssertEqual(
            RuntimeCMixerDeviceIdentityRedactor.safeRouteLabel(" Built In / Wired Output "),
            "built-in-wired-output"
        )
        XCTAssertEqual(
            RuntimeCMixerDeviceIdentityRedactor.safeRouteLabel(environment: [
                RuntimeCMixerDiagnosticEnvironment.routeLabelEnvironmentKey: "Bluetooth Route"
            ]),
            "bluetooth-route"
        )
        XCTAssertNil(RuntimeCMixerDeviceIdentityRedactor.safeRouteLabel(" / "))
    }

    @MainActor
    func testRuntimeCMixerTraceWriterEmitsValidJSONL() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vtx-c-runtime-trace-\(UUID().uuidString).jsonl")
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        let writer = try RuntimeCMixerTraceJSONLWriter(url: url)
        let event = RuntimeCMixerTraceEvent(
            runtimeAction: "c_mixer_add_voice",
            runtimeAudioBackend: "c_mixer",
            backendFlagValue: "c_mixer",
            runtimeEventSource: "offline_adapter_plan",
            adapterPlanGenerated: true,
            adapterPlanGenerationMS: 12.5,
            plannedEventCount: 8,
            consumedPlannedEventCount: 3,
            skippedUnmatchedPlannedEventCount: 1,
            runtimeRowOrderMapping: "order:1 pattern:3 row:16 tick:2",
            adapterEventCategory: "note_trigger",
            adapterEventCategoriesConsumed: ["gain_pan_update", "note_trigger"],
            runtimeEventCategory: "note_trigger",
            plannedEventID: 7,
            plannedSourceOrderIndex: 1,
            plannedSourcePatternIndex: 3,
            plannedSourceRowIndex: 16,
            plannedSourceTickInRow: 2,
            plannedSourceChannelIndex: 0,
            plannedEventFrame: 1024,
            plannedRuntimeFrame: 256,
            plannedRuntimeFrameOffset: -768,
            runtimeApplicationFrame: 260,
            eventFrameDelta: 4,
            eventApplicationTiming: "callback_start",
            eventAppliedFrame: 260,
            inCallbackOffset: 4,
            plannedVsAppliedDelta: 4,
            sameFrameBurstSize: 3,
            sameFrameBurstID: 260,
            sameFrameBurstEventOrdinal: 2,
            sameFrameBurstCategories: ["gain_pan_update", "note_trigger", "replacement_stop_ramp"],
            sameFrameBurstAffectedChannels: [0, 3],
            sameFrameBurstNoteTriggerCount: 2,
            sameFrameBurstReplacementRampCount: 1,
            sameFrameBurstGainPanUpdateCount: 1,
            sameFrameBurstStepUpdateCount: 0,
            sameFrameBurstNoteCutCount: 0,
            sameFrameBurstKeyOffCount: 0,
            sameFrameBurstGlobalVolumeUpdateCount: 1,
            sameFrameBurstActiveVoiceCountBefore: 2,
            sameFrameBurstActiveVoiceCountAfter: 3,
            sameFrameBurstLoadedVoiceCountBefore: 2,
            sameFrameBurstLoadedVoiceCountAfter: 3,
            sameFrameBurstVoicesEnteringRampDown: 1,
            sameFrameBurstVoicesCompletingRampDown: 0,
            sameFrameBurstNewVoicesStarted: 2,
            sameFrameBurstSustainedVoicesCarried: 1,
            sameFrameBurstAtOrderStart: true,
            sameFrameBurstAtRowTransition: true,
            adapterActiveEventIndex: 42,
            adapterCurrentEventIndexBefore: 42,
            adapterCurrentEventIndexAfter: 42,
            adapterChannelAssociationRetained: true,
            adapterSustainedVoiceUpdate: true,
            maxPlannedVsAppliedDelta: 4,
            appliedPlannedEventCount: 3,
            exactFrameAppliedEventCount: 2,
            callbackBoundaryAppliedEventCount: 1,
            latePlannedEventCount: 0,
            fallbackToSimpleRuntimeEventCount: 0,
            runtimeEventFallbackReason: nil,
            runtimeOutputHostType: "coreaudio_default_output_unit",
            runtimeOutputHostRunning: true,
            runtimeOutputHostStartCount: 2,
            runtimeOutputHostPrepareStatus: 0,
            runtimeOutputHostInitializeStatus: 0,
            runtimeOutputHostStartStatus: 0,
            runtimeOutputHostStopStatus: nil,
            runtimeOutputHostLastErrorStatus: nil,
            sampleRate: 44_100,
            channelCount: 2,
            context: AudioRuntimeTraceContext(
                orderIndex: 1,
                patternIndex: 3,
                rowIndex: 16,
                tickInRow: 2,
                channelIndex: 0,
                noteValue: 49,
                instrumentIndex: 2,
                effectType: 0x09,
                effectParam: 0x02,
                volumeColumn: 0x30,
                speed: 6,
                bpm: 125,
                tickIndex: 12
            ),
            targetScope: "channel",
            activeVoiceCount: 1,
            loadedVoiceCount: 1,
            activeVoiceCountBefore: 2,
            activeVoiceCountAfter: 1,
            loadedVoiceCountBefore: 2,
            loadedVoiceCountAfter: 1,
            stoppedVoiceCount: 1,
            rampedVoiceCount: 2,
            replacementRampFrames: CSoftwareMixer.replacementStopRampFrameCount,
            replacementVoicesOverlap: true,
            currentFrame: 256,
            runtimeRenderedFrameCount: 512,
            scheduledVoiceCount: 0,
            eventQueueBacklogCount: 0,
            callbackIndex: 3,
            callbackRequestedFrameCount: 256,
            callbackStartFrame: 256,
            callbackEndFrame: 512,
            renderCallbackCount: 3,
            renderCallCount: 2,
            successfulRenderCount: 2,
            failedRenderCount: 1,
            requestedFrameCount: 256,
            cumulativeRequestedFrameCount: 768,
            renderedFrameCount: 512,
            renderFrameCount: 256,
            minRequestedFrameCount: 128,
            maxRequestedFrameCount: 512,
            lastRequestedFrameCount: 256,
            lastRenderedFrameCount: 256,
            lastRenderSucceeded: true,
            zeroFillCount: 1,
            underrunCount: 1,
            silentOutputCallbackCount: 0,
            unexpectedSilentOutputCount: 0,
            outputPeak: 0.75,
            outputRMS: 0.25,
            lastOutputPeak: 0.5,
            lastOutputRMS: 0.125,
            overrangeSampleCount: 0,
            clippingSampleCount: 0,
            clippingDetected: false,
            runtimeOutputGain: 1,
            runtimeHeadroomPolicy: "unity_runtime_gain_no_auto_headroom",
            runtimeGainPolicyLabel: "unity_runtime_gain_no_auto_headroom",
            runtimeDefaultHeadroomDB: -12,
            runtimeGainPolicySource: "default",
            runtimeGainPolicyIsEnvironmentOverride: false,
            runtimeAutoHeadroomEnabled: false,
            runtimeFixedHeadroomDB: nil,
            runtimeClippingRecommendation: nil,
            runtimeCaptureEnabled: true,
            runtimeCapturePathName: "runtime-capture.wav",
            runtimeCaptureSampleRate: 44_100,
            runtimeCaptureChannelCount: 2,
            runtimeCaptureSeconds: 240,
            runtimeCaptureFrameLimit: 10_584_000,
            runtimeCapturedFrameCount: 512,
            runtimeCaptureDurationSeconds: 0.011_609_977,
            runtimeCaptureTruncated: false,
            runtimeCaptureOutputPeak: 0.5,
            runtimeCaptureOutputRMS: 0.125,
            runtimeCaptureOverrangeSampleCount: 0,
            runtimeCaptureClippingSampleCount: 0,
            runtimeCaptureWriteSucceeded: true,
            runtimeCaptureWriteError: nil,
            runtimeCaptureConfigurationWarning: nil,
            noteTriggerEventCount: 4,
            cMixerAddVoiceCount: 2,
            gainPanUpdateCount: 3,
            stepUpdateCount: 3,
            stopChannelCount: 1,
            replacementRampCount: 2,
            clearAllCount: 1,
            previousOrderIndex: 1,
            previousPatternIndex: 3,
            previousRowIndex: 15,
            nextOrderIndex: 1,
            nextPatternIndex: 3,
            nextRowIndex: 16,
            transitionPhase: "after_events",
            transitionRuntimeFrame: 260,
            transitionReplacementRampCount: 1,
            transitionUpdateCount: 2,
            cMixerCallSucceeded: true,
            reason: "test"
        )

        writer.record(event)
        writer.flush()

        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.last, 0x0A)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["runtimeAction"] as? String, "c_mixer_add_voice")
        XCTAssertEqual(object["runtimeAudioBackend"] as? String, "c_mixer")
        XCTAssertEqual(object["backendFlagValue"] as? String, "c_mixer")
        XCTAssertEqual(object["runtimeOutputHostType"] as? String, "coreaudio_default_output_unit")
        XCTAssertEqual(object["runtimeOutputHostRunning"] as? Bool, true)
        XCTAssertEqual(object["runtimeOutputHostStartCount"] as? Int, 2)
        XCTAssertEqual(object["runtimeOutputHostPrepareStatus"] as? Int, 0)
        XCTAssertEqual(object["runtimeOutputHostInitializeStatus"] as? Int, 0)
        XCTAssertEqual(object["runtimeOutputHostStartStatus"] as? Int, 0)
        XCTAssertEqual(object["runtimeEventSource"] as? String, "offline_adapter_plan")
        XCTAssertEqual(object["adapterPlanGenerated"] as? Bool, true)
        XCTAssertEqual(object["adapterPlanGenerationMS"] as? Double, 12.5)
        XCTAssertEqual(object["plannedEventCount"] as? Int, 8)
        XCTAssertEqual(object["consumedPlannedEventCount"] as? Int, 3)
        XCTAssertEqual(object["skippedUnmatchedPlannedEventCount"] as? Int, 1)
        XCTAssertEqual(object["runtimeRowOrderMapping"] as? String, "order:1 pattern:3 row:16 tick:2")
        XCTAssertEqual(object["adapterEventCategory"] as? String, "note_trigger")
        XCTAssertEqual(object["adapterEventCategoriesConsumed"] as? [String], ["gain_pan_update", "note_trigger"])
        XCTAssertEqual(object["runtimeEventCategory"] as? String, "note_trigger")
        XCTAssertEqual(object["plannedEventID"] as? Int, 7)
        XCTAssertEqual(object["plannedSourceOrderIndex"] as? Int, 1)
        XCTAssertEqual(object["plannedSourcePatternIndex"] as? Int, 3)
        XCTAssertEqual(object["plannedSourceRowIndex"] as? Int, 16)
        XCTAssertEqual(object["plannedSourceTickInRow"] as? Int, 2)
        XCTAssertEqual(object["plannedSourceChannelIndex"] as? Int, 0)
        XCTAssertEqual(object["plannedEventFrame"] as? Int, 1024)
        XCTAssertEqual(object["plannedRuntimeFrame"] as? Int, 256)
        XCTAssertEqual(object["plannedRuntimeFrameOffset"] as? Int, -768)
        XCTAssertEqual(object["runtimeApplicationFrame"] as? Int, 260)
        XCTAssertEqual(object["eventFrameDelta"] as? Int, 4)
        XCTAssertEqual(object["eventApplicationTiming"] as? String, "callback_start")
        XCTAssertEqual(object["eventAppliedFrame"] as? Int, 260)
        XCTAssertEqual(object["inCallbackOffset"] as? Int, 4)
        XCTAssertEqual(object["plannedVsAppliedDelta"] as? Int, 4)
        XCTAssertEqual(object["sameFrameBurstSize"] as? Int, 3)
        XCTAssertEqual(object["sameFrameBurstID"] as? Int, 260)
        XCTAssertEqual(object["sameFrameBurstEventOrdinal"] as? Int, 2)
        XCTAssertEqual(object["sameFrameBurstCategories"] as? [String], ["gain_pan_update", "note_trigger", "replacement_stop_ramp"])
        XCTAssertEqual(object["sameFrameBurstAffectedChannels"] as? [Int], [0, 3])
        XCTAssertEqual(object["sameFrameBurstNoteTriggerCount"] as? Int, 2)
        XCTAssertEqual(object["sameFrameBurstReplacementRampCount"] as? Int, 1)
        XCTAssertEqual(object["sameFrameBurstGainPanUpdateCount"] as? Int, 1)
        XCTAssertEqual(object["sameFrameBurstStepUpdateCount"] as? Int, 0)
        XCTAssertEqual(object["sameFrameBurstNoteCutCount"] as? Int, 0)
        XCTAssertEqual(object["sameFrameBurstKeyOffCount"] as? Int, 0)
        XCTAssertEqual(object["sameFrameBurstGlobalVolumeUpdateCount"] as? Int, 1)
        XCTAssertEqual(object["sameFrameBurstActiveVoiceCountBefore"] as? Int, 2)
        XCTAssertEqual(object["sameFrameBurstActiveVoiceCountAfter"] as? Int, 3)
        XCTAssertEqual(object["sameFrameBurstLoadedVoiceCountBefore"] as? Int, 2)
        XCTAssertEqual(object["sameFrameBurstLoadedVoiceCountAfter"] as? Int, 3)
        XCTAssertEqual(object["sameFrameBurstVoicesEnteringRampDown"] as? Int, 1)
        XCTAssertEqual(object["sameFrameBurstVoicesCompletingRampDown"] as? Int, 0)
        XCTAssertEqual(object["sameFrameBurstNewVoicesStarted"] as? Int, 2)
        XCTAssertEqual(object["sameFrameBurstSustainedVoicesCarried"] as? Int, 1)
        XCTAssertEqual(object["sameFrameBurstAtOrderStart"] as? Bool, true)
        XCTAssertEqual(object["sameFrameBurstAtRowTransition"] as? Bool, true)
        XCTAssertEqual(object["adapterActiveEventIndex"] as? Int, 42)
        XCTAssertEqual(object["adapterCurrentEventIndexBefore"] as? Int, 42)
        XCTAssertEqual(object["adapterCurrentEventIndexAfter"] as? Int, 42)
        XCTAssertEqual(object["adapterChannelAssociationRetained"] as? Bool, true)
        XCTAssertEqual(object["adapterSustainedVoiceUpdate"] as? Bool, true)
        XCTAssertEqual(object["maxPlannedVsAppliedDelta"] as? Int, 4)
        XCTAssertEqual(object["appliedPlannedEventCount"] as? Int, 3)
        XCTAssertEqual(object["exactFrameAppliedEventCount"] as? Int, 2)
        XCTAssertEqual(object["callbackBoundaryAppliedEventCount"] as? Int, 1)
        XCTAssertEqual(object["latePlannedEventCount"] as? Int, 0)
        XCTAssertEqual(object["fallbackToSimpleRuntimeEventCount"] as? Int, 0)
        XCTAssertEqual(object["sampleRate"] as? Double, 44_100)
        XCTAssertEqual(object["channelCount"] as? Int, 2)
        XCTAssertEqual(object["orderIndex"] as? Int, 1)
        XCTAssertEqual(object["rowIndex"] as? Int, 16)
        XCTAssertEqual(object["tickInRow"] as? Int, 2)
        XCTAssertEqual(object["channelIndex"] as? Int, 0)
        XCTAssertEqual(object["noteValue"] as? Int, 49)
        XCTAssertEqual(object["instrumentIndex"] as? Int, 2)
        XCTAssertEqual(object["effect"] as? String, "0902")
        XCTAssertEqual(object["volumeColumn"] as? String, "30")
        XCTAssertEqual(object["targetScope"] as? String, "channel")
        XCTAssertEqual(object["targetedAllVoices"] as? Bool, false)
        XCTAssertEqual(object["activeVoiceCount"] as? Int, 1)
        XCTAssertEqual(object["loadedVoiceCount"] as? Int, 1)
        XCTAssertEqual(object["activeVoiceCountBefore"] as? Int, 2)
        XCTAssertEqual(object["activeVoiceCountAfter"] as? Int, 1)
        XCTAssertEqual(object["loadedVoiceCountBefore"] as? Int, 2)
        XCTAssertEqual(object["loadedVoiceCountAfter"] as? Int, 1)
        XCTAssertEqual(object["stoppedVoiceCount"] as? Int, 1)
        XCTAssertEqual(object["rampedVoiceCount"] as? Int, 2)
        XCTAssertEqual(object["replacementRampFrames"] as? Int, CSoftwareMixer.replacementStopRampFrameCount)
        XCTAssertEqual(object["replacementVoicesOverlap"] as? Bool, true)
        XCTAssertEqual(object["currentFrame"] as? Int, 256)
        XCTAssertEqual(object["runtimeRenderedFrameCount"] as? Int, 512)
        XCTAssertEqual(object["scheduledVoiceCount"] as? Int, 0)
        XCTAssertEqual(object["eventQueueBacklogCount"] as? Int, 0)
        XCTAssertEqual(object["callbackIndex"] as? Int, 3)
        XCTAssertEqual(object["callbackRequestedFrameCount"] as? Int, 256)
        XCTAssertEqual(object["callbackStartFrame"] as? Int, 256)
        XCTAssertEqual(object["callbackEndFrame"] as? Int, 512)
        XCTAssertEqual(object["renderCallbackCount"] as? Int, 3)
        XCTAssertEqual(object["successfulRenderCount"] as? Int, 2)
        XCTAssertEqual(object["failedRenderCount"] as? Int, 1)
        XCTAssertEqual(object["requestedFrameCount"] as? Int, 256)
        XCTAssertEqual(object["cumulativeRequestedFrameCount"] as? Int, 768)
        XCTAssertEqual(object["renderedFrameCount"] as? Int, 512)
        XCTAssertEqual(object["minRequestedFrameCount"] as? Int, 128)
        XCTAssertEqual(object["maxRequestedFrameCount"] as? Int, 512)
        XCTAssertEqual(object["lastRequestedFrameCount"] as? Int, 256)
        XCTAssertEqual(object["lastRenderedFrameCount"] as? Int, 256)
        XCTAssertEqual(object["lastRenderSucceeded"] as? Bool, true)
        XCTAssertEqual(object["zeroFillCount"] as? Int, 1)
        XCTAssertEqual(object["underrunCount"] as? Int, 1)
        XCTAssertEqual(object["clippingDetected"] as? Bool, false)
        XCTAssertEqual(object["runtimeHeadroomPolicy"] as? String, "unity_runtime_gain_no_auto_headroom")
        XCTAssertEqual(object["runtimeGainPolicyLabel"] as? String, "unity_runtime_gain_no_auto_headroom")
        XCTAssertEqual(object["runtimeDefaultHeadroomDB"] as? Double, -12)
        XCTAssertEqual(object["runtimeGainPolicySource"] as? String, "default")
        XCTAssertEqual(object["runtimeGainPolicyIsEnvironmentOverride"] as? Bool, false)
        XCTAssertEqual(object["runtimeAutoHeadroomEnabled"] as? Bool, false)
        XCTAssertEqual(object["runtimeCaptureEnabled"] as? Bool, true)
        XCTAssertEqual(object["runtimeCapturePathName"] as? String, "runtime-capture.wav")
        XCTAssertEqual(object["runtimeCaptureSampleRate"] as? Double, 44_100)
        XCTAssertEqual(object["runtimeCaptureChannelCount"] as? Int, 2)
        XCTAssertEqual(object["runtimeCaptureSeconds"] as? Double, 240)
        XCTAssertEqual(object["runtimeCaptureFrameLimit"] as? Int, 10_584_000)
        XCTAssertEqual(object["runtimeCapturedFrameCount"] as? Int, 512)
        XCTAssertEqual(object["runtimeCaptureDurationSeconds"] as? Double, 0.011_609_977)
        XCTAssertEqual(object["runtimeCaptureTruncated"] as? Bool, false)
        XCTAssertEqual(object["runtimeCaptureOutputPeak"] as? Double, 0.5)
        XCTAssertEqual(object["runtimeCaptureOutputRMS"] as? Double, 0.125)
        XCTAssertEqual(object["runtimeCaptureOverrangeSampleCount"] as? Int, 0)
        XCTAssertEqual(object["runtimeCaptureClippingSampleCount"] as? Int, 0)
        XCTAssertEqual(object["runtimeCaptureWriteSucceeded"] as? Bool, true)
        XCTAssertEqual(object["noteTriggerEventCount"] as? Int, 4)
        XCTAssertEqual(object["cMixerAddVoiceCount"] as? Int, 2)
        XCTAssertEqual(object["gainPanUpdateCount"] as? Int, 3)
        XCTAssertEqual(object["stepUpdateCount"] as? Int, 3)
        XCTAssertEqual(object["stopChannelCount"] as? Int, 1)
        XCTAssertEqual(object["replacementRampCount"] as? Int, 2)
        XCTAssertEqual(object["clearAllCount"] as? Int, 1)
        XCTAssertEqual(object["previousOrderIndex"] as? Int, 1)
        XCTAssertEqual(object["previousPatternIndex"] as? Int, 3)
        XCTAssertEqual(object["previousRowIndex"] as? Int, 15)
        XCTAssertEqual(object["nextOrderIndex"] as? Int, 1)
        XCTAssertEqual(object["nextPatternIndex"] as? Int, 3)
        XCTAssertEqual(object["nextRowIndex"] as? Int, 16)
        XCTAssertEqual(object["transitionPhase"] as? String, "after_events")
        XCTAssertEqual(object["transitionRuntimeFrame"] as? Int, 260)
        XCTAssertEqual(object["transitionReplacementRampCount"] as? Int, 1)
        XCTAssertEqual(object["transitionUpdateCount"] as? Int, 2)
        XCTAssertEqual(object["cMixerCallSucceeded"] as? Bool, true)
    }

    func testRuntimeCMixerTraceDistinguishesAppliedAndDeferredUpdates() throws {
        let applied = RuntimeCMixerTraceEvent(
            runtimeAction: "c_mixer_update_gain_pan_step_applied",
            runtimeAudioBackend: "c_mixer",
            context: AudioRuntimeTraceContext(orderIndex: 1, patternIndex: 2, rowIndex: 3, tickInRow: 4, channelIndex: 5),
            targetScope: "channel",
            activeVoiceCountBefore: 1,
            activeVoiceCountAfter: 1,
            targetVoiceIndex: 7,
            gainBefore: 1,
            gainAfter: 0.5,
            panBefore: 0,
            panAfter: 1,
            sampleStepBefore: 1,
            sampleStepAfter: 2,
            updateDisposition: "update_applied",
            updateType: "combined",
            updateEpsilon: RuntimeCMixerRenderCore.updateEpsilon,
            gainRequested: 0.5,
            panRequested: 1,
            sampleStepRequested: 2,
            gainDelta: 0.5,
            panDelta: 1,
            sampleStepDelta: 1,
            gainUpdateStatus: "applied",
            panUpdateStatus: "applied",
            sampleStepUpdateStatus: "applied",
            updateSuppressedEpsilonGainCount: 1,
            updateSuppressedEpsilonPanCount: 2,
            updateSuppressedEpsilonStepCount: 3,
            updateSuppressedNoChangeCount: 4,
            updateAppliedAfterEpsilonFilterCount: 5,
            cMixerCallSucceeded: true,
            reason: "runtime_c_mixer_update_applied_combined"
        )
        let deferred = RuntimeCMixerTraceEvent(
            runtimeAction: "c_mixer_update_deferred_missing_data",
            runtimeAudioBackend: "c_mixer",
            context: AudioRuntimeTraceContext(orderIndex: 1, patternIndex: 2, rowIndex: 3, tickInRow: 4, channelIndex: 6),
            targetScope: "channel",
            updateDisposition: "update_deferred_missing_data",
            updateType: "step",
            cMixerCallSucceeded: nil,
            reason: "runtime_c_mixer_update_deferred_missing_data_missing_sample_step_target"
        )

        let appliedObject = try XCTUnwrap(JSONSerialization.jsonObject(with: RuntimeCMixerTraceJSONLFormatter.line(for: applied)) as? [String: Any])
        let deferredObject = try XCTUnwrap(JSONSerialization.jsonObject(with: RuntimeCMixerTraceJSONLFormatter.line(for: deferred)) as? [String: Any])

        XCTAssertEqual(appliedObject["runtimeAction"] as? String, "c_mixer_update_gain_pan_step_applied")
        XCTAssertEqual(appliedObject["channelIndex"] as? Int, 5)
        XCTAssertEqual(appliedObject["targetVoiceIndex"] as? Int, 7)
        XCTAssertEqual(appliedObject["gainBefore"] as? Double, 1)
        XCTAssertEqual(appliedObject["gainAfter"] as? Double, 0.5)
        XCTAssertEqual(appliedObject["panBefore"] as? Double, 0)
        XCTAssertEqual(appliedObject["panAfter"] as? Double, 1)
        XCTAssertEqual(appliedObject["sampleStepBefore"] as? Double, 1)
        XCTAssertEqual(appliedObject["sampleStepAfter"] as? Double, 2)
        XCTAssertEqual(appliedObject["updateDisposition"] as? String, "update_applied")
        XCTAssertEqual(appliedObject["updateType"] as? String, "combined")
        XCTAssertEqual(appliedObject["updateEpsilon"] as? Double, RuntimeCMixerRenderCore.updateEpsilon)
        XCTAssertEqual(appliedObject["gainRequested"] as? Double, 0.5)
        XCTAssertEqual(appliedObject["panRequested"] as? Double, 1)
        XCTAssertEqual(appliedObject["sampleStepRequested"] as? Double, 2)
        XCTAssertEqual(appliedObject["gainDelta"] as? Double, 0.5)
        XCTAssertEqual(appliedObject["panDelta"] as? Double, 1)
        XCTAssertEqual(appliedObject["sampleStepDelta"] as? Double, 1)
        XCTAssertEqual(appliedObject["gainUpdateStatus"] as? String, "applied")
        XCTAssertEqual(appliedObject["panUpdateStatus"] as? String, "applied")
        XCTAssertEqual(appliedObject["sampleStepUpdateStatus"] as? String, "applied")
        XCTAssertEqual(appliedObject["updateSuppressedEpsilonGainCount"] as? Int, 1)
        XCTAssertEqual(appliedObject["updateSuppressedEpsilonPanCount"] as? Int, 2)
        XCTAssertEqual(appliedObject["updateSuppressedEpsilonStepCount"] as? Int, 3)
        XCTAssertEqual(appliedObject["updateSuppressedNoChangeCount"] as? Int, 4)
        XCTAssertEqual(appliedObject["updateAppliedAfterEpsilonFilterCount"] as? Int, 5)
        XCTAssertEqual(appliedObject["cMixerCallSucceeded"] as? Bool, true)
        XCTAssertEqual(deferredObject["runtimeAction"] as? String, "c_mixer_update_deferred_missing_data")
        XCTAssertEqual(deferredObject["channelIndex"] as? Int, 6)
        XCTAssertEqual(deferredObject["updateDisposition"] as? String, "update_deferred_missing_data")
        XCTAssertEqual(deferredObject["updateType"] as? String, "step")
        XCTAssertEqual(deferredObject["reason"] as? String, "runtime_c_mixer_update_deferred_missing_data_missing_sample_step_target")
        XCTAssertNil(deferredObject["targetVoiceIndex"])
    }

    func testRuntimeCMixerTraceSerializesCoreAudioRouteAndCallbackDiagnostics() throws {
        let event = RuntimeCMixerTraceEvent(
            runtimeAction: "runtime_output_host_diagnostics",
            runtimeAudioBackend: "c_mixer",
            runtimeOutputHostType: "coreaudio_default_output_unit",
            runtimeOutputHostRunning: true,
            runtimeOutputHostStartCount: 2,
            sampleRate: 48_000,
            cMixerRenderSampleRate: 48_000,
            cMixerRenderChannelCount: 2,
            audioHardwareNominalSampleRate: 48_000,
            audioHardwareDeviceID: 42,
            audioHardwareDeviceUIDHash: "abcdef0123456789",
            audioOutputRouteLabel: "bluetooth-route",
            audioHardwareIOBufferFrameSize: 256,
            audioHardwareIOBufferDuration: 0.005_333_333,
            audioHardwareLatencyFrames: 64,
            audioHardwareLatencyDuration: 0.001_333_333,
            audioHardwareSafetyOffsetFrames: 12,
            audioHardwareSafetyOffsetDuration: 0.000_25,
            audioHardwareTransportType: 1_651_275_109,
            audioHardwareTransportTypeName: "bluetooth",
            audioGraphFormatChangeCount: 0,
            audioOutputRouteChangeCount: 3,
            audioGraphFormatChanged: false,
            audioOutputRouteChanged: true,
            audioOutputDeviceChanged: true,
            audioOutputSampleRateChanged: true,
            audioOutputChannelCountChanged: false,
            audioHardwareIOBufferDurationChanged: true,
            callbackThreadIsMain: false,
            callbackThreadID: 1_234,
            callbackMainThreadDependencyDetected: false,
            callbackAllocationWarning: true,
            callbackRealtimeSafeDiagnostics: false,
            callbackDiagnosticDropCount: 7,
            callbackRingBufferCapacity: 32_768,
            callbackLockWaitCount: 0,
            callbackLockWaitDurationMS: 0,
            callbackLockFailureCount: 2,
            callbackLockAttemptCount: 10,
            callbackTryLockFailureCount: 2,
            callbackLockFailureAudioImpact: true,
            callbackRenderedFromStaleSnapshotCount: 2,
            callbackRenderedSilenceDueToUnavailableStateCount: 0,
            callbackSkippedDiagnosticsDueToLockCount: 2,
            callbackSkippedAudioDueToLockCount: 0,
            lifecycleChangeWhileRenderingCount: 0,
            audioUnitLifecycleCallWhileCallbackActiveCount: 0,
            eventQueueProducerThreadID: 100,
            eventQueueProducerThreadIsMain: true,
            eventQueueConsumerThreadID: 1_234,
            eventQueueConsumerThreadIsMain: false,
            reason: "coreaudio_output_host_diagnostics"
        )

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: RuntimeCMixerTraceJSONLFormatter.line(for: event)) as? [String: Any])

        XCTAssertEqual(object["runtimeAction"] as? String, "runtime_output_host_diagnostics")
        XCTAssertEqual(object["runtimeOutputHostType"] as? String, "coreaudio_default_output_unit")
        XCTAssertEqual(object["audioHardwareDeviceID"] as? Int, 42)
        XCTAssertEqual(object["audioHardwareDeviceUIDHash"] as? String, "abcdef0123456789")
        XCTAssertEqual(object["audioOutputRouteLabel"] as? String, "bluetooth-route")
        XCTAssertEqual(object["audioHardwareTransportTypeName"] as? String, "bluetooth")
        XCTAssertEqual(object["runtimeOutputHostRunning"] as? Bool, true)
        XCTAssertEqual(object["runtimeOutputHostStartCount"] as? Int, 2)
        XCTAssertEqual(object["audioGraphFormatChangeCount"] as? Int, 0)
        XCTAssertEqual(object["audioOutputRouteChangeCount"] as? Int, 3)
        XCTAssertEqual(object["audioGraphFormatChanged"] as? Bool, false)
        XCTAssertEqual(object["audioOutputRouteChanged"] as? Bool, true)
        XCTAssertEqual(object["audioOutputDeviceChanged"] as? Bool, true)
        XCTAssertEqual(object["audioOutputSampleRateChanged"] as? Bool, true)
        XCTAssertEqual(object["audioOutputChannelCountChanged"] as? Bool, false)
        XCTAssertEqual(object["audioHardwareIOBufferDurationChanged"] as? Bool, true)
        XCTAssertEqual(object["callbackThreadIsMain"] as? Bool, false)
        XCTAssertEqual(object["callbackThreadID"] as? Int, 1_234)
        XCTAssertEqual(object["callbackAllocationWarning"] as? Bool, true)
        XCTAssertEqual(object["callbackRealtimeSafeDiagnostics"] as? Bool, false)
        XCTAssertEqual(object["callbackDiagnosticDropCount"] as? Int, 7)
        XCTAssertEqual(object["callbackRingBufferCapacity"] as? Int, 32_768)
        XCTAssertEqual(object["callbackLockAttemptCount"] as? Int, 10)
        XCTAssertEqual(object["callbackLockFailureCount"] as? Int, 2)
        XCTAssertEqual(object["callbackTryLockFailureCount"] as? Int, 2)
        XCTAssertEqual(object["callbackLockFailureAudioImpact"] as? Bool, true)
        XCTAssertEqual(object["callbackRenderedFromStaleSnapshotCount"] as? Int, 2)
        XCTAssertEqual(object["callbackSkippedDiagnosticsDueToLockCount"] as? Int, 2)
        XCTAssertEqual(object["callbackSkippedAudioDueToLockCount"] as? Int, 0)
        XCTAssertEqual(object["eventQueueProducerThreadIsMain"] as? Bool, true)
        XCTAssertEqual(object["eventQueueConsumerThreadIsMain"] as? Bool, false)
    }

    func testRuntimeCMixerRouteChangeTraceEventSerializesChangeReasons() throws {
        let event = RuntimeCMixerTraceEvent(
            runtimeAction: "audio_output_route_changed",
            runtimeAudioBackend: "c_mixer",
            runtimeEventCategory: "audio_graph_change",
            runtimeOutputHostType: "coreaudio_default_output_unit",
            runtimeOutputHostRunning: true,
            runtimeOutputHostStartCount: 2,
            sampleRate: 48_000,
            audioHardwareNominalSampleRate: 48_000,
            audioHardwareDeviceUIDHash: "abcdef0123456789",
            audioOutputRouteLabel: "usb-interface",
            audioHardwareIOBufferFrameSize: 128,
            audioHardwareIOBufferDuration: 0.002_666_667,
            audioHardwareTransportTypeName: "usb",
            audioGraphFormatChangeCount: 0,
            audioOutputRouteChangeCount: 1,
            audioGraphFormatChanged: false,
            audioOutputRouteChanged: true,
            audioOutputDeviceChanged: true,
            audioOutputSampleRateChanged: true,
            audioOutputChannelCountChanged: false,
            audioHardwareIOBufferDurationChanged: true,
            reason: "audio_output_route_changed"
        )

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: RuntimeCMixerTraceJSONLFormatter.line(for: event)) as? [String: Any])

        XCTAssertEqual(object["runtimeAction"] as? String, "audio_output_route_changed")
        XCTAssertEqual(object["runtimeEventCategory"] as? String, "audio_graph_change")
        XCTAssertEqual(object["audioOutputRouteLabel"] as? String, "usb-interface")
        XCTAssertEqual(object["audioHardwareDeviceUIDHash"] as? String, "abcdef0123456789")
        XCTAssertEqual(object["audioHardwareTransportTypeName"] as? String, "usb")
        XCTAssertEqual(object["audioOutputRouteChanged"] as? Bool, true)
        XCTAssertEqual(object["audioOutputDeviceChanged"] as? Bool, true)
        XCTAssertEqual(object["audioOutputSampleRateChanged"] as? Bool, true)
        XCTAssertEqual(object["audioHardwareIOBufferDurationChanged"] as? Bool, true)
    }

    func testRuntimeAudioBackendSelectionDefaultsToCoreAudioCMixer() {
        let selection = RuntimeAudioBackendSelection.resolve(environment: [:])

        XCTAssertEqual(selection.backend, .cMixer)
        XCTAssertNil(selection.requestedValue)
        XCTAssertNil(selection.fallbackReason)
        XCTAssertTrue(selection.backend.usesRuntimeCMixer)
        XCTAssertEqual(selection.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
    }

    func testRuntimeAudioBackendSelectionTreatsAVAudioAsRetiredCoreAudioFallback() {
        let selection = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "av_audio"
        ])

        XCTAssertEqual(selection.backend, .cMixer)
        XCTAssertEqual(selection.requestedValue, "av_audio")
        XCTAssertEqual(selection.fallbackReason, RuntimeAudioBackendSelection.retiredAVAudioFallbackReason)
        XCTAssertTrue(selection.backend.usesRuntimeCMixer)
        XCTAssertEqual(selection.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertNotEqual(selection.backend.runtimeOutputHostType, "av_audio_player_node_varispeed")
    }

    func testRuntimeAudioBackendSelectionHasNoSelectableAVAudioPlayerNodeHost() {
        let selection = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "av_audio_player_node_varispeed"
        ])

        XCTAssertEqual(selection.backend, .cMixer)
        XCTAssertEqual(selection.requestedValue, "av_audio_player_node_varispeed")
        XCTAssertEqual(selection.fallbackReason, "unknown_backend")
        XCTAssertTrue(selection.backend.usesRuntimeCMixer)
        XCTAssertEqual(selection.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertNotEqual(selection.backend.runtimeOutputHostType, "av_audio_player_node_varispeed")
    }

    func testRuntimeAudioBackendSelectionMapsPrimaryCMixerFlagToCoreAudioHost() {
        let selection = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "c_mixer"
        ])

        XCTAssertEqual(selection.backend, .cMixer)
        XCTAssertEqual(selection.requestedValue, "c_mixer")
        XCTAssertNil(selection.fallbackReason)
        XCTAssertTrue(selection.backend.usesRuntimeCMixer)
        XCTAssertEqual(selection.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
    }

    func testRuntimeAudioBackendSelectionKeepsCoreAudioCMixerAlias() {
        let selection = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "c_mixer_coreaudio"
        ])

        XCTAssertEqual(selection.backend, .cMixerCoreAudio)
        XCTAssertEqual(selection.requestedValue, "c_mixer_coreaudio")
        XCTAssertNil(selection.fallbackReason)
        XCTAssertTrue(selection.backend.usesRuntimeCMixer)
        XCTAssertEqual(selection.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
    }

    func testRuntimeAudioBackendSelectionHasNoSelectableSourceNodeHost() {
        let primary = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "c_mixer"
        ])
        let alias = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "c_mixer_coreaudio"
        ])
        let unknown = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "av_audio_source_node"
        ])

        XCTAssertEqual(primary.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(alias.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertNotEqual(primary.backend.runtimeOutputHostType, "av_audio_source_node")
        XCTAssertNotEqual(alias.backend.runtimeOutputHostType, "av_audio_source_node")
        XCTAssertEqual(unknown.backend, .cMixer)
        XCTAssertEqual(unknown.fallbackReason, "unknown_backend")
        XCTAssertEqual(unknown.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
    }

    func testRuntimeAudioBackendSelectionFallsBackToCoreAudioDefaultForUnknownValue() {
        let selection = RuntimeAudioBackendSelection.resolve(environment: [
            RuntimeAudioBackendSelection.environmentKey: "raw_core_audio"
        ])

        XCTAssertEqual(selection.backend, .cMixer)
        XCTAssertEqual(selection.requestedValue, "raw_core_audio")
        XCTAssertEqual(selection.fallbackReason, "unknown_backend")
        XCTAssertTrue(selection.backend.usesRuntimeCMixer)
        XCTAssertEqual(selection.backend.runtimeOutputHostType, "coreaudio_default_output_unit")
    }

    func testRuntimeCMixerCoreAudioHostConfigurationInitializesSampleRateAndChannels() {
        let configuration = RuntimeCMixerCoreAudioHostConfiguration(
            sampleRate: 48_000,
            channelCount: 2
        )

        XCTAssertEqual(configuration.sampleRate, 48_000)
        XCTAssertEqual(configuration.channelCount, 2)
        XCTAssertEqual(configuration.streamDescription.mSampleRate, 48_000)
        XCTAssertEqual(configuration.streamDescription.mChannelsPerFrame, 2)
        XCTAssertEqual(configuration.streamDescription.mFramesPerPacket, 1)
        XCTAssertEqual(configuration.streamDescription.mBytesPerFrame, UInt32(MemoryLayout<Float>.size))
        XCTAssertNotEqual(configuration.streamDescription.mFormatFlags & kAudioFormatFlagIsNonInterleaved, 0)
    }

    func testRuntimeCMixerOutputHostLifecycleStartStopResetIsStable() {
        var lifecycle = RuntimeCMixerOutputHostLifecycle()

        XCTAssertEqual(lifecycle.state, .stopped)
        lifecycle.prepare(status: noErr, initializeStatus: noErr)
        XCTAssertEqual(lifecycle.state, .prepared)
        XCTAssertEqual(lifecycle.lastPrepareStatus, noErr)
        XCTAssertEqual(lifecycle.lastInitializeStatus, noErr)
        lifecycle.start(status: noErr)
        XCTAssertEqual(lifecycle.state, .running)
        XCTAssertEqual(lifecycle.lastStartStatus, noErr)
        lifecycle.stop(status: noErr)
        XCTAssertEqual(lifecycle.state, .prepared)
        XCTAssertEqual(lifecycle.lastStopStatus, noErr)
        lifecycle.start(status: noErr)
        XCTAssertEqual(lifecycle.state, .running)
        lifecycle.reset()
        XCTAssertEqual(lifecycle.state, .stopped)
    }

    func testRuntimeCMixerOutputHostLifecycleRecordsOSStatusFailureWithoutStarting() {
        var lifecycle = RuntimeCMixerOutputHostLifecycle()

        XCTAssertFalse(lifecycle.start(status: kAudio_ParamError))

        XCTAssertEqual(lifecycle.state, .stopped)
        XCTAssertEqual(lifecycle.lastStartStatus, kAudio_ParamError)
        XCTAssertEqual(lifecycle.lastErrorStatus, kAudio_ParamError)
    }

    func testRuntimeCMixerSampleRatePolicyUsesOutputGraphRateWhenAvailable() {
        let selection = RuntimeCMixerSampleRateSelection.resolve(
            environment: [:],
            candidates: RuntimeCMixerSampleRateCandidates(
                outputNodeSampleRate: 48_000,
                mainMixerSampleRate: 44_100,
                hardwareSampleRate: 48_000
            )
        )

        XCTAssertEqual(selection.sampleRate, 48_000)
        XCTAssertEqual(selection.policy, "graph_aligned")
        XCTAssertEqual(selection.source, "output_node")
        XCTAssertNil(selection.configurationWarning)
    }

    func testRuntimeCMixerSampleRatePolicyFallsBackWhenGraphRateIsUnavailable() {
        let selection = RuntimeCMixerSampleRateSelection.resolve(
            environment: [:],
            candidates: RuntimeCMixerSampleRateCandidates(
                outputNodeSampleRate: 0,
                mainMixerSampleRate: nil,
                hardwareSampleRate: Double.nan
            )
        )

        XCTAssertEqual(selection.sampleRate, MixerRenderConfig.defaultSampleRate)
        XCTAssertEqual(selection.policy, "fallback_44100")
        XCTAssertEqual(selection.source, "fallback_44100")
        XCTAssertNil(selection.configurationWarning)
    }

    func testRuntimeCMixerSampleRatePolicyUsesHardwareBeforeMainMixerFallback() {
        let selection = RuntimeCMixerSampleRateSelection.resolve(
            environment: [:],
            candidates: RuntimeCMixerSampleRateCandidates(
                outputNodeSampleRate: nil,
                mainMixerSampleRate: 44_100,
                hardwareSampleRate: 48_000
            )
        )

        XCTAssertEqual(selection.sampleRate, 48_000)
        XCTAssertEqual(selection.policy, "graph_aligned")
        XCTAssertEqual(selection.source, "hardware")
    }

    func testRuntimeCMixerSampleRatePolicyAcceptsExplicitEnvironmentOverride() {
        let selection = RuntimeCMixerSampleRateSelection.resolve(
            environment: [
                RuntimeCMixerSampleRateSelection.environmentKey: "96000"
            ],
            candidates: RuntimeCMixerSampleRateCandidates(
                outputNodeSampleRate: 48_000,
                mainMixerSampleRate: 48_000,
                hardwareSampleRate: 48_000
            )
        )

        XCTAssertEqual(selection.sampleRate, 96_000)
        XCTAssertEqual(selection.policy, "explicit_env")
        XCTAssertEqual(selection.source, "environment")
        XCTAssertNil(selection.configurationWarning)
    }

    func testRuntimeCMixerSampleRatePolicyFallsBackToGraphForInvalidEnvironmentOverride() {
        let selection = RuntimeCMixerSampleRateSelection.resolve(
            environment: [
                RuntimeCMixerSampleRateSelection.environmentKey: "not-a-rate"
            ],
            candidates: RuntimeCMixerSampleRateCandidates(
                outputNodeSampleRate: 48_000,
                mainMixerSampleRate: 48_000,
                hardwareSampleRate: 48_000
            )
        )

        XCTAssertEqual(selection.sampleRate, 48_000)
        XCTAssertEqual(selection.policy, "graph_aligned")
        XCTAssertEqual(selection.source, "output_node")
        XCTAssertEqual(selection.configurationWarning, "invalid_runtime_sample_rate")
    }

    func testRuntimeCMixerFormatDiagnosticsDetectMatchingRates() {
        let likely = RuntimeCMixerFormatDiagnostics.formatConversionLikely(
            sourceSampleRate: 48_000,
            sourceChannelCount: 2,
            mainMixerSampleRate: 48_000,
            mainMixerChannelCount: 2,
            outputSampleRate: 48_000,
            outputChannelCount: 2,
            hardwareSampleRate: 48_000
        )

        XCTAssertFalse(likely)
        XCTAssertEqual(RuntimeCMixerFormatDiagnostics.sampleRatesMatch(48_000, 48_000.4), true)
    }

    func testRuntimeCMixerFormatDiagnosticsDetectLikelyConversionWhenRatesDiffer() {
        let likely = RuntimeCMixerFormatDiagnostics.formatConversionLikely(
            sourceSampleRate: 44_100,
            sourceChannelCount: 2,
            mainMixerSampleRate: 48_000,
            mainMixerChannelCount: 2,
            outputSampleRate: 48_000,
            outputChannelCount: 2,
            hardwareSampleRate: 48_000
        )

        XCTAssertTrue(likely)
    }

    func testRuntimeCMixerDefaultGainPolicyUsesConservativeHeadroom() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [:])

        XCTAssertEqual(RuntimeCMixerOutputPolicy.defaultHeadroomDB, -12)
        XCTAssertEqual(policy.headroomPolicy, "default_runtime_headroom_db")
        XCTAssertEqual(policy.outputGain, Float(pow(10.0, RuntimeCMixerOutputPolicy.defaultHeadroomDB / 20.0)), accuracy: 0.000_001)
        XCTAssertEqual(policy.fixedHeadroomDB, RuntimeCMixerOutputPolicy.defaultHeadroomDB)
        XCTAssertEqual(policy.gainPolicySource, "default")
        XCTAssertEqual(policy.gainPolicyIsEnvironmentOverride, false)
        XCTAssertFalse(policy.autoHeadroomEnabled)
        XCTAssertNil(policy.configurationWarning)
    }

    func testRuntimeCMixerGainPolicyParsesExplicitGain() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "0.5"
        ])

        XCTAssertEqual(policy.headroomPolicy, "env_runtime_gain")
        XCTAssertEqual(policy.outputGain, 0.5, accuracy: 0.000_001)
        XCTAssertNil(policy.fixedHeadroomDB)
        XCTAssertEqual(policy.gainPolicySource, "environment_override")
        XCTAssertEqual(policy.gainPolicyIsEnvironmentOverride, true)
        XCTAssertNil(policy.configurationWarning)
    }

    func testRuntimeCMixerGainPolicyFallsBackForInvalidGain() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1.5"
        ])

        XCTAssertEqual(policy.headroomPolicy, "default_runtime_headroom_db_fallback")
        XCTAssertEqual(policy.outputGain, RuntimeCMixerOutputPolicy.defaultPolicy.outputGain, accuracy: 0.000_001)
        XCTAssertEqual(policy.fixedHeadroomDB, RuntimeCMixerOutputPolicy.defaultHeadroomDB)
        XCTAssertEqual(policy.gainPolicySource, "default_fallback")
        XCTAssertEqual(policy.gainPolicyIsEnvironmentOverride, false)
        XCTAssertEqual(policy.configurationWarning, "invalid_runtime_gain")
    }

    func testRuntimeCMixerGainPolicyParsesNegativeHeadroomDB() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.headroomDBEnvironmentKey: "-6"
        ])

        XCTAssertEqual(policy.headroomPolicy, "env_runtime_headroom_db")
        XCTAssertEqual(policy.outputGain, Float(pow(10.0, -6.0 / 20.0)), accuracy: 0.000_001)
        XCTAssertEqual(policy.fixedHeadroomDB, -6)
        XCTAssertEqual(policy.gainPolicySource, "environment_override")
        XCTAssertEqual(policy.gainPolicyIsEnvironmentOverride, true)
        XCTAssertNil(policy.configurationWarning)
    }

    func testRuntimeCMixerGainPolicyRejectsPositiveHeadroomDB() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.headroomDBEnvironmentKey: "3"
        ])

        XCTAssertEqual(policy.headroomPolicy, "default_runtime_headroom_db_fallback")
        XCTAssertEqual(policy.outputGain, RuntimeCMixerOutputPolicy.defaultPolicy.outputGain, accuracy: 0.000_001)
        XCTAssertEqual(policy.fixedHeadroomDB, RuntimeCMixerOutputPolicy.defaultHeadroomDB)
        XCTAssertEqual(policy.gainPolicySource, "default_fallback")
        XCTAssertEqual(policy.gainPolicyIsEnvironmentOverride, false)
        XCTAssertEqual(policy.configurationWarning, "invalid_runtime_headroom_db")
    }

    func testRuntimeCMixerGainPolicyFallsBackWhenGainAndHeadroomAreBothSet() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "0.5",
            RuntimeCMixerOutputPolicy.headroomDBEnvironmentKey: "-6"
        ])

        XCTAssertEqual(policy.headroomPolicy, "default_runtime_headroom_db_fallback")
        XCTAssertEqual(policy.outputGain, RuntimeCMixerOutputPolicy.defaultPolicy.outputGain, accuracy: 0.000_001)
        XCTAssertEqual(policy.fixedHeadroomDB, RuntimeCMixerOutputPolicy.defaultHeadroomDB)
        XCTAssertEqual(policy.gainPolicySource, "default_fallback")
        XCTAssertEqual(policy.gainPolicyIsEnvironmentOverride, false)
        XCTAssertEqual(policy.configurationWarning, "conflicting_runtime_gain_policy")
    }

    func testRuntimeCMixerUpdatePolicyDefaultsToExistingEpsilon() {
        let policy = RuntimeCMixerUpdatePolicy.resolve(environment: [:])

        XCTAssertEqual(policy.updateEpsilonPolicy, "default_runtime_update_epsilon")
        XCTAssertEqual(policy.updateEpsilon, RuntimeCMixerRenderCore.updateEpsilon, accuracy: 0.000_000_001)
        XCTAssertNil(policy.configurationWarning)
    }

    func testRuntimeCMixerUpdatePolicyParsesLocalDiagnosticOverride() {
        let policy = RuntimeCMixerUpdatePolicy.resolve(environment: [
            RuntimeCMixerUpdatePolicy.epsilonEnvironmentKey: "0"
        ])

        XCTAssertEqual(policy.updateEpsilonPolicy, "env_runtime_update_epsilon")
        XCTAssertEqual(policy.updateEpsilon, 0)
        XCTAssertNil(policy.configurationWarning)
    }

    func testRuntimeCMixerUpdatePolicyFallsBackForInvalidOverride() {
        let policy = RuntimeCMixerUpdatePolicy.resolve(environment: [
            RuntimeCMixerUpdatePolicy.epsilonEnvironmentKey: "-1"
        ])

        XCTAssertEqual(policy.updateEpsilonPolicy, "default_runtime_update_epsilon_fallback")
        XCTAssertEqual(policy.updateEpsilon, RuntimeCMixerRenderCore.updateEpsilon, accuracy: 0.000_000_001)
        XCTAssertEqual(policy.configurationWarning, "invalid_runtime_update_epsilon")
    }

    func testRuntimeCMixerSongEndTailPolicyDefaultsAndParsesEnvironment() {
        let defaultPolicy = RuntimeCMixerSongEndTailPolicy.resolve(environment: [:])
        let explicit = RuntimeCMixerSongEndTailPolicy.resolve(environment: [
            RuntimeCMixerSongEndTailPolicy.tailSecondsEnvironmentKey: "0.25"
        ])
        let invalid = RuntimeCMixerSongEndTailPolicy.resolve(environment: [
            RuntimeCMixerSongEndTailPolicy.tailSecondsEnvironmentKey: "not-a-duration"
        ])

        XCTAssertEqual(defaultPolicy.tailSeconds, 3)
        XCTAssertEqual(defaultPolicy.tailPolicy, "default_runtime_tail_seconds")
        XCTAssertEqual(defaultPolicy.tailFrames(sampleRate: 100), 300)
        XCTAssertEqual(explicit.tailSeconds, 0.25)
        XCTAssertEqual(explicit.tailPolicy, "env_runtime_tail_seconds")
        XCTAssertEqual(explicit.tailFrames(sampleRate: 100), 25)
        XCTAssertEqual(invalid.tailSeconds, 3)
        XCTAssertEqual(invalid.tailPolicy, "default_runtime_tail_seconds_fallback")
        XCTAssertEqual(invalid.configurationWarning, "invalid_runtime_tail_seconds")
    }

    @MainActor
    func testPlaybackAudioOutputFactoryDefaultsToCoreAudioCMixerBackend() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let output = PlaybackAudioOutputFactory.make(environment: [:], runtimeCMixerTraceWriter: traceWriter)
        let selectedSampleRate = traceWriter.events.first?.selectedRuntimeSampleRate ?? MixerRenderConfig.defaultSampleRate

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAction, "backend_selected")
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertNil(traceWriter.events.first?.backendFlagValue)
        XCTAssertNil(traceWriter.events.first?.fallbackReason)
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(traceWriter.events.first?.sampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.cMixerRuntimeSampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, false)
        XCTAssertEqual(traceWriter.events.first?.runtimeTailSeconds, 3)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryTreatsRetiredAVAudioFlagAsCoreAudioCMixerFallback() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let output = PlaybackAudioOutputFactory.make(
            environment: [RuntimeAudioBackendSelection.environmentKey: "av_audio"],
            runtimeCMixerTraceWriter: traceWriter
        )
        let selectedSampleRate = traceWriter.events.first?.selectedRuntimeSampleRate ?? MixerRenderConfig.defaultSampleRate

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAction, "backend_selected")
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.backendFlagValue, "av_audio")
        XCTAssertEqual(traceWriter.events.first?.fallbackReason, RuntimeAudioBackendSelection.retiredAVAudioFallbackReason)
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(traceWriter.events.first?.sampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.cMixerRuntimeSampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, false)
        XCTAssertEqual(traceWriter.events.first?.runtimeTailSeconds, 3)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryAppliesCMixerPoliciesForRetiredAVAudioFallback() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("retired-av-audio-capture-\(UUID().uuidString).wav")
        let output = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "av_audio",
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "0.5",
                RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
                RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "0.5"
            ],
            runtimeCMixerTraceWriter: traceWriter
        )

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.backendFlagValue, "av_audio")
        XCTAssertEqual(traceWriter.events.first?.fallbackReason, RuntimeAudioBackendSelection.retiredAVAudioFallbackReason)
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputGain, 0.5)
        XCTAssertEqual(traceWriter.events.first?.runtimeHeadroomPolicy, "env_runtime_gain")
        XCTAssertEqual(traceWriter.events.first?.runtimeDefaultHeadroomDB, -12)
        XCTAssertEqual(traceWriter.events.first?.runtimeGainPolicySource, "environment_override")
        XCTAssertEqual(traceWriter.events.first?.runtimeGainPolicyIsEnvironmentOverride, true)
        XCTAssertNil(traceWriter.events.first?.runtimeGainConfigurationWarning)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, true)
        XCTAssertEqual(traceWriter.events.first?.runtimeCapturePathName, captureURL.lastPathComponent)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureSeconds, 0.5)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryUsesExplicitPrimaryCMixerAlias() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let output = PlaybackAudioOutputFactory.make(
            environment: [RuntimeAudioBackendSelection.environmentKey: "c_mixer"],
            runtimeCMixerTraceWriter: traceWriter
        )
        let selectedSampleRate = traceWriter.events.first?.selectedRuntimeSampleRate ?? MixerRenderConfig.defaultSampleRate

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.backendFlagValue, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(traceWriter.events.first?.sampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.cMixerRuntimeSampleRate, selectedSampleRate)
        XCTAssertNotNil(traceWriter.events.first?.runtimeSampleRatePolicy)
        XCTAssertEqual(traceWriter.events.first?.channelCount, 2)
        XCTAssertEqual(traceWriter.events.first?.runtimeHeadroomPolicy, "default_runtime_headroom_db")
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputGain, RuntimeCMixerOutputPolicy.defaultPolicy.outputGain)
        XCTAssertEqual(traceWriter.events.first?.runtimeDefaultHeadroomDB, -12)
        XCTAssertEqual(traceWriter.events.first?.runtimeGainPolicySource, "default")
        XCTAssertEqual(traceWriter.events.first?.runtimeGainPolicyIsEnvironmentOverride, false)
        XCTAssertEqual(traceWriter.events.first?.runtimeAutoHeadroomEnabled, false)
        XCTAssertEqual(traceWriter.events.first?.runtimeFixedHeadroomDB, RuntimeCMixerOutputPolicy.defaultHeadroomDB)
        XCTAssertEqual(traceWriter.events.first?.runtimeUpdateEpsilon, RuntimeCMixerRenderCore.updateEpsilon)
        XCTAssertEqual(traceWriter.events.first?.runtimeUpdateEpsilonPolicy, "default_runtime_update_epsilon")
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, false)
        XCTAssertEqual(traceWriter.events.first?.runtimeTailSeconds, 3)
        XCTAssertEqual(traceWriter.events.first?.runtimeTailFrames, Int((selectedSampleRate * 3).rounded(.up)))
        XCTAssertEqual(traceWriter.events.first?.runtimeTailPolicy, "default_runtime_tail_seconds")
        let initializedEvent = traceWriter.events.first { $0.runtimeAction == "backend_initialized" }
        XCTAssertEqual(initializedEvent?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(initializedEvent?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(initializedEvent?.runtimeOutputHostRunning, false)
        XCTAssertEqual(initializedEvent?.runtimeOutputHostStartCount, 0)
        XCTAssertEqual(initializedEvent?.selectedRuntimeSampleRate, selectedSampleRate)
        XCTAssertEqual(initializedEvent?.cMixerRuntimeSampleRate, selectedSampleRate)
        XCTAssertEqual(initializedEvent?.cMixerRenderSampleRate, selectedSampleRate)
        XCTAssertEqual(initializedEvent?.cMixerRenderChannelCount, MixerRenderConfig.defaultChannelCount)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryUsesCoreAudioCMixerCompatibilityAlias() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let output = PlaybackAudioOutputFactory.make(
            environment: [RuntimeAudioBackendSelection.environmentKey: "c_mixer_coreaudio"],
            runtimeCMixerTraceWriter: traceWriter
        )
        let selectedSampleRate = traceWriter.events.first?.selectedRuntimeSampleRate ?? MixerRenderConfig.defaultSampleRate

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual((output as? PlaybackAudioBackendProviding)?.runtimeAudioBackend, .cMixerCoreAudio)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer_coreaudio")
        XCTAssertEqual(traceWriter.events.first?.backendFlagValue, "c_mixer_coreaudio")
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(traceWriter.events.first?.sampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.cMixerRuntimeSampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.channelCount, 2)
        XCTAssertEqual(traceWriter.events.first?.runtimeTailSeconds, 3)
        XCTAssertEqual(traceWriter.events.first?.runtimeTailFrames, Int((selectedSampleRate * 3).rounded(.up)))
        XCTAssertEqual(traceWriter.events.first?.runtimeTailPolicy, "default_runtime_tail_seconds")

        let initializedEvent = traceWriter.events.first { $0.runtimeAction == "backend_initialized" }
        XCTAssertEqual(initializedEvent?.runtimeAudioBackend, "c_mixer_coreaudio")
        XCTAssertEqual(initializedEvent?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(initializedEvent?.runtimeOutputHostRunning, false)
        XCTAssertEqual(initializedEvent?.runtimeOutputHostStartCount, 0)
        XCTAssertEqual(initializedEvent?.selectedRuntimeSampleRate, selectedSampleRate)
        XCTAssertEqual(initializedEvent?.cMixerRenderSampleRate, selectedSampleRate)
        XCTAssertEqual(initializedEvent?.cMixerRenderChannelCount, MixerRenderConfig.defaultChannelCount)
        XCTAssertEqual(initializedEvent?.audioFormatConversionLikely, false)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryRecordsSafeRouteLabelForRetiredAVAudioFallbackAndCMixerBackend() {
        let avTraceWriter = TestRuntimeCMixerTraceWriter()
        _ = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "av_audio",
                RuntimeCMixerDiagnosticEnvironment.routeLabelEnvironmentKey: "Bluetooth Route"
            ],
            runtimeCMixerTraceWriter: avTraceWriter
        )
        XCTAssertEqual(avTraceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(avTraceWriter.events.first?.fallbackReason, RuntimeAudioBackendSelection.retiredAVAudioFallbackReason)
        XCTAssertEqual(avTraceWriter.events.first?.audioOutputRouteLabel, "bluetooth-route")

        let cTraceWriter = TestRuntimeCMixerTraceWriter()
        _ = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerDiagnosticEnvironment.routeLabelEnvironmentKey: "Bluetooth Route"
            ],
            runtimeCMixerTraceWriter: cTraceWriter
        )
        XCTAssertEqual(cTraceWriter.events.first?.audioOutputRouteLabel, "bluetooth-route")
        XCTAssertEqual(
            cTraceWriter.events.first { $0.runtimeAction == "backend_initialized" }?.audioOutputRouteLabel,
            "bluetooth-route"
        )
    }

    @MainActor
    func testPlaybackAudioOutputFactoryAppliesExplicitCMixerRuntimeSampleRateOverride() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let output = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerSampleRateSelection.environmentKey: "48000"
            ],
            runtimeCMixerTraceWriter: traceWriter
        )

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.selectedRuntimeSampleRate, 48_000)
        XCTAssertEqual(traceWriter.events.first?.cMixerRuntimeSampleRate, 48_000)
        XCTAssertEqual(traceWriter.events.first?.runtimeSampleRatePolicy, "explicit_env")
        XCTAssertEqual(traceWriter.events.first?.runtimeSampleRateSource, "environment")
        XCTAssertNil(traceWriter.events.first?.runtimeSampleRateConfigurationWarning)
        let initializedEvent = traceWriter.events.first { $0.runtimeAction == "backend_initialized" }
        XCTAssertEqual(initializedEvent?.cMixerRenderSampleRate, 48_000)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryEnablesCaptureOnlyForCMixerBackendWithPath() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("vtx-c-runtime-capture-\(UUID().uuidString).wav")
        defer {
            try? FileManager.default.removeItem(at: captureURL)
        }
        let output = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
                RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "0.5"
            ],
            runtimeCMixerTraceWriter: traceWriter
        )
        let selectedSampleRate = traceWriter.events.first?.selectedRuntimeSampleRate ?? MixerRenderConfig.defaultSampleRate

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, true)
        XCTAssertEqual(traceWriter.events.first?.runtimeCapturePathName, captureURL.lastPathComponent)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureSampleRate, selectedSampleRate)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureChannelCount, MixerRenderConfig.defaultChannelCount)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureSeconds, 0.5)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureFrameLimit, Int((selectedSampleRate * 0.5).rounded(.up)))
        XCTAssertEqual(traceWriter.events.first?.runtimeCapturedFrameCount, 0)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureTruncated, false)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryReportsDebugStopSeparatelyFromCaptureSecondsForBothCMixerHosts() {
        for backendValue in ["c_mixer", "c_mixer_coreaudio"] {
            let traceWriter = TestRuntimeCMixerTraceWriter()
            let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("debug-stop-capture-\(backendValue)-\(UUID().uuidString).wav")
            _ = PlaybackAudioOutputFactory.make(
                environment: [
                    RuntimeAudioBackendSelection.environmentKey: backendValue,
                    RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
                    RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "0.5",
                    PlaybackDebugLaunchConfiguration.stopAfterSecondsEnvironmentKey: "2.0"
                ],
                runtimeCMixerTraceWriter: traceWriter
            )

            let selected = traceWriter.events.first
            XCTAssertEqual(selected?.runtimeAudioBackend, backendValue)
            XCTAssertEqual(selected?.runtimeCaptureSeconds, 0.5)
            XCTAssertEqual(selected?.debugStopAfterSeconds, 2.0)
            XCTAssertEqual(selected?.runtimeCaptureEnabled, true)
        }
    }

    func testRuntimeCMixerCaptureLimitDoesNotStopRenderingPlaybackAudio() {
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("capture-limit-\(UUID().uuidString).wav")
        let captureConfiguration = RuntimeCMixerCaptureConfiguration.resolve(environment: [
            RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
            RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "0.2"
        ])
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 10, channelCount: 1),
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            captureConfiguration: captureConfiguration
        )
        let sample = makePlaybackSample(pcm: [1, 1], baseSampleRate: 10, loopStart: 0, loopLength: 2, loopType: 1)
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))

        XCTAssertPCMEqual(renderRuntimePCM(core, frames: 2), [0, 1])
        let cappedSnapshot = core.snapshot()
        XCTAssertEqual(cappedSnapshot.capture.frameLimit, 2)
        XCTAssertEqual(cappedSnapshot.capture.capturedFrameCount, 2)
        XCTAssertTrue(cappedSnapshot.capture.truncated)

        XCTAssertPCMEqual(renderRuntimePCM(core, frames: 3), [1, 1, 1])
        let continuedSnapshot = core.snapshot()
        XCTAssertEqual(continuedSnapshot.currentFrame, 5)
        XCTAssertEqual(continuedSnapshot.activeVoiceCount, 1)
        XCTAssertEqual(continuedSnapshot.capture.capturedFrameCount, 2)
        XCTAssertTrue(continuedSnapshot.capture.truncated)
        XCTAssertFalse(continuedSnapshot.captureCapTriggeredPlaybackStop)
    }

    func testRuntimeCMixerTailFramesAreAddedToPlannedSongEnd() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 100, channelCount: 1),
            songEndTailPolicy: RuntimeCMixerSongEndTailPolicy(
                tailSeconds: 0.25,
                tailPolicy: "test_runtime_tail_seconds",
                configurationWarning: nil
            )
        )

        core.configureAdapterEventScheduleForTesting([], runtimeFrameOffset: 5, plannedSongEndFrame: 30)
        let snapshot = core.snapshot()

        XCTAssertEqual(snapshot.plannedSongEndFrame, 30)
        XCTAssertEqual(snapshot.plannedSongEndRuntimeFrame, 35)
        XCTAssertEqual(snapshot.runtimeTailSeconds, 0.25)
        XCTAssertEqual(snapshot.runtimeTailFrames, 25)
        XCTAssertEqual(snapshot.songEndStopFrame, 55)
        XCTAssertEqual(snapshot.songEndStopRuntimeFrame, 60)
    }

    func testRuntimeCMixerCaptureLongerThanSongEndDoesNotExtendPlayback() {
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("long-capture-\(UUID().uuidString).wav")
        let captureConfiguration = RuntimeCMixerCaptureConfiguration.resolve(environment: [
            RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
            RuntimeCMixerCaptureConfiguration.secondsEnvironmentKey: "10"
        ])
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 10, channelCount: 1),
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            captureConfiguration: captureConfiguration,
            songEndTailPolicy: RuntimeCMixerSongEndTailPolicy(
                tailSeconds: 0.2,
                tailPolicy: "test_runtime_tail_seconds",
                configurationWarning: nil
            )
        )
        let sample = makePlaybackSample(pcm: [1, 1], baseSampleRate: 10, loopStart: 0, loopLength: 2, loopType: 1)
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        core.configureAdapterEventScheduleForTesting([], runtimeFrameOffset: 0, plannedSongEndFrame: 2)

        XCTAssertPCMEqual(renderRuntimePCM(core, frames: 6), [0, 1, 1, 1, 0, 0])
        let snapshot = core.snapshot()

        XCTAssertEqual(snapshot.capture.frameLimit, 100)
        XCTAssertEqual(snapshot.capture.capturedFrameCount, 6)
        XCTAssertFalse(snapshot.capture.truncated)
        XCTAssertEqual(snapshot.runtimeFrameAtSongEndTailStop, 4)
        XCTAssertEqual(snapshot.activeVoiceCountAtTailStop, 1)
        XCTAssertEqual(snapshot.loadedVoiceCountAtTailStop, 1)
        XCTAssertEqual(snapshot.activeVoiceCount, 0)
        XCTAssertEqual(snapshot.loadedVoiceCount, 0)
        XCTAssertFalse(snapshot.captureCapTriggeredPlaybackStop)
    }

    func testRuntimeCMixerSongEndLifecycleDiagnosticsDetectSustainedVoicesAfterPlanEnd() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 10, channelCount: 1),
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: [1, 1], baseSampleRate: 10, loopStart: 0, loopLength: 2, loopType: 1)
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        core.configureAdapterEventScheduleForTesting([], runtimeFrameOffset: 0, plannedSongEndFrame: 2)

        XCTAssertPCMEqual(renderRuntimePCM(core, frames: 5), [0, 1, 1, 1, 1])
        let snapshot = core.snapshot()

        XCTAssertEqual(snapshot.plannedSongEndFrame, 2)
        XCTAssertEqual(snapshot.plannedSongEndRuntimeFrame, 2)
        XCTAssertEqual(snapshot.runtimeFrameAtPlannedSongEnd, 2)
        XCTAssertEqual(snapshot.eventQueueExhaustedFrame, 0)
        XCTAssertTrue(snapshot.eventQueueExhausted)
        XCTAssertEqual(snapshot.activeVoiceCountAtPlannedSongEnd, 1)
        XCTAssertEqual(snapshot.loadedVoiceCountAtPlannedSongEnd, 1)
        XCTAssertEqual(snapshot.activeVoiceCountAfterPlannedSongEnd, 1)
        XCTAssertEqual(snapshot.loadedVoiceCountAfterPlannedSongEnd, 1)
        XCTAssertEqual(snapshot.outputContinuesAfterPlannedSongEnd, true)
        XCTAssertEqual(snapshot.finalSustainedVoicesContinueAfterPlannedSongEnd, true)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryDisablesCaptureForCMixerBackendWhenFlagged() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("disabled-engine-capture-\(UUID().uuidString).wav")
        let output = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
                RuntimeCMixerDiagnosticEnvironment.disableCaptureEnvironmentKey: "1"
            ],
            runtimeCMixerTraceWriter: traceWriter
        )

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, false)
        XCTAssertNil(traceWriter.events.first?.runtimeCapturePathName)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryMinimalCallbackModeKeepsCMixerDefaultAndDisablesCapture() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("minimal-engine-capture-\(UUID().uuidString).wav")
        let output = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerCaptureConfiguration.pathEnvironmentKey: captureURL.path,
                RuntimeCMixerDiagnosticEnvironment.minimalCallbackEnvironmentKey: "1"
            ],
            runtimeCMixerTraceWriter: traceWriter
        )

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.runtimeMinimalCallbackMode, true)
        XCTAssertEqual(traceWriter.events.first?.runtimeCaptureEnabled, false)
    }

    @MainActor
    func testPlaybackAudioOutputFactoryTracesCMixerGainPolicyEnvironmentOverrides() {
        let gainTraceWriter = TestRuntimeCMixerTraceWriter()
        _ = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "0.5"
            ],
            runtimeCMixerTraceWriter: gainTraceWriter
        )

        XCTAssertEqual(gainTraceWriter.events.first?.runtimeHeadroomPolicy, "env_runtime_gain")
        XCTAssertEqual(gainTraceWriter.events.first?.runtimeOutputGain ?? 0, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(gainTraceWriter.events.first?.runtimeDefaultHeadroomDB, -12)
        XCTAssertEqual(gainTraceWriter.events.first?.runtimeGainPolicySource, "environment_override")
        XCTAssertEqual(gainTraceWriter.events.first?.runtimeGainPolicyIsEnvironmentOverride, true)
        XCTAssertNil(gainTraceWriter.events.first?.runtimeFixedHeadroomDB)

        let headroomTraceWriter = TestRuntimeCMixerTraceWriter()
        _ = PlaybackAudioOutputFactory.make(
            environment: [
                RuntimeAudioBackendSelection.environmentKey: "c_mixer",
                RuntimeCMixerOutputPolicy.headroomDBEnvironmentKey: "-6"
            ],
            runtimeCMixerTraceWriter: headroomTraceWriter
        )

        XCTAssertEqual(headroomTraceWriter.events.first?.runtimeHeadroomPolicy, "env_runtime_headroom_db")
        XCTAssertEqual(headroomTraceWriter.events.first?.runtimeOutputGain ?? 0, Float(pow(10.0, -6.0 / 20.0)), accuracy: 0.000_001)
        XCTAssertEqual(headroomTraceWriter.events.first?.runtimeDefaultHeadroomDB, -12)
        XCTAssertEqual(headroomTraceWriter.events.first?.runtimeGainPolicySource, "environment_override")
        XCTAssertEqual(headroomTraceWriter.events.first?.runtimeGainPolicyIsEnvironmentOverride, true)
        XCTAssertEqual(headroomTraceWriter.events.first?.runtimeFixedHeadroomDB, -6)
    }

    func testRuntimeCMixerCaptureBufferRecordsFramesInOrder() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ordered-capture-\(UUID().uuidString).wav")
        let configuration = RuntimeCMixerCaptureConfiguration(
            url: url,
            pathName: url.lastPathComponent,
            seconds: 1,
            secondsPolicy: "env_runtime_capture_seconds",
            configurationWarning: nil
        )
        let buffer = RuntimeCMixerCaptureBuffer(
            configuration: configuration,
            config: MixerRenderConfig(sampleRate: 4, channelCount: 2)
        )
        var first = [Float(0.1), -0.2, 0.3, -0.4]
        var second = [Float(0.5), -0.6]

        let firstSummary = first.withUnsafeMutableBufferPointer { pointer in
            buffer.capture(pointer, frameCount: 2, channelCount: 2)
        }
        let secondSummary = second.withUnsafeMutableBufferPointer { pointer in
            buffer.capture(pointer, frameCount: 1, channelCount: 2)
        }

        let capture = try XCTUnwrap(buffer.blockSnapshot())
        XCTAssertEqual(capture.snapshot.enabled, true)
        XCTAssertEqual(capture.snapshot.pathName, url.lastPathComponent)
        XCTAssertEqual(capture.snapshot.sampleRate, 4)
        XCTAssertEqual(capture.snapshot.channelCount, 2)
        XCTAssertEqual(capture.snapshot.capturedFrameCount, 3)
        XCTAssertEqual(capture.snapshot.truncated, false)
        XCTAssertEqual(capture.snapshot.outputPeak, 0.6, accuracy: 0.000_001)
        XCTAssertEqual(capture.snapshot.outputRMS, Float(sqrt(0.91 / 6.0)), accuracy: 0.000_001)
        XCTAssertPCMEqual(capture.block.interleavedPCM, [0.1, -0.2, 0.3, -0.4, 0.5, -0.6])
        let expectedFirstSummary = first.withUnsafeBufferPointer {
            RuntimeCMixerSampleSummary.summarize($0, frameCount: 2, channelCount: 2)
        }
        let expectedSecondSummary = second.withUnsafeBufferPointer {
            RuntimeCMixerSampleSummary.summarize($0, frameCount: 1, channelCount: 2)
        }
        XCTAssertEqual(firstSummary?.checksum, expectedFirstSummary.checksum)
        XCTAssertEqual(secondSummary?.checksum, expectedSecondSummary.checksum)
    }

    @MainActor
    func testCoreAudioCMixerBackendRenderForTestingUsesSharedRenderCore() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = RuntimeCMixerAudioEngine(
            backend: .cMixerCoreAudio,
            sampleRate: 100,
            channelCount: 1,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let sample = makePlaybackSample(pcm: [0.25, 0.5, 0.75, 1.0], baseSampleRate: 100)

        engine.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0))
        let output = engine.renderForTesting(frameCount: 4)

        XCTAssertPCMEqual(output, [0, 0.5, 0.75, 1])
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer_coreaudio")
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputHostType, "coreaudio_default_output_unit")
        XCTAssertEqual(traceWriter.events.last?.runtimeAudioBackend, "c_mixer_coreaudio")
    }

    func testRuntimeCMixerCaptureBufferRespectsFrameCapAndReportsTruncation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("truncated-capture-\(UUID().uuidString).wav")
        let configuration = RuntimeCMixerCaptureConfiguration(
            url: url,
            pathName: url.lastPathComponent,
            seconds: 0.03,
            secondsPolicy: "env_runtime_capture_seconds",
            configurationWarning: nil
        )
        let buffer = RuntimeCMixerCaptureBuffer(
            configuration: configuration,
            config: MixerRenderConfig(sampleRate: 100, channelCount: 1)
        )
        var output = [Float(0.25), 0.5, 0.75, 1.0, -1.25]

        _ = output.withUnsafeMutableBufferPointer { pointer in
            buffer.capture(pointer, frameCount: 5, channelCount: 1)
        }

        let capture = try XCTUnwrap(buffer.blockSnapshot())
        XCTAssertEqual(capture.snapshot.frameLimit, 3)
        XCTAssertEqual(capture.snapshot.capturedFrameCount, 3)
        XCTAssertEqual(capture.snapshot.truncated, true)
        XCTAssertEqual(capture.snapshot.clippingSampleCount, 0)
        XCTAssertEqual(capture.snapshot.overrangeSampleCount, 0)
        XCTAssertPCMEqual(capture.block.interleavedPCM, [0.25, 0.5, 0.75])
        buffer.reset()
        output[0] = -0.5
        _ = output.withUnsafeMutableBufferPointer { buffer.capture($0, frameCount: 3, channelCount: 1) }
        XCTAssertPCMEqual(try XCTUnwrap(buffer.blockSnapshot()).block.interleavedPCM, [-0.5, 0.5, 0.75])
        XCTAssertPCMEqual(capture.block.interleavedPCM, [0.25, 0.5, 0.75])
    }

    func testRuntimeCMixerCaptureWriterProducesValidPCM16WAV() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("capture-writer-\(UUID().uuidString).wav")
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        let configuration = RuntimeCMixerCaptureConfiguration(
            url: url,
            pathName: url.lastPathComponent,
            seconds: 1,
            secondsPolicy: "env_runtime_capture_seconds",
            configurationWarning: nil
        )
        let buffer = RuntimeCMixerCaptureBuffer(
            configuration: configuration,
            config: MixerRenderConfig(sampleRate: 100, channelCount: 2)
        )
        var output = [Float(0), 0.5, -0.5, 1.0]
        _ = output.withUnsafeMutableBufferPointer { pointer in
            buffer.capture(pointer, frameCount: 2, channelCount: 2)
        }
        let capture = try XCTUnwrap(buffer.blockSnapshot())

        let diagnostics = try RuntimeCMixerCaptureWAVWriter.write(capture)
        let wav = try parsePCM16WAV(Data(contentsOf: url))

        XCTAssertEqual(wav.sampleRate, 100)
        XCTAssertEqual(wav.channelCount, 2)
        XCTAssertEqual(wav.bitsPerSample, 16)
        XCTAssertEqual(wav.samples, [0, 16_384, -16_384, Int16.max])
        XCTAssertEqual(diagnostics.postGainPeak, 1)
        XCTAssertEqual(diagnostics.pcm16ClippingSampleCount, 1)
    }

    func testRuntimeCMixerAdapterEventPlanBuildsFromPlaybackSongFixture() {
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 256), baseSampleRate: 44_100)
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x01, effectParam: 0x02),
                    makePlaybackRow(index: 1, volumeColumn: 0x20),
                    makePlaybackRow(index: 2, effectType: 0x08, effectParam: 0xFF)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 3, bpm: 125)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 44_100)

        XCTAssertTrue(plan.generated)
        XCTAssertGreaterThan(plan.plannedEventCount, 0)
        XCTAssertTrue(plan.events.contains { event in
            if case .noteTrigger = event.action {
                return true
            }
            return false
        })
        XCTAssertTrue(plan.categories.contains("gain_pan_update"))
        XCTAssertTrue(plan.categories.contains("step_update"))
        XCTAssertTrue(plan.categories.contains("portamento_update"))
    }

    @MainActor
    func testEditablePlaybackSnapshotUsesRuntimeAdapterPlanWithoutDirectTriggers() {
        let sample = makePlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: Array(repeating: 0.25, count: 128),
            volume: 1,
            baseSampleRate: 100
        )
        var pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 4, channels: 1)
        pattern.rows[0][0] = XMPatternEventCell(
            note: 49,
            instrument: 1,
            volumeColumn: 0,
            effectType: 0,
            effectParam: 0
        )
        let document = BlankTrackerDocument(
            title: "Editable",
            songLength: 1,
            currentPosition: 0,
            restartPosition: 0,
            currentPatternIndex: 0,
            tempo: 25,
            speed: 1,
            orderTable: [0],
            selection: .default,
            instrumentPalette: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            patterns: [pattern]
        )
        let song = EditablePlaybackSongBuilder.build(from: document)
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )

        engine.load(song: song)
        engine.play(from: PlaybackStartContext(moduleTitle: document.title, songPosition: 0, patternIndex: 0, row: 0))

        let generatedPlan = audioOutput.configuredPlans.last(where: { $0.generated })
        let consumedContext = audioOutput.consumedContexts.first ?? nil
        XCTAssertEqual(generatedPlan?.plannedEventCount, 2)
        let generatedEvents = generatedPlan?.events ?? []
        XCTAssertEqual(generatedEvents.filter { if case .noteTrigger = $0.action { return true }; return false }.map(\.id), [0])
        let birthTargets = generatedEvents.compactMap { event -> PlaybackXMAudibleUpdate? in
            if case let .audibleTargetUpdate(target) = event.action { return target }
            return nil
        }
        XCTAssertEqual(birthTargets.map(\.eventIndex), [0])
        XCTAssertEqual(birthTargets.map(\.durationFrames), [0])
        XCTAssertEqual(audioOutput.consumedContexts.count, 1)
        XCTAssertEqual(consumedContext?.orderIndex, 0)
        XCTAssertEqual(consumedContext?.patternIndex, 0)
        XCTAssertEqual(consumedContext?.rowIndex, 0)
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)
        XCTAssertTrue(audioOutput.updatedControls.isEmpty)
        XCTAssertTrue(audioOutput.consumedPatternLoopRanges.allSatisfy { $0 == nil })
    }

    func testRuntimeCMixerAdapterEventPlanKeepsRepeatedLargeSampleSemantics() throws {
        var pcm = Array(repeating: Float(0.25), count: 8_192)
        pcm[128] = .infinity
        let sample = makePlaybackSample(pcm: pcm, baseSampleRate: 44_100)
        let rows = (0..<24).map { rowIndex in
            makePlaybackRow(index: rowIndex, note: 49, instrument: 1)
        }
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: rows],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 44_100)
        let noteTriggers = plan.events.compactMap { event -> SyntheticTrackerEvent? in
            if case let .noteTrigger(_, syntheticEvent, _) = event.action {
                return syntheticEvent
            }
            return nil
        }

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(plan.plannedEventCount, rows.count * 2)
        XCTAssertEqual(plan.categories, ["note_trigger", "replacement", "xm_audible_output_target"])
        XCTAssertEqual(plan.events.filter { if case .noteTrigger = $0.action { return true }; return false }.map(\.id), Array(0..<rows.count))
        let birthTargets = plan.events.compactMap { event -> PlaybackXMAudibleUpdate? in
            if case let .audibleTargetUpdate(target) = event.action { return target }
            return nil
        }
        XCTAssertEqual(birthTargets.map(\.eventIndex), Array(0..<rows.count))
        XCTAssertEqual(birthTargets.map(\.durationFrames), Array(repeating: 0, count: rows.count))
        XCTAssertEqual(noteTriggers.count, rows.count)
        for event in noteTriggers {
            XCTAssertEqual(event.sample.frameCount, pcm.count)
            XCTAssertEqual(event.sample.monoPCM[0], 0.25)
            XCTAssertEqual(event.sample.monoPCM[128], 0)
        }
    }

    func testRuntimeCMixerAdapterEventPlanOrdersSameFrameUpdatesBeforeTriggers() {
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 256), baseSampleRate: 100)
        let song = makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1)],
                3: [
                    PlaybackRow(index: 0, cells: [
                        PlaybackCell(note: 0, instrument: 0, volumeColumn: 0x20, effectType: 0, effectParam: 0),
                        PlaybackCell(note: 53, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
                    ])
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let sameFrameEvents = plan.events.filter { $0.scheduledFrame == 10 }
        let physicalEvents = sameFrameEvents.filter { if case .audibleTargetUpdate = $0.action { return false }; return true }
        let targets = sameFrameEvents.compactMap { event -> PlaybackXMAudibleUpdate? in
            if case let .audibleTargetUpdate(target) = event.action { return target }
            return nil
        }

        XCTAssertEqual(physicalEvents.map(\.primaryCategory), ["gain_pan_update", "note_trigger"])
        XCTAssertEqual(physicalEvents.map(\.channelIndex), [0, 1])
        XCTAssertEqual(physicalEvents.map(\.id), [2, 1])
        XCTAssertEqual(targets.map(\.channelIndex), [0, 1])
        XCTAssertEqual(targets.map(\.durationFrames), [1, 0])
    }

    func testRuntimeCMixerAdapterEventPlanUsesSelectedRuntimeSampleRateForFrames() {
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 256), baseSampleRate: 48_000)
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0),
                    makePlaybackRow(index: 1, note: 49, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let noteTrigger = plan.events.first { event in
            if case .noteTrigger = event.action {
                return true
            }
            return false
        }

        XCTAssertEqual(plan.sampleRate, 48_000)
        XCTAssertEqual(noteTrigger?.scheduledFrame, 4_800)
    }

    func testRuntimeCMixerAdapterEventPlanReportsPlannedSongEndFrameFromRuntimeTimeline() {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 3],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(plan.sampleRate, 100)
        XCTAssertEqual(plan.plannedSongEndFrame, 30)
        XCTAssertEqual(plan.plannedSongEndSeconds, 0.3)
    }

    func testRuntimeCMixerAdapterEventPlanTraversesGeneratedMultiPatternLoopBoundaryFixture() throws {
        let fixtureURL = try referenceXMFixtureURL("generated/multi-pattern-loop-boundary.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
        let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)

        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let noteTriggers = plan.events.compactMap { event -> (RuntimeCMixerAdapterEvent, PlaybackSongSyntheticEventMapping)? in
            guard case let .noteTrigger(_, _, mapping) = event.action else {
                return nil
            }
            return (event, mapping)
        }

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(plan.plannedEventCount, 6)
        XCTAssertEqual(noteTriggers.map { $0.0.id }, [0, 1, 2])
        XCTAssertEqual(noteTriggers.map { $0.0.scheduledFrame }, [0, 48, 96])
        let birthTargets = plan.events.compactMap { event -> PlaybackXMAudibleUpdate? in
            if case let .audibleTargetUpdate(target) = event.action { return target }
            return nil
        }
        XCTAssertEqual(birthTargets.map(\.scheduledFrame), [0, 48, 96])
        XCTAssertEqual(birthTargets.map(\.durationFrames), [0, 0, 0])
        XCTAssertEqual(noteTriggers.map { $0.0.categories }, [
            ["note_trigger"],
            ["note_trigger", "replacement"],
            ["note_trigger", "replacement"],
        ])
        XCTAssertEqual(plan.plannedSongEndFrame, 144)
        XCTAssertEqual(plan.plannedSongEndSeconds, 1.44)
        XCTAssertEqual(noteTriggers.map { $0.0.source }, [
            PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0),
            PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 0),
            PlaybackPosition(orderIndex: 2, patternIndex: 2, rowIndex: 0),
        ])
        XCTAssertEqual(noteTriggers.map { $0.1.note }, [49, 53, 56])
        XCTAssertEqual(noteTriggers.map { $0.1.instrumentIndex }, [1, 1, 1])
        XCTAssertEqual(noteTriggers.map { $0.1.sampleIndex }, [0, 0, 0])
    }

    func testRuntimeCMixerAdapterEventPlanSelectsPatternLoopRangeFromExistingGeneratedFixturePlan() throws {
        let fixtureURL = try referenceXMFixtureURL("generated/multi-pattern-loop-boundary.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
        let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)
        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let boundary = try XCTUnwrap(TestPlaybackPatternLoopTransportBoundaryResolver.boundary(
            containing: PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 2),
            in: song
        ))

        let rangeEvents = plan.testEvents(in: boundary.range)
        let noteTriggers = rangeEvents.compactMap { event -> (RuntimeCMixerAdapterEvent, PlaybackSongSyntheticEventMapping)? in
            guard case let .noteTrigger(_, _, mapping) = event.action else {
                return nil
            }
            return (event, mapping)
        }

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(plan.plannedEventCount, 6)
        XCTAssertEqual(plan.plannedSongEndFrame, 144)
        XCTAssertEqual(plan.events.map(\.scheduledFrame), [0, 0, 48, 48, 96, 96])
        XCTAssertEqual(rangeEvents.map(\.scheduledFrame), [48, 48])
        XCTAssertEqual(noteTriggers.map { $0.0.id }, [1])
        let birthTargets = rangeEvents.compactMap { event -> PlaybackXMAudibleUpdate? in
            if case let .audibleTargetUpdate(target) = event.action { return target }
            return nil
        }
        XCTAssertEqual(birthTargets.map(\.eventIndex), [1])
        XCTAssertEqual(birthTargets.map(\.durationFrames), [0])
        XCTAssertEqual(noteTriggers.map { $0.0.source }, [
            PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 0)
        ])
        XCTAssertEqual(noteTriggers.map { $0.1.note }, [53])
        XCTAssertEqual(boundary.adapterPlanStrategy, .existingPlanRange)
        XCTAssertTrue(boundary.requiresRuntimeAdapterPlan)
        XCTAssertFalse(boundary.usesTimerDrivenTriggers)
        XCTAssertFalse(boundary.clearsActiveVoicesAtBoundary)
    }

    func testRuntimeCMixerAdapterEventPlanBuildsProductionPatternLoopRangeFromExistingGeneratedFixturePlan() throws {
        let fixtureURL = try referenceXMFixtureURL("generated/multi-pattern-loop-boundary.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
        let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)
        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let playbackRange = try XCTUnwrap(song.patternLoopRange(containing: PlaybackPosition(
            orderIndex: 1,
            patternIndex: 1,
            rowIndex: 2
        )))

        let loopRange = try XCTUnwrap(plan.adapterEventLoopRange(for: playbackRange))

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(loopRange.playbackRange.orderIndex, 1)
        XCTAssertEqual(loopRange.playbackRange.patternIndex, 1)
        XCTAssertEqual(loopRange.plannedStartFrame, 48)
        XCTAssertEqual(loopRange.plannedEndFrame, 96)
        XCTAssertEqual(loopRange.frameCount, 48)
        XCTAssertEqual(loopRange.events.map(\.scheduledFrame), [48, 48])
        let physicalEvents = loopRange.events.filter { if case .noteTrigger = $0.action { return true }; return false }
        let birthTargets = loopRange.events.compactMap { event -> PlaybackXMAudibleUpdate? in
            if case let .audibleTargetUpdate(target) = event.action { return target }
            return nil
        }
        XCTAssertEqual(physicalEvents.map(\.id), [1])
        XCTAssertEqual(birthTargets.map(\.eventIndex), [1])
        XCTAssertEqual(birthTargets.map(\.durationFrames), [0])
        XCTAssertEqual(physicalEvents.map(\.source), [
            PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 0)
        ])
        XCTAssertEqual(loopRange.events.map(\.source), [
            PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 0),
            PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 0)
        ])
    }

    @MainActor
    func testRuntimeCMixerLoopOffPublicFixtureSchedulesOrdersZeroOneTwoOnce() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)

        harness.engine.load(song: song)
        harness.engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: false,
            timingSession: nil
        )
        _ = harness.audioEngine.renderForTesting(frameCount: 160)

        let addVoices = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(addVoices.map(\.plannedSourceOrderIndex), [0, 1, 2])
        XCTAssertEqual(addVoices.map(\.plannedSourcePatternIndex), [0, 1, 2])
        XCTAssertEqual(addVoices.map(\.plannedRuntimeFrame), [0, 48, 96])
        XCTAssertTrue(addVoices.allSatisfy { $0.runtimeEventSource == "offline_adapter_plan" })
    }

    @MainActor
    func testRuntimeCMixerPatternLoopFromOrderZeroRepeatsAdapterPlanRangeWithoutClearAll() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)

        harness.engine.load(song: song)
        harness.engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        _ = harness.audioEngine.renderForTesting(frameCount: 160)

        let addVoices = Array(harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }.prefix(4))
        XCTAssertEqual(addVoices.map(\.plannedSourceOrderIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedSourcePatternIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedRuntimeFrame), [0, 48, 96, 144])
        XCTAssertTrue(addVoices.allSatisfy { $0.runtimeEventSource == "offline_adapter_plan" })
        XCTAssertNil(harness.traceWriter.events.first { $0.runtimeAction == "note_trigger" })
        XCTAssertTrue(clearAllEventsAfterRenderStarted(in: harness.traceWriter.events).isEmpty)
    }

    @MainActor
    func testRuntimeCMixerPatternLoopFromOrderOneDoesNotAdvanceToOrderTwo() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)

        harness.engine.load(song: song)
        harness.engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 1, patternIndex: 1, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        _ = harness.audioEngine.renderForTesting(frameCount: 160)

        let addVoices = Array(harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }.prefix(4))
        XCTAssertEqual(addVoices.map(\.plannedSourceOrderIndex), [1, 1, 1, 1])
        XCTAssertEqual(addVoices.map(\.plannedSourcePatternIndex), [1, 1, 1, 1])
        XCTAssertEqual(addVoices.map(\.plannedRuntimeFrame), [0, 48, 96, 144])
        XCTAssertFalse(harness.traceWriter.events.contains { $0.plannedSourceOrderIndex == 2 })
        XCTAssertTrue(addVoices.allSatisfy { $0.runtimeEventSource == "offline_adapter_plan" })
        XCTAssertTrue(clearAllEventsAfterRenderStarted(in: harness.traceWriter.events).isEmpty)
    }

    @MainActor
    func testRuntimeCMixerEditableCurrentPatternLoopRepeatsMoreThanOnePass() throws {
        let sample = makePlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: [0.25, -0.25],
            volume: 1,
            baseSampleRate: 100
        )
        var pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 4, channels: 1)
        pattern.rows[0][0] = XMPatternEventCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
        let document = BlankTrackerDocument(
            title: BlankTrackerDocument.defaultTitle,
            songLength: 1,
            currentPosition: 0,
            restartPosition: 0,
            currentPatternIndex: 0,
            tempo: 25,
            speed: 1,
            orderTable: [0],
            selection: TrackerEditorSelection(selectedInstrument: 1, selectedSample: 1),
            instrumentPalette: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            patterns: [pattern]
        )
        let song = EditablePlaybackSongBuilder.build(from: document)
        let playbackRange = try XCTUnwrap(song.patternLoopRange(containing: PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0)))
        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let loopRange = try XCTUnwrap(plan.adapterEventLoopRange(for: playbackRange))
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)

        XCTAssertEqual(loopRange.frameCount, 40)

        harness.engine.load(song: song)
        harness.engine.play(
            from: PlaybackStartContext(moduleTitle: document.title, songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        _ = harness.audioEngine.renderForTesting(frameCount: 130)

        let addVoices = Array(harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }.prefix(4))
        XCTAssertEqual(addVoices.map(\.plannedSourceOrderIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedSourcePatternIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedSourceRowIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedRuntimeFrame), [0, 40, 80, 120])
        XCTAssertEqual(harness.engine.state.mode, .playing)
        XCTAssertTrue(addVoices.allSatisfy { $0.runtimeEventSource == "offline_adapter_plan" })
        XCTAssertTrue(clearAllEventsAfterRenderStarted(in: harness.traceWriter.events).isEmpty)
    }

    @MainActor
    func testRuntimeCMixerEditableLoopRefreshSchedulesNewNoteOnLaterPass() async throws {
        let initialSong = makeRuntimeEditablePatternLoopSong(notesByRow: [0: 49])
        let refreshedSong = makeRuntimeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51])
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 48_000,
            prewarmScheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler())
        defer { harness.engine.stop(); harness.engine.load(song: nil) }
        harness.engine.load(song: initialSong)
        harness.engine.play(
            from: PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        XCTAssertTrue(harness.audioEngine.hasRuntimeUserLoop)
        // The old 100-Hz fixture's 45 frames are 21,600 frames at 48 kHz.
        var rendered = 0
        while rendered < 21_600 {
            let count = min(4_096, 21_600 - rendered)
            _ = harness.audioEngine.renderForTesting(frameCount: count); rendered += count
        }
        harness.engine.requestEditablePatternLoopRefresh(song: refreshedSong)
        let deadline = Date(timeIntervalSinceNow: 5)
        var boundary: UInt64?
        while boundary == nil, Date() < deadline {
            switch harness.engine.userLoopRefreshStatusForTesting {
            case let .published(_, frame): boundary = frame
            case let .admitted(_, _, frame): boundary = frame
            case .refused: XCTFail("Compatible edit was refused"); return
            default: break
            }
            if boundary == nil {
                // Actual delivery must reach an active batch with a future safe boundary.
                // UI service never fabricates row visits or native admission.
                _ = harness.audioEngine.renderForTesting(frameCount: 512); rendered += 512
                harness.engine.advanceOneTick()
                try await Task.sleep(nanoseconds: 11_000_000)
            }
        }
        let admittedBoundary = try XCTUnwrap(boundary)
        XCTAssertGreaterThan(admittedBoundary, 21_600)
        let target = Int(admittedBoundary) + 4_801
        XCTAssertLessThan(rendered, target)
        while rendered < target {
            let count = min(512, target - rendered)
            _ = harness.audioEngine.renderForTesting(frameCount: count); rendered += count
        }
        harness.engine.advanceOneTick()
        XCTAssertTrue(harness.engine.state.isPlaying)
        XCTAssertEqual(harness.engine.song, refreshedSong)
        XCTAssertNil(harness.audioEngine.consumeRuntimeUserLoopFailure())
        XCTAssertTrue(clearAllEventsAfterRenderStarted(in: harness.traceWriter.events).isEmpty)
        // Native observations drain only after host quiescence, before reset.
        harness.engine.stop()
        let births = harness.traceWriter.events.compactMap(\.loopOccurrence).filter { $0.opcode == 0 }
        let initialBirth = try XCTUnwrap(births.first { $0.sourceRow == 0 && $0.plannedRuntimeFrame == 0 })
        let refreshedBirth = try XCTUnwrap(births.first {
            $0.sourceOrder == 0 && $0.sourcePattern == 0 && $0.sourceRow == 1 &&
                $0.plannedRuntimeFrame == admittedBoundary + 4_800
        })
        XCTAssertEqual(refreshedBirth.appliedRuntimeFrame, admittedBoundary + 4_800)
        XCTAssertEqual(refreshedBirth.disposition, 0)
        XCTAssertGreaterThan(refreshedBirth.scope.sourceGeneration, initialBirth.scope.sourceGeneration)
        XCTAssertEqual(refreshedBirth.scope.transportEpoch, initialBirth.scope.transportEpoch)
        XCTAssertEqual(refreshedBirth.targetBirth?.sourceGeneration, refreshedBirth.scope.sourceGeneration)
        XCTAssertFalse(births.contains { $0.sourceRow == 1 && $0.plannedRuntimeFrame < admittedBoundary })
    }

    @MainActor
    func testRuntimeCMixerLoadedModuleDerivedEditableCurrentPatternLoopRepeatsMoreThanOnePass() throws {
        let loadedPattern = XMPatternData(
            index: 2,
            rowCount: 4,
            channels: 1,
            rows: [
                [XMPatternEventCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)],
                [XMPatternEventCell.empty],
                [XMPatternEventCell.empty],
                [XMPatternEventCell.empty],
            ]
        )
        let metadata = ParsedModuleMetadata(
            type: "XM",
            title: "Loaded Module",
            version: "1.04",
            channels: 1,
            patterns: 1,
            instruments: 1,
            xmFlags: 0x0001,
            defaultTempo: 1,
            defaultBPM: 25,
            songLength: 1,
            restartPosition: 0,
            orderTable: [2],
            xmPatterns: [loadedPattern]
        )
        let sample = makePlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: [0.25, -0.25],
            volume: 1,
            baseSampleRate: 100
        )
        let loadedSong = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 4],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let beforeMetadata = metadata
        let beforeLoadedSong = loadedSong
        var document = try XCTUnwrap(BlankTrackerDocument.makeEditableCopyClearingSongData(
            from: metadata,
            playbackSong: loadedSong,
            selection: TrackerEditorSelection(selectedInstrument: 1, selectedSample: 1),
            sourcePatternIndex: 2
        ))

        XCTAssertTrue(document.enterNote(trackerKey: "z", octave: 4, row: 0, channel: 0))
        let editableSong = EditablePlaybackSongBuilder.build(from: document)
        let playbackRange = try XCTUnwrap(editableSong.patternLoopRange(containing: PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0)))
        let plan = RuntimeCMixerAdapterEventPlan.make(song: editableSong, sampleRate: 100)
        let loopRange = try XCTUnwrap(plan.adapterEventLoopRange(for: playbackRange))
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)

        XCTAssertEqual(metadata, beforeMetadata)
        XCTAssertEqual(loadedSong, beforeLoadedSong)
        XCTAssertEqual(loopRange.playbackRange.orderIndex, 0)
        XCTAssertEqual(loopRange.playbackRange.patternIndex, 0)
        XCTAssertEqual(loopRange.frameCount, 40)

        harness.engine.load(song: editableSong)
        harness.engine.play(
            from: PlaybackStartContext(moduleTitle: document.title, songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        _ = harness.audioEngine.renderForTesting(frameCount: 130)

        let addVoices = Array(harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }.prefix(4))
        XCTAssertEqual(addVoices.map(\.plannedSourceOrderIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedSourcePatternIndex), [0, 0, 0, 0])
        XCTAssertEqual(addVoices.map(\.plannedRuntimeFrame), [0, 40, 80, 120])
        XCTAssertTrue(addVoices.allSatisfy { $0.runtimeEventSource == "offline_adapter_plan" })
        XCTAssertTrue(clearAllEventsAfterRenderStarted(in: harness.traceWriter.events).isEmpty)
    }

    func testSampleTimePositionResolverMapsExactRowStartFrames() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowCounts: [2: 2, 3: 1],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let plan = try XCTUnwrap(RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100).plan)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)

        let first = try XCTUnwrap(resolver.position(atFrame: 0))
        let second = try XCTUnwrap(resolver.position(atFrame: 10))
        let third = try XCTUnwrap(resolver.position(atFrame: 20))

        XCTAssertEqual(first.source, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
        XCTAssertEqual(first.tickInRow, 0)
        XCTAssertEqual(second.source, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(second.tickInRow, 0)
        XCTAssertEqual(third.source, PlaybackPosition(orderIndex: 1, patternIndex: 3, rowIndex: 0))
        XCTAssertEqual(third.tickInRow, 0)
    }

#if DEBUG
    @MainActor
    func testRuntimeBackendKeepsSampleTimeResolverAcrossStopsAndRebuildsForNewPlan() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowCounts: [2: 2, 3: 1],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let backend = RuntimeCMixerAudioEngine(sampleRate: 100, startsOutputHostOnDemand: false)
        let first = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        backend.configureRuntimeAdapterEventPlan(first, generationMS: nil, timingSession: nil)
        XCTAssertEqual(backend.sampleTimePositionResolverBuildCountForTesting, 1)

        backend.stopAll()
        backend.resetRuntimeAdapterEventConsumption()
        XCTAssertEqual(backend.sampleTimePositionResolverBuildCountForTesting, 1)

        let laterOrigin = try XCTUnwrap(song.position(orderIndex: 1, rowIndex: 0))
        let second = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100, initialPosition: laterOrigin)
        backend.configureRuntimeAdapterEventPlan(second, generationMS: nil, timingSession: nil)
        XCTAssertEqual(backend.sampleTimePositionResolverBuildCountForTesting, 2)
    }
#endif

    func testSampleTimePositionResolverUsesSelectedRuntimeSampleRate() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 2],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let plan = try XCTUnwrap(RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000).plan)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)

        let first = try XCTUnwrap(resolver.position(atFrame: 4_799))
        let second = try XCTUnwrap(resolver.position(atFrame: 4_800))

        XCTAssertEqual(first.source, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
        XCTAssertEqual(first.tickInRow, 0)
        XCTAssertEqual(second.source, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(second.tickInRow, 0)
    }

    func testSampleTimePositionResolverMapsFramesInsideRowToTick() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 1],
            initialTiming: PlaybackTiming(speed: 2, bpm: 25)
        )
        let plan = try XCTUnwrap(RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100).plan)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)

        let firstTick = try XCTUnwrap(resolver.position(atFrame: 9))
        let secondTick = try XCTUnwrap(resolver.position(atFrame: 15))

        XCTAssertEqual(firstTick.source.rowIndex, 0)
        XCTAssertEqual(firstTick.tickInRow, 0)
        XCTAssertEqual(secondTick.source.rowIndex, 0)
        XCTAssertEqual(secondTick.tickInRow, 1)
        XCTAssertEqual(secondTick.frameOffsetInRow, 15)
    }

    func testRuntimeAdapterPlanUsesAccumulatedExactRowStartForPlannedTickFrames() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 2],
            initialTiming: PlaybackTiming(speed: 2, bpm: 11)
        )
        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        let context = AudioRuntimeTraceContext(orderIndex: 0, patternIndex: 2, rowIndex: 1, tickInRow: 1)
        let adaptedPlan = try XCTUnwrap(plan.plan)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: adaptedPlan)

        XCTAssertEqual(plan.plannedRowStartFrame(matching: context), 45)
        XCTAssertEqual(plan.plannedFrame(matching: context), 68)
        XCTAssertEqual(resolver.position(atFrame: 67)?.tickInRow, 0)
        XCTAssertEqual(resolver.position(atFrame: 68)?.tickInRow, 1)
    }

    func testSampleTimePositionResolverUsesFxxTimingChanges() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, effectType: 0x0F, effectParam: 0x02),
                    makePlaybackRow(index: 1),
                    makePlaybackRow(index: 2)
                ]
            ],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let plan = try XCTUnwrap(RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100).plan)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)

        let changedSpeedTick = try XCTUnwrap(resolver.position(atFrame: 10))
        let followingRow = try XCTUnwrap(resolver.position(atFrame: 20))

        XCTAssertEqual(changedSpeedTick.source.rowIndex, 0)
        XCTAssertEqual(changedSpeedTick.tickInRow, 1)
        XCTAssertEqual(changedSpeedTick.effectiveSpeed, 2)
        XCTAssertEqual(followingRow.source.rowIndex, 1)
        XCTAssertEqual(followingRow.tickInRow, 0)
    }

    @MainActor
    func testFxxFixtureRuntimeAppliesOfflineFramesAndFollowsSampleTimeWithoutTimerAdvances() throws {
        let fixtureURL = try referenceXMFixtureURL("generated/fxx-timing.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
        let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)
        let offlinePlan = PlaybackSongSyntheticAdapter.adapt(
            song, startOrderIndex: 0, orderCount: song.orders.count, sampleRate: 48_000
        )
        let runtimePlan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let expectedFrames = [
            0, 5_760, 8_640, 11_520, 13_920, 16_320, 21_120, 26_880,
            56_640, 172_890, 187_478, 190_301, 196_061, 198_461, 200_861, 205_661,
        ]
        XCTAssertEqual(offlinePlan.diagnostics.rowTiming.map(\.rowStartFrame), expectedFrames)
        XCTAssertEqual(runtimePlan.plan?.diagnostics.rowTiming, offlinePlan.diagnostics.rowTiming)
        let scheduler = SyntheticTrackerScheduler(config: offlinePlan.timingConfig)
        XCTAssertEqual(offlinePlan.pattern.events.map { scheduler.frame(for: $0) }, expectedFrames)
        let runtimeNotes = runtimePlan.events.filter {
            if case .noteTrigger = $0.action { return true }
            return false
        }
        XCTAssertEqual(runtimeNotes.map(\.scheduledFrame), expectedFrames)
        XCTAssertEqual(runtimePlan.plannedSongEndFrame, 210_461)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: offlinePlan)
        for row in offlinePlan.diagnostics.rowTiming {
            for tick in 0..<row.effectiveSpeed {
                let context = AudioRuntimeTraceContext(
                    orderIndex: row.source.orderIndex, patternIndex: row.source.patternIndex,
                    rowIndex: row.source.rowIndex, tickInRow: tick
                )
                let frame = try XCTUnwrap(runtimePlan.plannedFrame(matching: context))
                XCTAssertEqual(resolver.position(atFrame: frame)?.source, row.source)
                XCTAssertEqual(resolver.position(atFrame: frame)?.tickInRow, tick)
            }
        }

        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 48_000)
        harness.engine.load(song: song)
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        let timerPosition = try XCTUnwrap(harness.engine.currentPosition)
        var renderedFrames = 0
        for (rowIndex, frame) in expectedFrames.enumerated() {
            // Cross each row boundary inside a callback while the main-loop timer stays idle.
            while renderedFrames <= frame {
                let count = min(4_093, frame + 1 - renderedFrames)
                _ = harness.audioEngine.renderForTesting(frameCount: count)
                renderedFrames += count
            }
            let follow = try XCTUnwrap(harness.audioEngine.playbackFollowPosition(
                timerPosition: timerPosition, timerTickInRow: 0
            ))
            XCTAssertEqual(follow.source, .cMixerSampleTime)
            XCTAssertEqual(follow.position.rowIndex, rowIndex)
            XCTAssertEqual(follow.tickInRow, 0)
            XCTAssertEqual(follow.sampleTimeFrame, frame + 1)
        }
        XCTAssertEqual(harness.engine.currentPosition, timerPosition)
        let appliedNotes = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(appliedNotes.count, expectedFrames.count)
        for (rowIndex, pair) in zip(appliedNotes, expectedFrames).enumerated() {
            let (event, frame) = pair
            XCTAssertEqual(event.plannedEventFrame, frame)
            XCTAssertEqual(event.plannedRuntimeFrame, frame)
            XCTAssertEqual(event.eventAppliedFrame, UInt64(frame))
            XCTAssertEqual(event.plannedVsAppliedDelta, 0)
            XCTAssertEqual(event.cMixerSampleTimeRowIndex, rowIndex)
            XCTAssertEqual(event.cMixerSampleTimeTickInRow, 0)
            XCTAssertEqual(event.eventApplicationTiming, "exact_frame")
        }
    }

    @MainActor
    func testVolumeOwnershipKeepsQuietSampleGainUpdatesAndEnvelopeRuntimeOfflineIdentical() throws {
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 256), volume: 0.25, baseSampleRate: 100)
        let envelope = makePlaybackVolumeEnvelope(points: [
            PlaybackEnvelopePoint(tick: 0, value: 64),
            PlaybackEnvelopePoint(tick: 6, value: 32),
            PlaybackEnvelopePoint(tick: 18, value: 16),
        ], fadeout: 8_192)
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x50),
                makePlaybackRow(index: 1, effectType: 0x0C, effectParam: 0x10),
                makePlaybackRow(index: 2, volumeColumn: 0x30),
                makePlaybackRow(index: 3, effectType: 0x0A, effectParam: 0x02),
                makePlaybackRow(index: 4, effectType: 0x10, effectParam: 0x20),
                makePlaybackRow(index: 5, note: 97),
            ]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 3, bpm: 25)
        )
        let offline = PlaybackSongOfflineRenderer().render(PlaybackSongOfflineRenderRequest(
            song: song, config: MixerRenderConfig(sampleRate: 100, channelCount: 1), frames: 180
        ))
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        XCTAssertEqual(runtime.plan, offline.plan)
        XCTAssertEqual(offline.plan.pattern.events.first?.gain, 1)
        let planned = runtime.events.filter { if case .gainPanUpdate = $0.action { return true }; return false }
        let expectedGains: [Float] = [16 / 64, 32 / 64, 30 / 64, 28 / 64, 28 / 128]
        XCTAssertEqual(planned.map(\.scheduledFrame), [30, 60, 100, 110, 120])
        XCTAssertEqual(planned.map(\.syntheticTick), [0, 0, 1, 2, 0])
        for (event, gain) in zip(planned, expectedGains) {
            guard case let .gainPanUpdate(_, actualGain, _) = event.action else { return XCTFail("Expected gain update") }
            XCTAssertEqual(actualGain, gain)
        }
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)
        harness.engine.load(song: song)
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        var pcm = [Float]()
        while pcm.count < 180 {
            // Cross effect ticks within callbacks, including envelope progression and key-off fadeout.
            pcm += harness.audioEngine.renderForTesting(frameCount: min(17, 180 - pcm.count))
        }
        XCTAssertEqual(pcm, offline.block.interleavedPCM)
        XCTAssertGreaterThan(pcm[20], 0)
        XCTAssertLessThan(pcm[179], pcm[149])
        let applied = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_update_gain_pan_applied" }
        XCTAssertEqual(applied.count, expectedGains.count)
        for (actual, pair) in zip(applied, zip(planned, expectedGains)) {
            let (event, gain) = pair
            XCTAssertEqual(actual.plannedSourceRowIndex, event.source.rowIndex)
            XCTAssertEqual(actual.plannedSourceTickInRow, event.syntheticTick)
            XCTAssertEqual(actual.plannedEventFrame, event.scheduledFrame)
            XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
            XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
            XCTAssertEqual(actual.eventApplicationTiming, "exact_frame")
            XCTAssertEqual(try XCTUnwrap(actual.gainAfter), gain)
        }
    }

    @MainActor
    func testTremoloPlansAndAppliesIdenticalGainAtEveryRuntimeFrame() throws {
        let fixture = try referenceXMFixtureURL("generated/tremolo-effects.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixture.path)
        let publicSong = try PlaybackSongBuilder.build(from: metadata, modulePath: fixture.path)
        XCTAssertEqual(RuntimeCMixerAdapterEventPlan.make(song: publicSong, sampleRate: 48_000).plan,
                       PlaybackSongSyntheticAdapter.adapt(publicSong, startOrderIndex: 0, orderCount: 1, sampleRate: 48_000))
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 256), volume: 0.25, baseSampleRate: 100)
        let song = makePlaybackSong(orderPatternIndices: [2], patternRowsByIndex: [2: [
            makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30, effectType: 7, effectParam: 0x48),
            makePlaybackRow(index: 1),
            makePlaybackRow(index: 2, effectType: 7, effectParam: 0),
            makePlaybackRow(index: 3, effectType: 0x0C, effectParam: 0x20),
        ]], instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 6, bpm: 25))
        let offline = PlaybackSongOfflineRenderer().render(PlaybackSongOfflineRenderRequest(
            song: song, config: MixerRenderConfig(sampleRate: 100, channelCount: 1), frames: 240))
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)
        XCTAssertEqual(runtime.plan, offline.plan)
        let semantic = offline.diagnostics.voiceStateUpdates.filter { if case .tremolo = $0.command { return true }; return false }
        XCTAssertEqual(semantic.map(\.effectParam), [0x48, 0x48, 0x48, 0x48, 0x48, 0, 0, 0, 0, 0])
        for update in semantic {
            guard case let .tremolo(tick) = update.command else { return XCTFail("Missing tremolo semantics") }
            XCTAssertEqual(tick.baseVolume, 32)
            XCTAssertEqual(tick.sampleVolume, 0.25)
            XCTAssertEqual(update.gainAfter, Float(tick.outputVolume) / 64)
            XCTAssertEqual(tick.phaseAfter, (tick.phaseBefore + 4 * tick.speed) & 255)
        }
        let planned = runtime.events.filter { if case .gainPanUpdate = $0.action { return true }; return false }
        let volumes = [44, 54, 61, 63, 61, 54, 44, 32, 20, 32]
        XCTAssertEqual(planned.map(\.scheduledFrame), [20, 30, 40, 50, 130, 140, 150, 160, 170, 180])
        XCTAssertEqual(planned.map(\.syntheticTick), [2, 3, 4, 5, 1, 2, 3, 4, 5, 0])
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 100)
        harness.engine.load(song: song)
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        var pcm = [Float]()
        while pcm.count < 240 { pcm += harness.audioEngine.renderForTesting(frameCount: min(17, 240 - pcm.count)) }
        XCTAssertEqual(pcm, offline.block.interleavedPCM)
        XCTAssertEqual(pcm[119], 63 / 64) // The complete empty row retains the last output.
        let applied = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_update_gain_pan_applied" }
        XCTAssertEqual(applied.count, planned.count)
        for (actual, pair) in zip(applied, zip(planned, volumes)) {
            let (event, output) = pair
            let gain = Float(output) / 64
            guard case let .gainPanUpdate(_, plannedGain, _) = event.action else { return XCTFail("Expected gain update") }
            XCTAssertEqual(plannedGain, gain)
            XCTAssertEqual(actual.plannedSourceRowIndex, event.source.rowIndex)
            XCTAssertEqual(actual.plannedSourceTickInRow, event.syntheticTick)
            XCTAssertEqual(actual.effectParam, event.effectParam.map { String(format: "%02X", $0) })
            XCTAssertEqual(actual.plannedEventFrame, event.scheduledFrame)
            XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
            XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
            XCTAssertEqual(actual.eventApplicationTiming, "exact_frame")
            XCTAssertEqual(actual.gainAfter, gain)
        }
    }

    @MainActor
    func test600MemoryFixturePlansAndAppliesIdenticalGainAtEveryRuntimeFrame() throws {
        let fixture = try referenceXMFixtureURL("generated/effect-memory.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let end = try XCTUnwrap(runtime.plannedSongEndFrame)
        XCTAssertEqual(end, 88320)
        let offline = PlaybackSongOfflineRenderer().render(PlaybackSongOfflineRenderRequest(
            song: song, config: MixerRenderConfig(sampleRate: 48_000, channelCount: 1), frames: end))
        XCTAssertEqual(runtime.plan, offline.plan)
        let slides = offline.diagnostics.voiceStateUpdates.filter { if case .effect6xyVolumeSlide = $0.command { return true }; return false }
        XCTAssertEqual(slides.filter(\.effectMemoryReused).count, 52)
        XCTAssertTrue(slides.allSatisfy { $0.syntheticTick > 0 })
        // Instrument-only defaults on the same 600 cell are valid tick-zero
        // writes; only the independent slide component must wait until tick 1.
        XCTAssertTrue(runtime.events.filter {
            $0.categories.contains("gain_pan_update") && $0.categories.contains("vibrato_volume_slide_6xy")
        }
            .allSatisfy { $0.syntheticTick > 0 })
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 48_000)
        harness.engine.load(song: song)
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        var rendered = 0
        while rendered < end {
            let count = min(4093, end - rendered)
            let actual = harness.audioEngine.renderForTesting(frameCount: count)
            let expected = offline.block.interleavedPCM[rendered..<(rendered + count)]
            XCTAssertEqual(actual.count, expected.count)
            // Replacement ramps overlap three voices; summation order can differ by a Float ulp.
            XCTAssertLessThanOrEqual(zip(actual, expected).map { abs($0 - $1) }.max() ?? 0, 1e-7)
            rendered += count
        }
        for update in slides {
            XCTAssertFalse(update.effectMemoryDeferred)
            let parameter = update.memorySource?.effectParam ?? update.effectParam ?? 0
            let before = try XCTUnwrap(update.effectiveVolumeBefore)
            let after = try XCTUnwrap(update.effectiveVolumeAfter)
            let delta = parameter >> 4 > 0 ? Int(parameter >> 4) : -Int(parameter & 15)
            XCTAssertEqual(after, min(64, max(0, before + delta)))
            XCTAssertEqual(update.gainAfter, Float(after) / 64)
            let events = runtime.events.filter {
                $0.source == update.source && $0.channelIndex == update.channelIndex &&
                $0.syntheticTick == update.syntheticTick && $0.categories.contains("gain_pan_update")
            }
            XCTAssertEqual(events.count, before == after ? 0 : 1)
            guard let planned = events.first else { continue }
            XCTAssertEqual(planned.scheduledFrame, update.scheduledFrame)
            XCTAssertEqual(planned.scheduledFrame, offline.diagnostics.rowTiming[update.syntheticRow].rowStartFrame + update.syntheticTick * 960)
            XCTAssertEqual(planned.categories.contains("effect_memory_reused"), update.effectMemoryReused)
            let applications = harness.traceWriter.events.filter { $0.plannedEventID == planned.id }
            let actual = try XCTUnwrap(applications.first)
            XCTAssertEqual(applications.count, 1)
            XCTAssertEqual(actual.effectParam, update.effectParam.map { String(format: "%02X", $0) })
            XCTAssertEqual(actual.plannedSourceRowIndex, update.source.rowIndex)
            XCTAssertEqual(actual.plannedSourceTickInRow, update.syntheticTick)
            XCTAssertEqual(actual.plannedEventFrame, update.scheduledFrame)
            XCTAssertEqual(actual.eventAppliedFrame, UInt64(update.scheduledFrame))
            XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
            XCTAssertEqual(actual.gainAfter, update.gainAfter)
            XCTAssertEqual(actual.runtimeAction, "c_mixer_update_gain_pan_applied")
            // Existing gain-before-pitch ordering is safe: both updates precede this frame's audio.
            if let pitch = runtime.events.first(where: {
                $0.source == update.source && $0.channelIndex == update.channelIndex &&
                $0.syntheticTick == update.syntheticTick && $0.categories.contains("step_update")
            }) {
                XCTAssertLessThan(planned.id, pitch.id)
                let appliedPitch = try XCTUnwrap(harness.traceWriter.events.first { $0.plannedEventID == pitch.id })
                XCTAssertEqual(appliedPitch.eventAppliedFrame, actual.eventAppliedFrame)
            }
        }
    }

    @MainActor
    func testAmigaVibratoFixtureDeliversZeroHoldResumeAndAdvancingFollow() throws {
        let fixture = try referenceXMFixtureURL("generated/amiga-vibrato.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        let config = MixerRenderConfig(sampleRate: 48_000, channelCount: 1)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let end = try XCTUnwrap(runtime.plannedSongEndFrame)
        let offline = PlaybackSongOfflineRenderer().render(PlaybackSongOfflineRenderRequest(song: song, config: config, frames: end))
        XCTAssertEqual(runtime.plan, offline.plan)
        let semantics = offline.diagnostics.vibratoEffects
        let planned = runtime.events.filter { $0.categories.contains("vibrato_update") }
        XCTAssertEqual(planned.count, semantics.reduce(0) { $0 + $1.stepUpdates.count })
        for diagnostic in semantics {
            XCTAssertTrue(diagnostic.applied)
            let base = diagnostic.source.rowIndex < 25 ? 1706 : 119 // FT2 lookup, sample finetune +8.
            for update in diagnostic.stepUpdates {
                let period = try XCTUnwrap(update.amigaPeriodAfter)
                if let tick = update.vibrato {
                    XCTAssertEqual(period, Double((base + tick.signedReferenceDelta) & 65535) * 4)
                }
                let event = try XCTUnwrap(planned.first { $0.source == diagnostic.source && $0.syntheticTick == update.syntheticTick })
                guard case let .stepUpdate(_, step) = event.action else { return XCTFail("Missing pitch event") }
                XCTAssertEqual(step, PlaybackSongSyntheticAdapter.playbackStep(amigaPeriod: period, baseSampleRate: 8363, outputSampleRate: 48000)!, accuracy: 1e-12)
                XCTAssertEqual(event.scheduledFrame, diagnostic.source.rowIndex * 5760 + update.syntheticTick * 960)
            }
        }
        let zero = try XCTUnwrap(planned.first { if case .stepUpdate(_, 0) = $0.action { return true }; return false })
        XCTAssertEqual(zero.source.rowIndex, 27)
        XCTAssertEqual(zero.syntheticTick, 3)
        XCTAssertEqual(zero.scheduledFrame, 158400)
        guard case let .stepUpdate(activeEvent, _) = zero.action else { return XCTFail("Missing zero step") }
        let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
        core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 48000)
        harness.engine.load(song: song)
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        let timerPosition = try XCTUnwrap(harness.engine.currentPosition)
        var rendered = 0
        var frozenPosition: Double?
        for boundary in [158400, 158401, 159359, 159360, 159361, end] {
            while rendered < boundary {
                let count = min(4093, boundary - rendered)
                let pcm = renderRuntimePCM(core, frames: count)
                XCTAssertEqual(pcm, harness.audioEngine.renderForTesting(frameCount: count))
                XCTAssertEqual(pcm, Array(offline.block.interleavedPCM[rendered..<(rendered + count)]))
                rendered += count
            }
            if boundary == 158400 { frozenPosition = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: activeEvent)).samplePosition }
            let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: activeEvent))
            if (158401...159360).contains(boundary) {
                XCTAssertTrue(voice.active)
                XCTAssertEqual(voice.sampleStep, 0)
                XCTAssertEqual(voice.samplePosition, frozenPosition)
            }
            if boundary == 159361 {
                XCTAssertTrue(voice.active)
                XCTAssertGreaterThan(voice.sampleStep, 0)
                XCTAssertEqual(voice.samplePosition, (try XCTUnwrap(frozenPosition) + voice.sampleStep).truncatingRemainder(dividingBy: 256), accuracy: 1e-10)
            }
            XCTAssertEqual(harness.audioEngine.snapshotForTesting().renderedFrameCount, UInt64(boundary))
            if boundary < end {
                let follow = try XCTUnwrap(harness.audioEngine.playbackFollowPosition(timerPosition: timerPosition, timerTickInRow: 0))
                XCTAssertEqual(follow.source, .cMixerSampleTime)
                XCTAssertEqual(follow.sampleTimeFrame, boundary)
                XCTAssertEqual(follow.position, PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: boundary / 5760))
                XCTAssertEqual(follow.tickInRow, (boundary % 5760) / 960)
            }
        }
        XCTAssertEqual(harness.engine.currentPosition, timerPosition)
        let consumed = harness.traceWriter.events.filter { $0.adapterEventCategory == "step_update" }
        XCTAssertEqual(consumed.count, planned.count)
        for event in planned {
            let actual = try XCTUnwrap(consumed.first { $0.plannedEventID == event.id })
            guard case let .stepUpdate(_, step) = event.action else { return XCTFail("Missing pitch event") }
            XCTAssertEqual(actual.plannedSourceRowIndex, event.source.rowIndex)
            XCTAssertEqual(actual.plannedSourceTickInRow, event.syntheticTick)
            XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
            XCTAssertEqual(actual.plannedEventFrame, event.scheduledFrame)
            XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
            XCTAssertEqual(try XCTUnwrap(actual.sampleStepAfter), step, accuracy: 1e-12)
            if event.id == zero.id || event.scheduledFrame == 159360 {
                XCTAssertEqual(actual.runtimeAction, "c_mixer_update_step_applied")
            }
        }
    }

    @MainActor
    func testHxyChannelTurnTargetsHaveExactRuntimeFramesAndPCMAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "global-volume-slide-timing.xm")
    }

    @MainActor
    func testH00MemoryReplayHasExactRuntimeFramesAndPCMAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "global-volume-slide-memory.xm")
    }

    @MainActor
    func testGxxHeldPublicationsHaveExactRuntimeFramesAndPCMAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "global-volume-publication.xm")
    }

    @MainActor
    func testCold500HeldPublicationMatchesRuntimeCoreAndEngineAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "cold-500-local-publication.xm")
    }

    @MainActor
    func testFineVolumeMemoryMatchesRuntimeCoreAndEngineAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "fine-volume-directional-memory.xm")
    }

    @MainActor
    func testFinePitchMemoryMatchesRuntimeCoreAndEngineAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "fine-pitch-directional-memory.xm")
    }

    @MainActor
    func testExtraFinePitchMemoryFixtureWholeOfflineRuntimeParityAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "extra-fine-pitch-directional-memory.xm")
    }

    @MainActor
    func testRxyNibbleMemoryReplayMatchesExplicitWholeWindowAndRuntimeAtBothRates() throws {
        let mixedParameters: [[UInt8]] = [[0x90, 0x90], [0x03, 0], [0, 0x03], [0, 0x90], [0x13, 0], [0, 0]]
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: (0..<257).map { Float($0) / 4096 - 1 / 32 }, volume: 0.5,
            relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 257, loopType: 1)
        let mixedExplicit: [[UInt8]] = [[0x90, 0x90], [0x93, 0x90], [0x93, 0x93], [0x93, 0x93], [0x13, 0x93], [0x13, 0x93]]
        let scalingModes: [UInt8] = [0x60, 0x70, 0xE0, 0xF0]
        var pairs: [(UInt8, UInt8)] = [(0x93, 0), (0x93, 0x03), (0x93, 0x90), (0x13, 0)]
        for mode in scalingModes {
            let positive = mode | 3
            pairs.append((mode, UInt8(0)))
            pairs.append((positive, UInt8(0)))
            pairs.append((positive, UInt8(3)))
            pairs.append((positive, mode))
        }
        let seeded = pairs.map { seed, replay in
            ([[seed, seed]] + Array(repeating: [replay, replay], count: 5), Array(repeating: [seed, seed], count: 6))
        }
        let cold: [[UInt8]] = [[0x90, 0], [0, 0x90], [0x90, 0x90], [0, 0], [0x90, 0], [0, 0]]
        for (parameters, explicitParameters) in [(mixedParameters, mixedExplicit)] + seeded + [(cold, [[0x90, 0], [0x90, 0x90], [0x90, 0x90], [0x90, 0x90], [0x90, 0x90], [0x90, 0x90]])] {
            let rows = parameters.enumerated().map { row, values in
                PlaybackRow(index: row, cells: values.enumerated().map { channel, parameter in
                    let note = (row == 0 && channel == 1) || (row == 2 && channel == 0)
                    return PlaybackCell(note: note ? 49 : 0, instrument: note ? 1 : 0,
                        volumeColumn: 0, effectType: 27, effectParam: parameter)
                })
            }
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: rows],
                instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 6, bpm: 125))
            // The explicit control isolates memory replay from existing source-retirement behavior.
            let explicitRows = rows.enumerated().map { row, original in
                PlaybackRow(index: row, cells: original.cells.enumerated().map { channel, cell in
                    PlaybackCell(note: cell.note, instrument: cell.instrument, volumeColumn: cell.volumeColumn,
                        effectType: cell.effectType, effectParam: explicitParameters[row][channel])
                })
            }
            let explicitSong = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: explicitRows],
                instrumentsByIndex: song.instrumentsByIndex, initialTiming: song.initialTiming)
            for rate in [44_100.0, 48_000] {
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let explicit = RuntimeCMixerAdapterEventPlan.make(song: explicitSong, sampleRate: rate)
                XCTAssertEqual(runtime.plan?.pattern.events, explicit.plan?.pattern.events)
                // Raw command/memory provenance differs; source identity, ordering and actions do not.
                for (left, right) in zip(runtime.events, explicit.events) {
                    XCTAssertEqual([left.id, left.channelIndex, left.syntheticTick, left.scheduledFrame, left.activeEventIndex ?? -1],
                        [right.id, right.channelIndex, right.syntheticTick, right.scheduledFrame, right.activeEventIndex ?? -1])
                    XCTAssertEqual(left.source, right.source)
                    XCTAssertEqual(left.categories, right.categories)
                    if case let .noteTrigger(_, _, a) = left.action, case let .noteTrigger(_, _, b) = right.action {
                        XCTAssertEqual([Int(a.note), a.instrumentIndex, a.sampleIndex], [Int(b.note), b.instrumentIndex, b.sampleIndex])
                    } else { XCTAssertEqual(left.action, right.action) }
                }
                XCTAssertEqual(runtime.events.count, explicit.events.count)
                let end = try XCTUnwrap(runtime.plannedSongEndFrame)
                let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: end)
                let renderer = PlaybackSongOfflineRenderer(), offline = renderer.render(request)
                XCTAssertEqual(runtime.plan, offline.plan)
                let explicitOffline = renderer.render(.init(song: explicitSong, config: config, frames: end))
                XCTAssertEqual(offline.block.interleavedPCM, explicitOffline.block.interleavedPCM)
                XCTAssertEqual(offline.sameChannelVoiceLifetime, explicitOffline.sameChannelVoiceLifetime)
                for rows in [1, 2, 3] {
                    let windowed = renderer.renderWindowed(request, windowRows: rows)
                    XCTAssertEqual(windowed.plan.diagnostics.retriggerEffects, offline.plan.diagnostics.retriggerEffects)
                    assertFixturePCMEqual(windowed.block.interleavedPCM, offline.block.interleavedPCM[...])
                    let explicitWindow = renderer.renderWindowed(.init(song: explicitSong, config: config, frames: end), windowRows: rows)
                    XCTAssertEqual(windowed.block.interleavedPCM, explicitWindow.block.interleavedPCM)
                }
                XCTAssertTrue(offline.diagnostics.retriggerEffects.filter { $0.retriggerIntervalTicks == 0 }.allSatisfy {
                    !$0.deferred && $0.invocations.allSatisfy { !$0.gated && $0.fired }
                })
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                let explicitCore = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                explicitCore.configureAdapterEventScheduleForTesting(explicit.events, runtimeFrameOffset: 0)
                // Replay and explicit parameters retain identical semantics through the same native tails.
                var frame = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic](), explicitApplied = applied
                while frame < end {
                    let count = min(4093, end - frame), pcm = renderRuntimePCM(core, frames: min(4093, end - frame))
                    XCTAssertEqual(pcm, renderRuntimePCM(explicitCore, frames: count))
                    assertFixturePCMEqual(pcm, offline.block.interleavedPCM[frame..<(frame + count)])
                    applied += core.drainAppliedAdapterEventDiagnostics()
                    explicitApplied += explicitCore.drainAppliedAdapterEventDiagnostics(); frame += count
                }
                XCTAssertEqual(applied.map(\.appliedFrame), explicitApplied.map(\.appliedFrame))
                XCTAssertEqual(core.snapshot().rampDownStartCount, explicitCore.snapshot().rampDownStartCount)
                XCTAssertEqual(core.snapshot().rampDownCompletionCount, explicitCore.snapshot().rampDownCompletionCount)
                XCTAssertEqual(core.snapshot().abruptRampDownStopCount, 0)
                XCTAssertEqual(explicitCore.snapshot().abruptRampDownStopCount, 0)
                XCTAssertTrue(explicitApplied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.map(\.event), runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end })
                XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
            }
        }
    }

    @MainActor
    func testRxySemanticCarryMatchesRuntimeDeliveryIncludingRetirementWindows() throws {
        let fixture = try referenceXMFixtureURL("generated/rxy-counter-timing-carry.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for rate in [44_100.0, 48_000] {
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let end = try XCTUnwrap(runtime.plannedSongEndFrame)
            let request = PlaybackSongOfflineRenderRequest(song: song, orderCount: song.orders.count, config: config, frames: end)
            let renderer = PlaybackSongOfflineRenderer(), offline = renderer.render(request)
            XCTAssertEqual(runtime.plan, offline.plan)
            for (row, volume) in [(8, 22), (9, 14)] {
                XCTAssertEqual(offline.diagnostics.retriggerEffects.first {
                    $0.source.orderIndex == 0 && $0.source.rowIndex == row + 21
                }?.volumeValuesAfter, [volume])
            }
            for rows in [1, 2, 3, 5] {
                let window = renderer.renderWindowed(request, windowRows: rows)
                XCTAssertEqual(window.plan, offline.plan)
                assertFixturePCMEqual(window.block.interleavedPCM, offline.block.interleavedPCM[...])
            }
            // Explicit retriggers now preserve the same outgoing native retirement as live playback.
            let retirementFrames = Set(offline.diagnostics.retriggerEffects.flatMap {
                $0.replacementFrames ?? Array($0.retriggerFrames.prefix($0.replacedEventIndices.count))
            })
            XCTAssertFalse(retirementFrames.isEmpty)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: rate)
            harness.engine.load(song: song); harness.engine.play(from: nil)
            defer { harness.engine.stop() }
            var rendered = 0, outsideMaximum: Float = 0, insideMaximum: Float = 0
            var applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            while rendered < end {
                let count = min(4093, end - rendered), pcm = renderRuntimePCM(core, frames: min(4093, end - rendered))
                assertFixturePCMEqual(harness.audioEngine.renderForTesting(frameCount: count), pcm[...])
                applied += core.drainAppliedAdapterEventDiagnostics()
                for offset in 0..<count {
                    let frame = rendered + offset
                    let difference = abs(pcm[offset] - offline.block.interleavedPCM[frame])
                    if (0..<Int(rate * 0.005)).contains(where: { retirementFrames.contains(frame - $0) }) {
                        insideMaximum = max(insideMaximum, difference)
                    } else { outsideMaximum = max(outsideMaximum, difference) }
                }
                rendered += count
            }
            XCTAssertLessThanOrEqual(insideMaximum, 1e-7)
            XCTAssertLessThanOrEqual(outsideMaximum, 1e-7, "New PCM difference outside retirement windows at \(rate)")
            XCTAssertEqual(core.snapshot().abruptRampDownStopCount, 0)
            XCTAssertEqual(applied.map(\.event), runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end })
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 && $0.appliedFrame == UInt64($0.event.scheduledFrame) })
            for event in runtime.events where event.scheduledFrame < end {
                switch event.action {
                case .noteTrigger, .gainPanUpdate, .stepUpdate, .noteCut:
                    let delivered = try XCTUnwrap(harness.traceWriter.events.first { $0.plannedEventID == event.id && $0.eventAppliedFrame != nil })
                    XCTAssertEqual(delivered.plannedVsAppliedDelta, 0)
                    XCTAssertEqual(delivered.eventAppliedFrame, UInt64(event.scheduledFrame))
                default: break
                }
            }
        }
    }

    func testRxyAndE9RetirementMatchRuntimeAtBothRates() throws {
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: (0..<257).map { Float($0) / 4096 - 1 / 32 }, volume: 0.5,
            relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 257, loopType: 1)
        for rate in [44_100.0, 48_000] {
            var offlineControls = [[Float]](), runtimeControls = [[Float]]()
            for (command, parameter): (UInt8, UInt8) in [(27, 3), (14, 0x92)] {
                let rows = (0..<5).map { row in makePlaybackRow(index: row, note: row == 0 ? 49 : 0,
                    instrument: row == 0 ? 1 : 0, effectType: row == 0 ? 0 : command, effectParam: row == 0 ? 0 : parameter) }
                let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: rows],
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                    initialTiming: .init(speed: 3, bpm: 125))
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let end = try XCTUnwrap(runtime.plannedSongEndFrame)
                let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, frames: end))
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float]()
                while pcm.count < end { pcm += renderRuntimePCM(core, frames: min(4093, end - pcm.count)) }
                offlineControls.append(offline.block.interleavedPCM); runtimeControls.append(pcm)
                let starts = offline.diagnostics.retriggerEffects.flatMap(\.retriggerFrames)
                assertFixturePCMEqual(pcm, offline.block.interleavedPCM[...])
                XCTAssertEqual(offline.sameChannelVoiceLifetime.replacementEvents.map(\.replacementFrame), starts)
                XCTAssertEqual(offline.sameChannelVoiceLifetime.replacementEvents.map(\.completionFrame),
                    starts.map { $0 + Int(rate * 0.005) })
                XCTAssertEqual(core.snapshot().rampDownStartCount, 4)
                XCTAssertEqual(core.snapshot().rampDownCompletionCount, 4)
                XCTAssertEqual(core.snapshot().abruptRampDownStopCount, 0)
            }
            // Equivalent E9/R schedules pin the full retirement shape in both delivery paths.
            XCTAssertEqual(offlineControls[0], offlineControls[1])
            XCTAssertEqual(runtimeControls[0], runtimeControls[1])
        }
    }

    func testPublicThreeVoiceStudyHasOnlyOneLSBOfPCM16SummationOrderDifference() throws {
        let fixture = try referenceXMFixtureURL("generated/instrument-autovibrato-musical-study-linear.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        let config = MixerRenderConfig(sampleRate: 48_000, channelCount: 2, mixProfile: .vtx)
        let frames = 742_080, firstDifferentSample = 54_708 * 2
        let plan = PlaybackSongSyntheticAdapter.adapt(song, startOrderIndex: 0, orderCount: 1, sampleRate: config.sampleRate)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: config.sampleRate,
            preparedPlan: plan.extendingEnvelopeTail(throughFrame: frames))
        let offline = PlaybackSongOfflineRenderer(preparedPlan: plan)
            .render(.init(song: song, orderCount: 1, config: config, frames: frames))
        try offline.controlAdmission.requireSuccess()
        let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
            outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
        core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
        var pcm = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic](), rendered = 0
        while rendered < frames {
            let count = min(256, frames - rendered)
            pcm += renderRuntimePCM(core, frames: count)
            applied += core.drainAppliedAdapterEventDiagnostics()
            rendered += count
        }
        XCTAssertEqual(pcm.count, offline.block.interleavedPCM.count)
        XCTAssertTrue(pcm.allSatisfy(\.isFinite) && offline.block.interleavedPCM.allSatisfy(\.isFinite))
        let runtime16 = pcm.map { MixerWAVExporter.pcm16Sample(from: $0) }
        let offline16 = offline.block.interleavedPCM.map { MixerWAVExporter.pcm16Sample(from: $0) }
        let differences = runtime16.indices.filter { runtime16[$0] != offline16[$0] }
        XCTAssertEqual(differences.count, 102)
        XCTAssertEqual(differences.first, firstDifferentSample) // Frame 54708, left channel.
        XCTAssertEqual(zip(runtime16, offline16).map { abs(Int($0) - Int($1)) }.max(), 1)
        // Reused runtime slots sum lead/arp/bass; offline slots sum lead/bass/arp.
        // Independently observed equal source states/contributions explain this Float32 rounding boundary.
        XCTAssertEqual(pcm[firstDifferentSample].bitPattern, 0x3e16752d)
        XCTAssertEqual(offline.block.interleavedPCM[firstDifferentSample].bitPattern, 0x3e16752c)
        XCTAssertEqual(runtime16[firstDifferentSample], 4815)
        XCTAssertEqual(offline16[firstDifferentSample], 4814)
        XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 && $0.appliedFrame == UInt64($0.event.scheduledFrame) })
        let acceptedBirths = offline.scheduledVoiceAttempts.filter {
            $0.voiceIndex != nil && (plan.pattern.events[$0.eventIndex].scheduledStartFrame ?? 0) < frames
        }.sorted { (plan.pattern.events[$0.eventIndex].scheduledStartFrame ?? 0) < (plan.pattern.events[$1.eventIndex].scheduledStartFrame ?? 0) }
        let births = applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }
        XCTAssertEqual(births.compactMap { $0.event.activeEventIndex }, acceptedBirths.map(\.eventIndex))
        XCTAssertEqual(births.map { $0.event.scheduledFrame }, acceptedBirths.map { plan.pattern.events[$0.eventIndex].scheduledStartFrame ?? 0 })
    }

    @MainActor
    func testNoteOffPrecedenceWholeWindowRuntimeParity() throws {
        try assertFixtureRuntimeParity(fixtureName: "noteoff-kxx-precedence.xm")
        let url = try referenceXMFixtureURL("generated/noteoff-kxx-precedence.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path), modulePath: url.path)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            let boundary = 36 * Int(rate / 50)
            var rendered = 0
            while rendered < boundary {
                let count = min(4093, boundary - rendered)
                _ = renderRuntimePCM(core, frames: count); rendered += count
                _ = core.drainAppliedAdapterEventDiagnostics()
            }
            let sources = plan.diagnostics.eventMappings.filter { $0.source.rowIndex == 4 }
            XCTAssertEqual(sources.count, 2)
            let before = try sources.map { try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: $0.eventIndex)) }
            _ = renderRuntimePCM(core, frames: 1)
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertFalse(applied.contains { if case .noteTrigger = $0.event.action { return true }; return false })
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            for (mapping, prior) in zip(sources, before) {
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
                XCTAssertTrue(after.active)
                XCTAssertEqual(after.channelTag, prior.channelTag)
                let semantic = plan.xmEnvelopeTimeline?.channelUpdates.first {
                    $0.scheduledFrame == boundary && $0.channelIndex == mapping.channelIndex
                }?.state
                XCTAssertEqual(after.envelopeSemanticState, semantic)
                let expected = (prior.samplePosition + plan.pattern.events[mapping.eventIndex].playbackStep).truncatingRemainder(dividingBy: 1024)
                XCTAssertEqual(after.samplePosition, expected, accuracy: 1e-8)
            }
        }
    }

    @MainActor
    func testDelayedInstrumentOnlyWholeWindowRuntimeAndExactSourceBoundary() throws {
        try assertFixtureRuntimeParity(fixtureName: "delayed-instrument-only-edx.xm")
        let url = try referenceXMFixtureURL("generated/delayed-instrument-only-edx.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path), modulePath: url.path)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            for delay in runtime.plan!.diagnostics.noteDelayEffects where delay.status == .instrumentOnlyStarted {
                let index = try XCTUnwrap(delay.eventIndex), frame = try XCTUnwrap(delay.delayedFrame)
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var rendered = 0
                while rendered < frame {
                    let count = min(4093, frame - rendered)
                    _ = renderRuntimePCM(core, frames: count); rendered += count
                    _ = core.drainAppliedAdapterEventDiagnostics()
                }
                XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                _ = renderRuntimePCM(core, frames: 1)
                let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                XCTAssertTrue(voice.active)
                XCTAssertEqual(voice.samplePosition, runtime.plan!.pattern.events[index].playbackStep, accuracy: 1e-10)
                XCTAssertEqual(core.drainAppliedAdapterEventDiagnostics().last(where: { $0.event.activeEventIndex == index })?.eventFrameDelta, 0)
            }
        }
    }

    @MainActor
    func testE90FixtureWholeOfflineWindowedAndRuntimeParityAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "e90-row-entry-retrigger.xm")
        let fixture = try referenceXMFixtureURL("generated/e90-row-entry-retrigger.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for rate in [44_100.0, 48_000] {
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, rows: 16)
            let renderer = PlaybackSongOfflineRenderer(), full = renderer.render(request)
            for rows in [1, 2, 3, 4] {
                let windowed = renderer.renderWindowed(request, windowRows: rows)
                assertFixturePCMEqual(windowed.block.interleavedPCM, full.block.interleavedPCM[...])
            }
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096)
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            // Stop exactly at the E93 -> E90 boundary, then deliver its first frame.
            let boundary = 18 * Int(rate / 50)
            var frame = 0
            while frame < boundary {
                let count = min(4093, boundary - frame)
                _ = renderRuntimePCM(core, frames: count); frame += count
            }
            let mapping = try XCTUnwrap(runtime.plan?.diagnostics.eventMappings.first {
                $0.channelIndex == 0 && $0.syntheticRow == 3
            })
            XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
            _ = renderRuntimePCM(core, frames: 1)
            let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
            XCTAssertTrue(voice.active)
            XCTAssertEqual(voice.samplePosition, mapping.playbackStep, accuracy: 1e-10)
            XCTAssertEqual(core.drainAppliedAdapterEventDiagnostics().last { $0.event.categories.contains("e90_row_entry_retrigger") }?.eventFrameDelta, 0)
        }
    }

    @MainActor
    func testNewSourceOnsetPhraseWholeWindowCoreAndEngineParityAtBothRates() throws {
        try assertFixtureRuntimeParity(fixtureName: "new-source-onset.xm", linear: true)
        try assertFixtureRuntimeParity(fixtureName: "new-source-onset.xm", linear: false)
    }

    func testNewSourceOnsetCorePreservesActualBirthCursorAndExactChunkDelivery() throws {
        let fixture = try referenceXMFixtureURL("generated/new-source-onset.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for rate in [44_100.0, 48_000] {
            let config = MixerRenderConfig(sampleRate: rate)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), end = try XCTUnwrap(runtime.plannedSongEndFrame)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: end)
            let expected = PlaybackSongOfflineRenderer(preparedPlan: plan).render(request).block.interleavedPCM
            let duration = Int(rate * 0.005)
            let births = plan.pattern.events.compactMap(\.scheduledStartFrame)
            var splits = [end]
            for birth in births {
                splits.append(contentsOf: [birth + 1, birth + duration / 2, birth + duration, birth + duration + 1])
            }
            let boundaries = Set(splits).sorted()
            for chunk in [1, 17, 256, 997] {
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
                for boundary in boundaries {
                    while pcm.count / 2 < boundary {
                        pcm += renderRuntimePCM(core, frames: min(chunk, boundary - pcm.count / 2))
                        applied += core.drainAppliedAdapterEventDiagnostics()
                    }
                    if let index = births.firstIndex(of: boundary - 1) {
                        let state = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                        XCTAssertEqual(state.sourceOnsetDurationFrames, duration)
                        XCTAssertEqual(state.sourceOnsetElapsedFrames, 1)
                        XCTAssertEqual(state.samplePosition, Double(plan.pattern.events[index].initialSourceFrame) + state.sampleStep)
                    }
                }
                XCTAssertEqual(pcm, expected)
                let ordered = runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end }
                XCTAssertEqual(applied.map(\.event), ordered)
                XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
            }
        }
    }

    func testFinePitchAfterVibratoExitOwnsFinalHeldStepAtBothRates() throws {
        for rate in [44_100.0, 48_000] {
            for (command, seed, zero, expected): (UInt8, UInt8, UInt8, Double) in [(14, 0x13, 0x10, 4584), (14, 0x24, 0x20, 4640), (33, 0x13, 0x10, 4602), (33, 0x24, 0x20, 4616)] {
                for writer: UInt8 in [4, 6] {
                    for parameter in [seed, zero] {
                        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: Array(repeating: 1 / 32, count: 256),
                            volume: 0.5, relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: 256, loopType: 1)
                        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                            PlaybackRow(index: 0, cells: [.init(note: 49, instrument: 1, volumeColumn: 0xA4, effectType: command, effectParam: seed)]),
                            PlaybackRow(index: 1, cells: [.init(note: 0, instrument: 0, volumeColumn: writer == 6 ? 0xB8 : 0, effectType: writer, effectParam: writer == 4 ? 0x48 : 0)]),
                            makePlaybackRow(index: 2, effectType: command, effectParam: parameter)]],
                            instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 6, bpm: 125))
                        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                        let boundary = 12 * Int(rate / 50)
                        XCTAssertEqual(runtime.events.filter { $0.scheduledFrame == boundary && $0.categories.contains("step_update") }.count, 1)
                        let fine = command == 33 ? runtime.plan!.diagnostics.extraFinePortamentoEffects.map(\.execution)
                            : runtime.plan!.diagnostics.finePortamentoUpEffects.map(\.execution) + runtime.plan!.diagnostics.finePortamentoDownEffects.map(\.execution)
                        XCTAssertTrue(fine.last!.coalescedVibratoExit)
                        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
                        core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                        var frame = 0
                        while frame <= boundary {
                            let count = min(4093, boundary + 1 - frame)
                            _ = renderRuntimePCM(core, frames: count); frame += count
                        }
                        let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                        XCTAssertTrue(voice.active)
                        XCTAssertEqual(voice.sampleStep, try XCTUnwrap(PlaybackSongSyntheticAdapter.playbackStep(linearPeriod: expected, baseSampleRate: 8363, outputSampleRate: rate)), accuracy: 1e-12)
                    }
                }
            }
        }
    }

    func testColdFinePitchCannotPublishToCompletedCSource() throws {
        for rate in [44_100.0, 48_000] {
            for (command, zero): (UInt8, UInt8) in [(14, 0x10), (14, 0x20), (33, 0x10), (33, 0x20)] {
                let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: Array(repeating: 1 / 32, count: 32),
                    volume: 0.5, relativeNote: 0, finetune: 0, baseSampleRate: 8363)
                let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                    PlaybackRow(index: 0, cells: [.init(note: 49, instrument: 1, volumeColumn: 0xA4, effectType: 0, effectParam: 0)]),
                    PlaybackRow(index: 1, cells: [.init(note: 0, instrument: 0, volumeColumn: 0xB8, effectType: 0, effectParam: 0)]),
                    makePlaybackRow(index: 2, effectType: command, effectParam: zero)]],
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 6, bpm: 125))
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                XCTAssertFalse(runtime.events.contains { $0.source.rowIndex == 2 && $0.categories.contains("step_update") })
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                let boundary = 12 * Int(rate / 50)
                var frame = 0
                while frame < boundary {
                    let count = min(4093, boundary - frame)
                    _ = renderRuntimePCM(core, frames: count); frame += count
                }
                let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertFalse(before.active)
                while frame < boundary + 6 * Int(rate / 50) {
                    let count = min(4093, boundary + 6 * Int(rate / 50) - frame)
                    XCTAssertTrue(renderRuntimePCM(core, frames: count).allSatisfy { $0 == 0 }); frame += count
                }
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertFalse(after.active)
                XCTAssertEqual(after.sampleStep, before.sampleStep); XCTAssertEqual(after.samplePosition, before.samplePosition)
            }
        }
    }

    func testColdFineVolumeCannotResurrectCompletedCSource() throws {
        for rate in [44_100.0, 48_000] {
            for zero: UInt8 in [0xA0, 0xB0] {
                let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: Array(repeating: 1 / 32, count: 32),
                    volume: 0.5, relativeNote: 0, finetune: 0, baseSampleRate: 8363)
                let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, effectType: 7, effectParam: 0x48),
                    makePlaybackRow(index: 2, effectType: 14, effectParam: zero)]],
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 6, bpm: 125))
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                let rowFrames = 6 * Int(rate / 50)
                var frame = 0
                while frame < rowFrames * 2 {
                    let count = min(4093, rowFrames * 2 - frame)
                    _ = renderRuntimePCM(core, frames: count); frame += count
                }
                let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertFalse(before.active)
                while frame < rowFrames * 3 {
                    let count = min(4093, rowFrames * 3 - frame)
                    XCTAssertTrue(renderRuntimePCM(core, frames: count).allSatisfy { $0 == 0 }); frame += count
                }
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertFalse(after.active)
                XCTAssertEqual(after.gain, 0.5); XCTAssertEqual(after.samplePosition, before.samplePosition)
            }
        }
    }

    func testCold500CannotChangeCompletedCSourceInAnyToneState() throws {
        for rate in [44_100.0, 48_000] {
            for (target, speed): (UInt8, UInt8) in [(0, 0), (53, 1), (53, 0), (0, 1)] {
                let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                    pcm: Array(repeating: 1 / 32, count: 32), volume: 0.5,
                    relativeNote: 0, finetune: 0, baseSampleRate: 8363)
                let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                    PlaybackRow(index: 0, cells: [
                        .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                        .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 16, effectParam: 16)]),
                    makePlaybackRow(index: 1, note: target, effectType: 3, effectParam: speed),
                    makePlaybackRow(index: 2, effectType: 7, effectParam: 0x48),
                    makePlaybackRow(index: 3, effectType: 5)]],
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 6, bpm: 125))
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                XCTAssertFalse(runtime.events.contains { event in
                    if case .gainPanUpdate = event.action { return event.source.rowIndex == 3 }; return false
                })
                let tick = Int(rate / 50)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var frame = 0
                while frame < 18 * tick {
                    let count = min(4093, 18 * tick - frame)
                    _ = renderRuntimePCM(core, frames: count); frame += count
                }
                let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertFalse(before.active)
                while frame < 24 * tick {
                    let count = min(4093, 24 * tick - frame)
                    XCTAssertTrue(renderRuntimePCM(core, frames: count).allSatisfy { $0 == 0 }); frame += count
                }
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertFalse(after.active)
                XCTAssertEqual(after.gain, before.gain)
                XCTAssertEqual(after.samplePosition, before.samplePosition)
            }
        }
    }

    @MainActor
    func testRegularPortamentoMemoryAdmissionFixtureRuntimeParity() throws {
        for linear in [true, false] {
            try assertFixtureRuntimeParity(fixtureName: "regular-portamento-memory-admission.xm", linear: linear)
        }
    }

    @MainActor
    func testTonePortamentoRetainedSourceResetFixtureRuntimeParity() throws {
        for linear in [true,false] {
            try assertFixtureRuntimeParity(fixtureName: "tone-portamento-retained-source-reset.xm",linear: linear)
        }
    }

    @MainActor
    func testColdTonePortamentoInitializationFixtureRuntimeParity() throws {
        for linear in [true,false] {
            try assertFixtureRuntimeParity(fixtureName: "cold-tone-portamento-initialization.xm",linear: linear)
        }
    }

    @MainActor
    func testAmigaTonePortamentoConsumersFixtureRuntimeParity() throws {
        try assertFixtureRuntimeParity(fixtureName: "amiga-tone-portamento-consumers.xm")
    }

    @MainActor
    func testOrdinaryTriggerToneTargetLifetimeRuntimeParityAndNewSourceCursor() throws {
        let url = try referenceXMFixtureURL("generated/ordinary-trigger-tone-target-lifetime.xm")
        let parsed = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path),modulePath: url.path)
        for linear in [true,false] {
            try assertFixtureRuntimeParity(fixtureName: "ordinary-trigger-tone-target-lifetime.xm",linear: linear)
            let song = PlaybackSong(title: parsed.title,orders: parsed.orders,patternsByIndex: parsed.patternsByIndex,
                instrumentsByIndex: parsed.instrumentsByIndex,restartOrderIndex: 0,endBehavior: .stopAtEnd,
                initialTiming: parsed.initialTiming,usesLinearFrequencyTable: linear)
            for rate in [44_100.0,48_000] {
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
                let mapping = try XCTUnwrap(runtime.plan?.diagnostics.eventMappings.first { $0.channelIndex == 0 && $0.syntheticRow == 2 })
                let index = mapping.eventIndex
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
                var frame = 0
                for boundary in [6*Int(rate/50),10*Int(rate/50)] {
                    while frame < boundary {
                        let count = min(4093,boundary-frame)
                        _ = renderRuntimePCM(core,frames: count); frame += count
                    }
                    let before = core.adapterVoiceDiagnosticForTesting(eventIndex: index)
                    if boundary == 6*Int(rate/50) { XCTAssertNil(before) }
                    _ = renderRuntimePCM(core,frames: 1); frame += 1
                    let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                    XCTAssertTrue(after.active)
                    let period = boundary == 6*Int(rate/50) ? (linear ? 4608.0 : 6848) : (linear ? 4592 : 6784)
                    let expectedStep = (linear
                        ? PlaybackSongSyntheticAdapter.playbackStep(linearPeriod: period, baseSampleRate: 8363, outputSampleRate: rate)
                        : PlaybackSongSyntheticAdapter.playbackStep(amigaPeriod: period, baseSampleRate: 8363, outputSampleRate: rate))!
                    XCTAssertEqual(after.sampleStep,expectedStep,accuracy: 1e-12)
                    XCTAssertEqual(after.samplePosition,((before?.samplePosition ?? 0)+expectedStep).truncatingRemainder(dividingBy: 256),accuracy: 1e-9)
                }
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.filter { $0.event.channelIndex == 0 && $0.event.categories.contains("note_trigger") }.count,2)
                let later = try XCTUnwrap(runtime.plan?.diagnostics.tonePortamentoEffects.first { $0.channelIndex == 0 && $0.source.rowIndex == 3 })
                XCTAssertEqual(later.activeEventIndex,index)
                XCTAssertEqual(later.targetNote,53)
            }
        }
    }

    @MainActor
    func testTonePortamentoDirectionLatchRuntimeParityAndClampCursor() throws {
        let url = try referenceXMFixtureURL("generated/tone-portamento-direction-latch.xm")
        let parsed = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path),modulePath: url.path)
        for linear in [true,false] {
            try assertFixtureRuntimeParity(fixtureName: "tone-portamento-direction-latch.xm",linear: linear)
            let song = PlaybackSong(title: parsed.title,orders: parsed.orders,patternsByIndex: parsed.patternsByIndex,
                instrumentsByIndex: parsed.instrumentsByIndex,restartOrderIndex: 0,endBehavior: .stopAtEnd,
                initialTiming: parsed.initialTiming,usesLinearFrequencyTable: linear)
            for rate in [44_100.0,48_000] {
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
                let d = try XCTUnwrap(runtime.plan?.diagnostics.tonePortamentoEffects.first { $0.channelIndex == 1 && $0.syntheticRow == 3 })
                let update = try XCTUnwrap(d.stepUpdates.first), index = try XCTUnwrap(d.activeEventIndex)
                XCTAssertEqual(d.directionAtExecution,.towardLowerPeriod)
                XCTAssertEqual(d.directionAfter,.towardHigherPeriod)
                XCTAssertEqual(d.stepUpdates.count,1)
                XCTAssertTrue(update.reachedTarget)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
                var frame = 0
                while frame < update.scheduledFrame {
                    let count = min(4093,update.scheduledFrame-frame)
                    _ = renderRuntimePCM(core,frames: count); frame += count
                }
                let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                _ = renderRuntimePCM(core,frames: 1)
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: index))
                XCTAssertTrue(after.active)
                XCTAssertEqual(after.sampleStep,update.playbackStepAfter,accuracy: 1e-12)
                XCTAssertEqual(after.samplePosition,(before.samplePosition+after.sampleStep).truncatingRemainder(dividingBy: 256),accuracy: 1e-9)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                XCTAssertEqual(applied.filter { $0.event.channelIndex == 1 && $0.event.categories.contains("note_trigger") }.count,2)
            }
        }
    }

    @MainActor
    func testAmigaFineExtraFineFinetuneRuntimeParityAndSourceCursors() throws {
        let fixture = "amiga-fine-extra-fine-finetune.xm"
        let url = try referenceXMFixtureURL("generated/"+fixture)
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path),modulePath: url.path)
        try assertFixtureRuntimeParity(fixtureName: fixture,linear: false)
        for rate in [44_100.0,48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            let fine = try XCTUnwrap(plan.diagnostics.finePortamentoUpEffects.first { $0.channelIndex == 0 && $0.syntheticRow == 1 })
            let extra = try XCTUnwrap(plan.diagnostics.extraFinePortamentoEffects.first { $0.channelIndex == 2 && $0.syntheticRow == 1 })
            let tone = try XCTUnwrap(plan.diagnostics.tonePortamentoEffects.first { $0.channelIndex == 4 && $0.syntheticRow == 3 })
            let finetune = try XCTUnwrap(plan.diagnostics.setFinetuneEffects.first { $0.channelIndex == 9 && $0.syntheticRow == 1 })
            let e5Index = try XCTUnwrap(finetune.activeEventIndex)
            XCTAssertEqual(finetune.effectiveFinetune,-128)
            XCTAssertEqual(plan.diagnostics.eventMappings[e5Index].amigaPeriod,7256)
            let checks = try [fine.stepUpdates.first,extra.stepUpdates.first,tone.stepUpdates.first].enumerated().map { offset,item in
                let update = try XCTUnwrap(item)
                let index = try XCTUnwrap(offset == 0 ? fine.activeEventIndex : offset == 1 ? extra.activeEventIndex : tone.activeEventIndex)
                return (frame: update.scheduledFrame,index: index,step: update.playbackStepAfter,restart: false)
            } + [(frame: 3*Int(rate/50),index: e5Index,step: plan.pattern.events[e5Index].playbackStep,restart: true)]
            let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
            core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
            var frame = 0
            for boundary in Set(checks.map(\.frame)).sorted() {
                while frame < boundary {
                    let count = min(4093,boundary-frame)
                    _ = renderRuntimePCM(core,frames: count);frame += count
                }
                let selected = checks.filter { $0.frame == boundary }
                let before = selected.map { core.adapterVoiceDiagnosticForTesting(eventIndex: $0.index) }
                _ = renderRuntimePCM(core,frames: 1);frame += 1
                for (check,prior) in zip(selected,before) {
                    let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: check.index))
                    XCTAssertTrue(after.active)
                    XCTAssertEqual(after.sampleStep,check.step,accuracy: 1e-12)
                    let start = check.restart ? 0 : try XCTUnwrap(prior).samplePosition
                    XCTAssertEqual(after.samplePosition,(start+check.step).truncatingRemainder(dividingBy: 256),accuracy: 1e-9)
                }
            }
            XCTAssertTrue(core.drainAppliedAdapterEventDiagnostics().allSatisfy { $0.eventFrameDelta == 0 })
            XCTAssertEqual(tone.directionAtExecution,.towardLowerPeriod)
            XCTAssertEqual(tone.directionAfter,.towardHigherPeriod)
        }
    }

    @MainActor
    func testBoundedPitchConversionRuntimeParityAndReferenceCursors() throws {
        let expected = [[42.73944091796875,170.957763671875,86.788818359375],
                        [42.6982421875,170.79296875,85.96484375]]
        for linear in [true,false] {
            let fixture = "bounded-pitch-conversion-\(linear ? "linear" : "amiga").xm"
            try assertFixtureRuntimeParity(fixtureName: fixture,linear: linear)
            let url = try referenceXMFixtureURL("generated/"+fixture)
            let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path),modulePath: url.path)
            for (ri,rate) in [44_100.0,48_000].enumerated() {
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
                let mapping = try XCTUnwrap(runtime.plan?.diagnostics.eventMappings[2])
                XCTAssertEqual(mapping.effectiveFinetune,0)
                XCTAssertEqual(mapping.sampleIndex,0)
                XCTAssertEqual(mapping.instrumentIndex,1)
                XCTAssertEqual(linear ? mapping.linearPeriod : mapping.amigaPeriod,linear ? 4608 : 6848)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
                var frame = 0
                for (i,seconds) in [0.25,1.0,5.0].enumerated() {
                    let checkpoint = Int(rate*seconds)
                    while frame < checkpoint {
                        let count = min(4093,checkpoint-frame)
                        _ = renderRuntimePCM(core,frames: count); frame += count
                    }
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 2))
                    XCTAssertTrue(voice.active)
                    XCTAssertEqual(voice.samplePosition,expected[ri][i])
                    XCTAssertEqual(voice.sampleStep,(rate == 44100 ? 12428.0 : 11418)/65536)
                }
                XCTAssertTrue(core.drainAppliedAdapterEventDiagnostics().allSatisfy { $0.eventFrameDelta == 0 })
            }
        }
    }

    @MainActor
    func testExtremePitchStateRuntimeParityAndRefusedSourceCursors() throws {
        for linear in [true,false] {
            let fixture = "extreme-pitch-state-\(linear ? "linear" : "amiga").xm"
            try assertFixtureRuntimeParity(fixtureName: fixture,linear: linear)
            let url = try referenceXMFixtureURL("generated/"+fixture)
            let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path),modulePath: url.path)
            for rate in [44_100.0,48_000] {
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
                var frame = 0
                for (tick,channel) in [(12,1),(13,4)] {
                    let checkpoint = tick*Int(rate/50)
                    while frame < checkpoint {
                        let count = min(4093,checkpoint-frame)
                        _ = renderRuntimePCM(core,frames: count); frame += count
                    }
                    let mapping = try XCTUnwrap(runtime.plan?.diagnostics.eventMappings.first {
                        $0.channelIndex == channel && $0.source.rowIndex == 0
                    })
                    let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
                    _ = renderRuntimePCM(core,frames: 1);frame += 1
                    let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
                    XCTAssertTrue(before.active && after.active)
                    XCTAssertEqual(after.sampleStep,before.sampleStep)
                    XCTAssertEqual(after.samplePosition,(before.samplePosition+before.sampleStep).truncatingRemainder(dividingBy: 256),accuracy: 1e-9)
                }
                XCTAssertTrue(core.drainAppliedAdapterEventDiagnostics().allSatisfy { $0.eventFrameDelta == 0 })
            }
        }
    }

    func testAmigaColdZeroUpClampsRetainRuntimeGenerationAndCursorAtBothRates() throws {
        let url = try referenceXMFixtureURL("generated/extreme-pitch-state-amiga.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: url.path),modulePath: url.path)
        for rate in [44_100.0,48_000] { for (channel,tick) in [(21,0),(22,0),(23,1)] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
            let mapping = try XCTUnwrap(runtime.plan?.diagnostics.eventMappings.first { $0.channelIndex == channel })
            let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
            core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
            let clampFrame = (12+tick)*Int(rate/50)
            var frame = 0
            while frame < clampFrame {
                let count = min(4093,clampFrame-frame)
                _ = renderRuntimePCM(core,frames: count); frame += count
            }
            let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
            _ = renderRuntimePCM(core,frames: 1)
            let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: mapping.eventIndex))
            let step = try XCTUnwrap(PlaybackSongSyntheticAdapter.playbackStep(amigaPeriod: 4,baseSampleRate: 8363,outputSampleRate: rate))
            XCTAssertTrue(before.active && after.active); XCTAssertEqual(after.sampleStep,step)
            XCTAssertEqual(after.samplePosition,(before.samplePosition+step).truncatingRemainder(dividingBy: 256),accuracy: 1e-9)
            var applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            while true {
                let batch = core.drainAppliedAdapterEventDiagnostics()
                if batch.isEmpty { break }
                applied.append(contentsOf: batch.filter { $0.event.channelIndex == channel })
            }
            XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count,1)
            XCTAssertTrue(applied.contains { $0.event.scheduledFrame == clampFrame && $0.event.categories.contains("step_update") })
            XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
        } }
    }

    func testColdTonePortamentoLaterNoteOnlyStartsOneSilentSourceAtCursorZero() throws {
        for (linear,fx,param,column): (Bool,UInt8,UInt8,UInt8) in [(true,3,4,0),(false,3,4,0),(true,5,4,0),(true,0,0,0xF4),(false,5,4,0),(false,0,0,0xF4)] {
            let sample = PlaybackSample(instrumentIndex: 1,sampleIndex: 0,pcm: Array(repeating: 1/8,count: 256),volume: 20/64,panning: 192,
                relativeNote: 0,finetune: 0,baseSampleRate: 8363,loopStart: 0,loopLength: 256,loopType: 1)
            let cells = [PlaybackCell(note: 49,instrument: 1,volumeColumn: column,effectType: fx,effectParam: param),
                PlaybackCell(note: 49,instrument: 0,volumeColumn: 0,effectType: 0,effectParam: 0)]
            let song = makePlaybackSong(orderPatternIndices: [0],patternRowsByIndex: [0:cells.enumerated().map { .init(index: $0.offset,cells: [$0.element]) }],
                instrumentsByIndex: [1:.init(index: 1,samples: [sample],noteSampleMap: Array(repeating: 0,count: 96))],
                initialTiming: .init(speed: 3,bpm: 125),usesLinearFrequencyTable: linear)
            for rate in [44_100.0,48_000] {
                let plan = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
                let event = try XCTUnwrap(plan.plan?.pattern.events.first)
                XCTAssertEqual(plan.plan?.pattern.events.count,1); XCTAssertEqual(event.gain,0); XCTAssertEqual(event.pan,0)
                XCTAssertEqual(event.initialSourceFrame,0)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
                core.configureAdapterEventScheduleForTesting(plan.events,runtimeFrameOffset: 0)
                let triggerFrame = 3*Int(rate/50)
                XCTAssertTrue(renderRuntimePCM(core,frames: triggerFrame).allSatisfy { $0 == 0 })
                XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertTrue(renderRuntimePCM(core,frames: 1).allSatisfy { $0 == 0 })
                let first = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertTrue(first.active); XCTAssertEqual(first.gain,0)
                XCTAssertEqual(first.samplePosition,first.sampleStep,accuracy: 1e-9)
                XCTAssertTrue(renderRuntimePCM(core,frames: 17).allSatisfy { $0 == 0 })
                let later = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertTrue(later.active); XCTAssertEqual(later.samplePosition,18*first.sampleStep,accuracy: 1e-9)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count,1)
                XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
            }
        }
    }

    func testTonePortamentoResetRetainsRuntimeCursorAndCannotResurrectCompletedSource() throws {
        for (linear,fx,param,volume): (Bool,UInt8,UInt8,UInt8) in [(true,3,4,0),(false,3,4,0),(true,3,0,0),(false,3,0,0),(true,5,4,0),(true,0,0,0xF4),(false,5,4,0),(false,0,0,0xF4)] {
            for completed in [false,true] {
                func c(_ effect: UInt8 = 0,_ byte: UInt8 = 0,note: UInt8 = 0,instrument: UInt8 = 0,volume: UInt8 = 0) -> PlaybackCell {
                    .init(note: note,instrument: instrument,volumeColumn: volume,effectType: effect,effectParam: byte)
                }
                let source = PlaybackSample(instrumentIndex: 1,sampleIndex: 0,pcm: Array(repeating: 1/32,count: 256),volume: 0.5,panning: 96,
                    relativeNote: 0,finetune: 0,baseSampleRate: 8363,loopStart: 0,loopLength: completed ? 0 : 256,loopType: completed ? 0 : 1)
                let target = PlaybackSample(instrumentIndex: 2,sampleIndex: 0,pcm: Array(repeating: 1/8,count: 256),volume: 20/64,panning: 192,
                    relativeNote: 0,finetune: 0,baseSampleRate: 8363,loopStart: 0,loopLength: 256,loopType: 1)
                let rows = [[c(12,64,note: 49,instrument: 1)],[c(3,4,note: 53,volume: 0xCF)],[c(fx,param,note: 61,instrument: 2,volume: volume)]]
                let song = makePlaybackSong(orderPatternIndices: [0],patternRowsByIndex: [0: rows.enumerated().map { .init(index: $0.offset,cells: $0.element) }],
                    instrumentsByIndex: [1: .init(index: 1,samples: [source], noteSampleMap: Array(repeating: 0, count: 96)),2: .init(index: 2,samples: [target], noteSampleMap: Array(repeating: 0, count: 96))],
                    initialTiming: .init(speed: 3,bpm: 125),usesLinearFrequencyTable: linear)
                for rate in [44_100.0,48_000] {
                    let plan = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
                    XCTAssertEqual(plan.plan?.pattern.events.count,1)
                    let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate,channelCount: 1),maximumRenderFrames: 4096)
                    core.configureAdapterEventScheduleForTesting(plan.events,runtimeFrameOffset: 0)
                    let resetFrame = 6*Int(rate/50)
                    var frame = 0
                    while frame < resetFrame {
                        let count = min(4093,resetFrame-frame); _ = renderRuntimePCM(core,frames: count); frame += count
                    }
                    let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    _ = renderRuntimePCM(core,frames: 1)
                    let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    XCTAssertEqual(after.active,!completed)
                    if completed { XCTAssertEqual(after.samplePosition,before.samplePosition) }
                    else { XCTAssertEqual(after.samplePosition,(before.samplePosition+after.sampleStep).truncatingRemainder(dividingBy: 256),accuracy: 1e-9) }
                    let applied = core.drainAppliedAdapterEventDiagnostics()
                    XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count,1)
                    XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
                }
            }
        }
    }

    @MainActor
    func testAmigaPortamentoUpFixtureRuntimeParity() throws {
        try assertFixtureRuntimeParity(fixtureName: "amiga-portamento-up.xm")
    }

    func testRegularPortamentoReplayRetainsCursorAndCannotRestartCompletedSource() throws {
        for (linear, effect): (Bool, UInt8) in [(true, 1), (true, 2), (false, 1), (false, 2)] {
            for completed in [false, true] {
                func cell(_ fx: UInt8 = 0, _ p: UInt8 = 0, note: UInt8 = 0, instrument: UInt8 = 0) -> PlaybackCell {
                    .init(note: note, instrument: instrument, volumeColumn: 0, effectType: fx, effectParam: p)
                }
                let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: Array(repeating: 1/32, count: 256), volume: 0.5,
                    relativeNote: 0, finetune: 0, baseSampleRate: 8363, loopStart: 0, loopLength: completed ? 0 : 256, loopType: completed ? 0 : 1)
                let cells = [[cell(effect, 1, note: 49, instrument: 1), cell(15, 3)], [cell(effect, 4), cell(15, 1)],
                    [cell(effect), cell(15, 3)], [cell(note: 97), cell()], [cell(effect), cell()]]
                let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: cells.enumerated().map { .init(index: $0.offset, cells: $0.element) }],
                    instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                    initialTiming: .init(speed: 3, bpm: 125), usesLinearFrequencyTable: linear)
                for rate in [44_100.0, 48_000] {
                    let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                    XCTAssertEqual(plan.plan?.diagnostics.portamentoSlideEffects.first { $0.source.rowIndex == 2 }?.slideAmount, 1)
                    let updates = plan.events.filter { $0.categories.contains("portamento_update") && $0.categories.contains("step_update") }
                    XCTAssertEqual(updates.map { $0.source.rowIndex }, [0,0,2,2,4,4])
                    let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
                    core.configureAdapterEventScheduleForTesting(plan.events, runtimeFrameOffset: 0)
                    var frame = 0
                    for event in updates {
                        while frame < event.scheduledFrame {
                            let count = min(4093, event.scheduledFrame-frame)
                            _ = renderRuntimePCM(core, frames: count); frame += count
                        }
                        let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                        guard case let .stepUpdate(index, step) = event.action else { return XCTFail("Expected step update") }
                        XCTAssertEqual(index, 0)
                        _ = renderRuntimePCM(core, frames: 1); frame += 1
                        let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                        if after.active {
                            XCTAssertEqual(after.sampleStep, step, accuracy: 1e-12)
                            XCTAssertEqual(after.samplePosition, (before.samplePosition+step).truncatingRemainder(dividingBy: 256), accuracy: 1e-9)
                        } else if !before.active { XCTAssertEqual(after.samplePosition, before.samplePosition) }
                        if completed && event.source.rowIndex >= 2 { XCTAssertFalse(after.active) }
                    }
                    let applied = core.drainAppliedAdapterEventDiagnostics()
                    XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count, 1)
                    XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
                }
            }
        }
    }

    @MainActor
    func testLinearArpeggioFixtureRuntimeParity() throws {
        try assertFixtureRuntimeParity(fixtureName: "linear-arpeggio-ordering.xm")
    }

    @MainActor
    func testAmigaArpeggioFixtureRuntimeParity() throws {
        try assertFixtureRuntimeParity(fixtureName: "amiga-arpeggio-ordering.xm")
    }

    func testAmigaArpeggioUpdatesKeepTheSameSourceCursorIncludingAfterRelease() throws {
        try assertArpeggioCursorContinuity(linear: false)
    }

    func testLinearArpeggioUpdatesKeepTheSameSourceCursorIncludingAfterRelease() throws {
        try assertArpeggioCursorContinuity(linear: true)
    }

    func testOrdinaryEDxBxDeliversOldAndNewGenerationAtExactCoreFrames() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for delay in [0, 1, 3, 5, 6] { for alternate in [false, true] {
            let instruments = Dictionary(uniqueKeysWithValues: (1...2).map { i in
                (i, PlaybackInstrument(index: i, samples: [PlaybackSample(instrumentIndex: i, sampleIndex: 0,
                    pcm: (0..<32768).map { Float(($0 * (i == 1 ? 137 : 197) + (i == 1 ? 0 : 731)) % 16384 - 8192) / 32768 },
                    volume: 0.5, panning: 128, relativeNote: i == 1 ? 0 : 3, finetune: i == 1 ? 0 : 24, baseSampleRate: 8363)],
                    noteSampleMap: Array(repeating: 0, count: 96)))
            })
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
                makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0xA4),
                makePlaybackRow(index: 1, note: alternate ? 61 : 49, instrument: alternate ? 2 : 0,
                    volumeColumn: 0xB8, effectType: 14, effectParam: UInt8(0xD0 + delay)), makePlaybackRow(index: 2)]],
                instrumentsByIndex: instruments, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), end = try XCTUnwrap(runtime.plannedSongEndFrame)
            let history = PlaybackSongOfflineRenderer.PitchSourceHistory(plan: plan)
            let config = MixerRenderConfig(sampleRate: rate), n = (6 + delay) * Int(rate / 50)
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, frames: end)).block.interleavedPCM
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var frame = 0, applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            var boundaries = Set([n - 1, n, n + 1, min(end, n + Int(rate / 50)), end])
            for e in runtime.events { boundaries.formUnion([e.scheduledFrame, min(end, e.scheduledFrame + 1)]) }
            for boundary in boundaries.sorted() where boundary <= end {
                while frame < boundary {
                    let count = min(997, boundary - frame), pcm = renderRuntimePCM(core, frames: count)
                    XCTAssertLessThanOrEqual(zip(pcm, offline[(frame * 2)..<((frame + count) * 2)]).map { abs($0 - $1) }.max() ?? 0, 1e-7)
                    frame += count; applied += core.drainAppliedAdapterEventDiagnostics()
                }
                if frame <= n, let old = core.adapterVoiceDiagnosticForTesting(eventIndex: 0) {
                    XCTAssertEqual(old.samplePosition, history.advancedPosition(for: 0, at: frame))
                }
                if frame == n + 1 && delay < 6 {
                    let newborn = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 1))
                    XCTAssertEqual(newborn.sampleStep, plan.pattern.events[1].playbackStep)
                    XCTAssertEqual(newborn.samplePosition, plan.pattern.events[1].playbackStep)
                }
            }
            XCTAssertEqual(applied.map { $0.event.id }, runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end }.map(\.id))
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            let pitch = applied.filter { $0.event.categories.contains("vibrato_update") }
            for e in pitch {
                guard case let .stepUpdate(_, step) = e.event.action, case let .stepUpdate(r) = e.result else { return XCTFail("Expected step result") }
                XCTAssertNotNil(r.targetVoiceIndex)
                XCTAssertEqual(r.sampleStepAfter, step)
                XCTAssertTrue(r.stepApplied || (r.disposition == "update_suppressed_no_change" && r.sampleStepBefore == step), r.reason)
            }
            XCTAssertEqual(pitch.filter { $0.event.source.rowIndex == 1 }.map { $0.event.activeEventIndex },
                (1..<6).filter { delay == 0 || delay >= 6 || $0 != delay }.map { delay < 6 && $0 > delay ? 1 : 0 })
            XCTAssertEqual(plan.pattern.events.count, delay < 6 ? 2 : 1)
        } } } }
    }

    func testG32A0RRetainedArpeggioRowHandoffCoreFramesCursorsAndPCM() throws {
        for linear in [true,false] { for rate in [48000.0,44100] { for fine in [false,true] {
            let sample = PlaybackSample(instrumentIndex: 1,sampleIndex: 0,
                pcm: (0..<32768).map { Float((8192*sin(Double($0)*0.17)).rounded())/32768 },
                volume: 0.5,panning: 128,relativeNote: 0,finetune: 0,baseSampleRate: 8363)
            let rows = fine ? [makePlaybackRow(index: 0,note: 49,instrument: 1),
                makePlaybackRow(index: 1,effectParam: 0x37),makePlaybackRow(index: 2,effectType: 14,effectParam: 0x11),
                makePlaybackRow(index: 3),makePlaybackRow(index: 4),makePlaybackRow(index: 5)]
                : [makePlaybackRow(index: 0,note: 49,instrument: 1,volumeColumn: 0xA4),
                   makePlaybackRow(index: 1,volumeColumn: 0xB8),makePlaybackRow(index: 2,effectParam: 0x37),
                   makePlaybackRow(index: 3,effectParam: 0x37),makePlaybackRow(index: 4),makePlaybackRow(index: 5)]
            let song = makePlaybackSong(orderPatternIndices: [0],patternRowsByIndex: [0: rows],
                instrumentsByIndex: [1: .init(index: 1,samples: [sample],noteSampleMap: Array(repeating: 0,count: 96))],
                initialTiming: .init(speed: 6,bpm: 125),usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song,sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan), end = try XCTUnwrap(runtime.plannedSongEndFrame)
            let history = PlaybackSongOfflineRenderer.PitchSourceHistory(plan: plan)
            let config = MixerRenderConfig(sampleRate: rate,channelCount: 1)
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song,config: config,frames: end)).block.interleavedPCM
            let core = RuntimeCMixerRenderCore(config: config,maximumRenderFrames: 4096,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events,runtimeFrameOffset: 0)
            let checkpoints = [12,18,24,30].flatMap { n in [-1,0,1].map { n*Int(rate/50)+$0 } } + [end]
            var rendered = 0
            for frame in checkpoints {
                while rendered < frame {
                    let count = min(4093,frame-rendered), pcm = renderRuntimePCM(core,frames: min(4093,frame-rendered))
                    XCTAssertLessThanOrEqual(zip(pcm,offline[rendered..<(rendered+count)]).map { abs($0-$1) }.max() ?? 0,1e-7)
                    rendered += count
                }
                let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertEqual(voice.samplePosition,history.advancedPosition(for: 0,at: frame))
                if frame%Int(rate/50) == 1 {
                    XCTAssertEqual(voice.sampleStep,history.advancedPosition(for: 0,at: frame)! - history.advancedPosition(for: 0,at: frame-1)!)
                }
            }
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertEqual(applied.map(\.event),runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end })
            XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
            XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count,1)
        } } }
    }

    private func assertArpeggioCursorContinuity(linear: Bool) throws {
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: Array(repeating: 1 / 32, count: 256), volume: 0.5,
            relativeNote: linear ? 0 : 12, finetune: linear ? 0 : 64, baseSampleRate: 8363, loopStart: 0, loopLength: 256, loopType: 1)
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: [
            makePlaybackRow(index: 0, note: 49, instrument: 1, effectParam: 0x37),
            makePlaybackRow(index: 1, effectParam: 0x73), makePlaybackRow(index: 2, note: 97),
            makePlaybackRow(index: 3, effectParam: 0x01), makePlaybackRow(index: 4)]],
            instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let updates = runtime.events.filter { $0.categories.contains("arpeggio_0xy") && $0.categories.contains("step_update") }
            XCTAssertEqual(runtime.plan?.pattern.events.count, 1)
            XCTAssertTrue(updates.contains { $0.source.rowIndex == 3 })
            let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1), maximumRenderFrames: 4096)
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var frame = 0
            for event in updates {
                while frame < event.scheduledFrame {
                    let count = min(4093, event.scheduledFrame - frame)
                    _ = renderRuntimePCM(core, frames: count); frame += count
                }
                let before = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                guard case let .stepUpdate(index, step) = event.action else { return XCTFail("Expected pitch update") }
                XCTAssertEqual(index, 0)
                _ = renderRuntimePCM(core, frames: 1); frame += 1
                let after = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertTrue(after.active)
                XCTAssertEqual(after.sampleStep, step, accuracy: 1e-12)
                XCTAssertEqual(after.samplePosition, (before.samplePosition + step).truncatingRemainder(dividingBy: 256), accuracy: 1e-9)
            }
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count, 1)
            XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
        }
    }

    @MainActor
    private func assertFixtureRuntimeParity(fixtureName: String, linear: Bool? = nil) throws {
        let fixture = try referenceXMFixtureURL("generated/" + fixtureName)
        let parsed = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        let patterns = linear == false && ["tone-portamento-retained-source-reset.xm", "cold-tone-portamento-initialization.xm"].contains(fixtureName) ? parsed.patternsByIndex.mapValues { pattern in
            PlaybackPattern(index: pattern.index,rows: pattern.rows.map { row in
                PlaybackRow(index: row.index,cells: row.cells.map { cell in
                    cell.effectType == 5 || cell.volumeColumn >= 0xF0
                        ? PlaybackCell(note: 0,instrument: 0,volumeColumn: 0,effectType: 0,effectParam: 0) : cell
                })
            })
        } : parsed.patternsByIndex
        let song = PlaybackSong(title: parsed.title, orders: parsed.orders, patternsByIndex: patterns,
            instrumentsByIndex: parsed.instrumentsByIndex, restartOrderIndex: parsed.restartOrderIndex, endBehavior: parsed.endBehavior,
            initialTiming: parsed.initialTiming, usesLinearFrequencyTable: linear ?? parsed.usesLinearFrequencyTable,
            xmSampleSlotProvenanceByInstrument: parsed.xmSampleSlotProvenanceByInstrument)
        let boundedPitchFixture = fixtureName.hasPrefix("bounded-pitch-conversion-") || fixtureName.hasPrefix("extreme-pitch-state-")
        for rate in [44_100.0, 48_000] {
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let end = try XCTUnwrap(runtime.plannedSongEndFrame)
            let offline = PlaybackSongOfflineRenderer().render(.init(song: song, orderCount: song.orders.count, config: config, frames: end))
            XCTAssertEqual(runtime.plan, offline.plan)
            // Arpeggio row-exit and row-entry writes can share a frame; use the runtime's ordering.
            let ordered = ["linear-arpeggio-ordering.xm", "amiga-arpeggio-ordering.xm", "regular-portamento-memory-admission.xm", "amiga-portamento-up.xm", "tone-portamento-retained-source-reset.xm", "cold-tone-portamento-initialization.xm", "amiga-tone-portamento-consumers.xm", "ordinary-trigger-tone-target-lifetime.xm", "tone-portamento-direction-latch.xm", "amiga-fine-extra-fine-finetune.xm"].contains(fixtureName) || boundedPitchFixture
                ? runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] } : runtime.events
            let planned = ordered.filter { event in
                if fixtureName == "new-source-onset.xm" {
                    guard event.scheduledFrame < end else { return false }
                    if case .noteTrigger = event.action { return true }
                }
                if ["fine-volume-directional-memory.xm", "fine-pitch-directional-memory.xm", "extra-fine-pitch-directional-memory.xm", "e90-row-entry-retrigger.xm", "delayed-instrument-only-edx.xm", "noteoff-kxx-precedence.xm", "linear-arpeggio-ordering.xm", "amiga-arpeggio-ordering.xm", "regular-portamento-memory-admission.xm", "amiga-portamento-up.xm", "tone-portamento-retained-source-reset.xm", "cold-tone-portamento-initialization.xm", "amiga-tone-portamento-consumers.xm", "ordinary-trigger-tone-target-lifetime.xm", "tone-portamento-direction-latch.xm", "amiga-fine-extra-fine-finetune.xm"].contains(fixtureName) || boundedPitchFixture {
                    guard event.scheduledFrame < end else { return false }
                    switch event.action {
                    case .noteTrigger, .gainPanUpdate, .stepUpdate, .noteCut: return true
                    default: return false // Semantic trace rows intentionally omit event IDs.
                    }
                }
                return event.categories.contains("hxy_channel_target") || event.categories.contains("gxx_channel_target")
            }
            XCTAssertFalse(planned.isEmpty)
            // Multiple replacement slots can sum in a different Float32 order.
            let pcmTolerance: Float = ["global-volume-publication.xm", "amiga-fine-extra-fine-finetune.xm"].contains(fixtureName) ? Float.ulpOfOne : 1e-7
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: rate)
            harness.engine.load(song: song); harness.engine.play(from: nil)
            defer { harness.engine.stop() }
            var applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
            var rendered = 0
            while rendered < end {
                let count = min(4093, end - rendered)
                let pcm = renderRuntimePCM(core, frames: count)
                applied += core.drainAppliedAdapterEventDiagnostics()
                let expected = offline.block.interleavedPCM[rendered..<(rendered + count)]
                let delivered = harness.audioEngine.renderForTesting(frameCount: count)
                XCTAssertEqual(pcm.count, expected.count)
                XCTAssertEqual(delivered.count, expected.count)
                XCTAssertLessThanOrEqual(zip(pcm, expected).map { abs($0 - $1) }.max() ?? 0, pcmTolerance, "Core rate \(rate), frame \(rendered)")
                XCTAssertLessThanOrEqual(zip(delivered, expected).map { abs($0 - $1) }.max() ?? 0, pcmTolerance, "Engine rate \(rate), frame \(rendered)")
                rendered += count
            }
            if ["fine-volume-directional-memory.xm", "fine-pitch-directional-memory.xm", "extra-fine-pitch-directional-memory.xm", "e90-row-entry-retrigger.xm", "delayed-instrument-only-edx.xm", "noteoff-kxx-precedence.xm", "linear-arpeggio-ordering.xm", "amiga-arpeggio-ordering.xm", "regular-portamento-memory-admission.xm", "amiga-portamento-up.xm", "tone-portamento-retained-source-reset.xm", "cold-tone-portamento-initialization.xm", "amiga-tone-portamento-consumers.xm", "ordinary-trigger-tone-target-lifetime.xm", "tone-portamento-direction-latch.xm", "amiga-fine-extra-fine-finetune.xm"].contains(fixtureName) || boundedPitchFixture {
                XCTAssertEqual(applied.map(\.event), runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }.filter { $0.scheduledFrame < end })
                XCTAssertTrue(applied.allSatisfy { $0.appliedFrame == UInt64($0.event.scheduledFrame) && $0.eventFrameDelta == 0 })
            }
            for event in planned {
                let actual = try XCTUnwrap(harness.traceWriter.events.first { $0.plannedEventID == event.id && $0.eventAppliedFrame != nil },
                    "Missing event \(event.id), frame \(event.scheduledFrame), action \(event.action), end \(end)")
                XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
                XCTAssertEqual(actual.plannedEventFrame, event.scheduledFrame)
                XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
                XCTAssertEqual(actual.plannedSourceChannelIndex, event.channelIndex)
                if case let .gainPanUpdate(_, gain?, _) = event.action { XCTAssertEqual(actual.gainAfter, gain) }
                if case let .stepUpdate(index, step) = event.action {
                    XCTAssertEqual(actual.adapterActiveEventIndex, index)
                    XCTAssertEqual(try XCTUnwrap(actual.sampleStepRequested), step, accuracy: 1e-12)
                    XCTAssertEqual(try XCTUnwrap(actual.sampleStepAfter), step, accuracy: 1e-12)
                }
            }
            let targetIDs = Set(planned.map(\.id))
            // A replacement trigger has a companion old-source ramp trace with the same ID.
            let deliveredTargets = harness.traceWriter.events.filter { targetIDs.contains($0.plannedEventID ?? -1) &&
                $0.eventAppliedFrame != nil && $0.runtimeAction != "c_mixer_stop_channel_ramped" }
            XCTAssertEqual(deliveredTargets.map(\.plannedEventID), planned.map { Optional($0.id) })
            if fixtureName == "global-volume-slide-timing.xm" || fixtureName == "global-volume-slide-memory.xm" {
                let late = planned.filter { $0.source.rowIndex == (fixtureName == "global-volume-slide-timing.xm" ? 19 : 0) &&
                    $0.source.orderIndex == (fixtureName == "global-volume-slide-timing.xm" ? 0 : 1) && $0.syntheticTick == 1 }
                XCTAssertFalse(late.isEmpty)
                XCTAssertEqual(late.map(\.channelIndex), late.map(\.channelIndex).sorted())
            }
        }
    }

    @MainActor
    func testColdH00HeldTargetProducesIdenticalRuntimeScheduleAndPCMToBlank() throws {
        let fixture = try referenceXMFixtureURL("generated/global-volume-slide-memory.xm")
        let song = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        var patterns = song.patternsByIndex
        let pattern = try XCTUnwrap(patterns[0])
        var rows = pattern.rows
        var cells = rows[6].cells
        XCTAssertEqual(cells[2].effectType, 17)
        XCTAssertEqual(cells[2].effectParam, 0)
        cells[2] = .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)
        rows[6] = .init(index: 6, cells: cells)
        patterns[0] = .init(index: 0, rows: rows)
        let blank = PlaybackSong(title: song.title, orders: song.orders, patternsByIndex: patterns,
            instrumentsByIndex: song.instrumentsByIndex, restartOrderIndex: song.restartOrderIndex,
            endBehavior: song.endBehavior, initialTiming: song.initialTiming, usesLinearFrequencyTable: song.usesLinearFrequencyTable,
            xmSampleSlotProvenanceByInstrument: song.xmSampleSlotProvenanceByInstrument)
        for rate in [44_100.0, 48_000] {
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let control = RuntimeCMixerAdapterEventPlan.make(song: blank, sampleRate: rate)
            XCTAssertEqual(runtime.events, control.events)
            let plan = try XCTUnwrap(runtime.plan)
            XCTAssertTrue(plan.diagnostics.voiceStateUpdates.filter { $0.syntheticRow == 6 }.allSatisfy { !$0.activeVoiceUpdated })
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let cores = [runtime, control].map { plan -> RuntimeCMixerRenderCore in
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(plan.events, runtimeFrameOffset: 0)
                return core
            }
            let end = try XCTUnwrap(runtime.plannedSongEndFrame)
            var rendered = 0
            while rendered < end {
                let count = min(4093, end - rendered)
                XCTAssertTrue(renderRuntimePCM(cores[0], frames: count) == renderRuntimePCM(cores[1], frames: count))
                rendered += count
            }
        }
    }

    @MainActor
    func testVolumeColumnVibratoSharedWritersHaveExactRuntimeFramesAndPCMInBothModesAndRates() throws {
        let fixture = try referenceXMFixtureURL("generated/volume-column-vibrato.xm")
        let parsed = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for linear in [true, false] {
            let song = PlaybackSong(title: parsed.title, orders: parsed.orders, patternsByIndex: parsed.patternsByIndex,
                instrumentsByIndex: parsed.instrumentsByIndex, restartOrderIndex: parsed.restartOrderIndex,
                endBehavior: parsed.endBehavior, initialTiming: parsed.initialTiming, usesLinearFrequencyTable: linear,
                xmSampleSlotProvenanceByInstrument: parsed.xmSampleSlotProvenanceByInstrument)
            for rate in [44_100.0, 48_000] {
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let end = try XCTUnwrap(runtime.plannedSongEndFrame)
                let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, frames: end))
                XCTAssertEqual(runtime.plan, offline.plan)
                XCTAssertEqual(offline.plan.pattern.events.map(\.row), [0, 11, 16, 23])
                XCTAssertEqual(offline.plan.xmChannelRows.map { $0.controls.vibratoPhase },
                    [0, 0, 24, 84, 84, 144, 80, 24, 44, 44, 64, 84, 20, 20, 20, 80, 140, 200, 4, 4, 4, 84, 164, 244, 244])
                for row in [14, 15] { XCTAssertNil(offline.plan.xmChannelRows[row].controls.activeEventIndex) }
                let planned = runtime.events.filter { $0.categories.contains("vibrato_update") }
                for row in [6, 7] {
                    let mixed = planned.filter { $0.source.rowIndex == row }
                    XCTAssertEqual(mixed.count, 10)
                    for tick in 1...5 {
                        let pair = mixed.filter { $0.syntheticTick == tick }
                        XCTAssertEqual(pair.count, 2)
                        if pair.count == 2 { XCTAssertLessThan(pair[0].id, pair[1].id) }
                    }
                }
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: rate)
                harness.engine.load(song: song); harness.engine.play(from: nil)
                defer { harness.engine.stop() }
                var rendered = 0
                while rendered < end {
                    let count = min(4093, end - rendered)
                    let pcm = renderRuntimePCM(core, frames: count)
                    XCTAssertEqual(pcm, Array(offline.block.interleavedPCM[rendered..<(rendered + count)]))
                    XCTAssertEqual(pcm, harness.audioEngine.renderForTesting(frameCount: count))
                    rendered += count
                }
                let consumed = harness.traceWriter.events.filter { $0.adapterEventCategory == "step_update" }
                XCTAssertEqual(consumed.count, planned.count)
                for event in planned {
                    let actual = try XCTUnwrap(consumed.first { $0.plannedEventID == event.id })
                    guard case let .stepUpdate(_, step) = event.action else { return XCTFail("Missing shared vibrato pitch target") }
                    XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
                    XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
                    XCTAssertEqual(try XCTUnwrap(actual.sampleStepAfter), step, accuracy: 1e-12)
                }
            }
        }
    }

    @MainActor
    func testVibratoEmptyRoutesKeepLaterPitchAndExactRuntimeFramesAcrossBothModesAndRates() throws {
        let fixture = try referenceXMFixtureURL("generated/vibrato-empty-route-state.xm")
        let parsed = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: fixture.path), modulePath: fixture.path)
        for linear in [true, false] {
            let song = PlaybackSong(title: parsed.title, orders: parsed.orders, patternsByIndex: parsed.patternsByIndex,
                instrumentsByIndex: parsed.instrumentsByIndex, restartOrderIndex: parsed.restartOrderIndex,
                endBehavior: parsed.endBehavior, initialTiming: parsed.initialTiming, usesLinearFrequencyTable: linear,
                xmSampleSlotProvenanceByInstrument: parsed.xmSampleSlotProvenanceByInstrument)
            for rate in [44_100.0, 48_000] {
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
                let end = try XCTUnwrap(runtime.plannedSongEndFrame)
                let offline = PlaybackSongOfflineRenderer().render(.init(song: song, config: config, frames: end))
                XCTAssertEqual(runtime.plan, offline.plan)
                XCTAssertEqual(offline.plan.pattern.events.map(\.row), [1, 3, 6])
                XCTAssertEqual(offline.plan.xmChannelRows.map { $0.controls.vibratoPhase }, [0, 60, 120, 180, 44, 164, 28, 28])
                for row in [2, 4, 5] {
                    XCTAssertNil(offline.plan.xmChannelRows[row].controls.activeEventIndex)
                }
                let planned = runtime.events.filter { $0.categories.contains("vibrato_update") }
                XCTAssertEqual(planned.count, 16)
                XCTAssertEqual(runtime.events.filter { $0.categories.contains("note_trigger") }.map(\.source.rowIndex), [1, 3, 6])
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 4096,
                    outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: rate)
                harness.engine.load(song: song)
                harness.engine.play(from: nil)
                defer { harness.engine.stop() }
                var rendered = 0
                while rendered < end {
                    let count = min(4093, end - rendered)
                    let pcm = renderRuntimePCM(core, frames: count)
                    XCTAssertEqual(pcm, Array(offline.block.interleavedPCM[rendered..<(rendered + count)]))
                    XCTAssertEqual(pcm, harness.audioEngine.renderForTesting(frameCount: count))
                    rendered += count
                }
                let consumed = harness.traceWriter.events.filter { $0.adapterEventCategory == "step_update" }
                XCTAssertEqual(consumed.count, planned.count)
                for event in planned {
                    let actual = try XCTUnwrap(consumed.first { $0.plannedEventID == event.id })
                    guard case let .stepUpdate(_, step) = event.action else { return XCTFail("Missing vibrato pitch target") }
                    XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
                    XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
                    XCTAssertEqual(try XCTUnwrap(actual.sampleStepAfter), step, accuracy: 1e-12)
                    if event.source.rowIndex == 3 {
                        let periods = linear ? [4615.0, 4605, 4593, 4583, 4575] : [1719.0, 1709, 1697, 1687, 1679]
                        let period = periods[event.syntheticTick - 1]
                        let expected = (linear
                            ? PlaybackSongSyntheticAdapter.playbackStep(linearPeriod: period, baseSampleRate: 8363, outputSampleRate: rate)
                            : PlaybackSongSyntheticAdapter.playbackStep(amigaPeriod: period*4, baseSampleRate: 8363, outputSampleRate: rate))!
                        XCTAssertEqual(step, expected, accuracy: 1e-12)
                        XCTAssertEqual(event.scheduledFrame, Int(rate / 50) * (18 + event.syntheticTick))
                    }
                }
            }
        }
    }

    @MainActor
    func testVibratoFixturePlansAndAppliesIdenticalPitchAtEveryRuntimeFrame() throws {
        let fixture = try referenceXMFixtureURL("generated/vibrato-semantics.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixture.path)
        let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixture.path)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let end = try XCTUnwrap(runtime.plannedSongEndFrame)
        let offline = PlaybackSongOfflineRenderer().render(PlaybackSongOfflineRenderRequest(
            song: song, config: MixerRenderConfig(sampleRate: 48_000, channelCount: 1), frames: end
        ))
        XCTAssertEqual(runtime.plan, offline.plan)
        let semantics = offline.diagnostics.vibratoEffects
        XCTAssertTrue(semantics.allSatisfy(\.applied))
        XCTAssertTrue(semantics.contains { $0.effectType == 0x06 })
        for (row, phases, magnitudes, deltas) in [
            (1, [0, 16, 32, 48, 64], [0, 97, 180, 235, 255], [0, 24, 45, 58, 63]),
            (2, [80, 96, 112, 128, 144], [235, 180, 97, 0, 97], [58, 45, 24, 0, -24]),
            (42, [80, 96, 112, 128, 144], [235, 180, 97, 0, 97], [58, 45, 24, 0, -24]),
        ] {
            let diagnostic = try XCTUnwrap(semantics.first { $0.source.rowIndex == row })
            XCTAssertEqual(diagnostic.currentLinearPeriodBefore, row == 1 ? 4_608 : 4_671)
            let updates = diagnostic.stepUpdates.filter { $0.vibrato != nil }
            XCTAssertEqual(updates.count, 5)
            for (index, update) in updates.enumerated() {
                let tick = try XCTUnwrap(update.vibrato)
                XCTAssertEqual(tick.phaseBefore, phases[index])
                XCTAssertEqual(tick.phaseAfter, (phases[index] + 16) & 255)
                XCTAssertEqual(tick.waveformMagnitude, magnitudes[index])
                XCTAssertEqual(tick.waveformSign, phases[index] < 128 ? 1 : -1)
                XCTAssertEqual(tick.depth, 8)
                XCTAssertEqual(tick.signedReferenceDelta, deltas[index])
                XCTAssertEqual(update.linearPeriodAfter, Double(4_608 + deltas[index]))
            }
        }
        let planned = runtime.events.filter { $0.categories.contains("vibrato_update") }
        XCTAssertEqual(planned.count, semantics.reduce(0) { $0 + $1.stepUpdates.count })
        for diagnostic in semantics {
            let events = planned.filter { $0.source == diagnostic.source }
            XCTAssertEqual(events.count, diagnostic.stepUpdates.count)
            for (event, update) in zip(events, diagnostic.stepUpdates) {
                XCTAssertEqual(event.syntheticTick, update.syntheticTick)
                XCTAssertEqual(event.effectType, diagnostic.effectType)
                XCTAssertEqual(event.effectParam, diagnostic.effectParam)
                XCTAssertEqual(event.scheduledFrame, update.scheduledFrame)
                XCTAssertEqual(event.scheduledFrame, event.source.rowIndex * 5_760 + event.syntheticTick * 960)
                guard case let .stepUpdate(_, step) = event.action else { return XCTFail("Expected pitch update") }
                XCTAssertEqual(step, update.playbackStepAfter)
                XCTAssertEqual(step, PlaybackSongSyntheticAdapter.playbackStep(linearPeriod: update.linearPeriodAfter, baseSampleRate: 8363, outputSampleRate: 48000)!,
                               accuracy: 1e-12)
            }
        }

        let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 48_000)
        harness.engine.load(song: song)
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        var rendered = 0
        while rendered < end {
            // These callbacks cross tick boundaries, exercising exact in-callback application.
            let count = min(4_093, end - rendered)
            _ = harness.audioEngine.renderForTesting(frameCount: count)
            rendered += count
        }
        let consumed = harness.traceWriter.events.filter { $0.adapterEventCategory == "step_update" }
        XCTAssertEqual(consumed.count, planned.count)
        XCTAssertTrue(consumed.contains { $0.runtimeAction == "c_mixer_update_step_applied" })
        for event in planned {
            let actual = try XCTUnwrap(consumed.first { $0.plannedEventID == event.id })
            guard case let .stepUpdate(_, step) = event.action else { return XCTFail("Expected pitch update") }
            XCTAssertEqual(actual.plannedSourceRowIndex, event.source.rowIndex)
            XCTAssertEqual(actual.plannedSourceTickInRow, event.syntheticTick)
            XCTAssertEqual(actual.effectType, event.effectType.map { String(format: "%02X", $0) })
            XCTAssertEqual(actual.effectParam, event.effectParam.map { String(format: "%02X", $0) })
            XCTAssertEqual(actual.plannedEventFrame, event.scheduledFrame)
            XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame))
            XCTAssertEqual(actual.plannedVsAppliedDelta, 0)
            XCTAssertEqual(actual.eventApplicationTiming, "exact_frame")
            XCTAssertEqual(try XCTUnwrap(actual.sampleStepAfter), step, accuracy: 1e-12)
            let diagnostic = try XCTUnwrap(semantics.first { $0.source == event.source })
            let update = try XCTUnwrap(diagnostic.stepUpdates.first { $0.syntheticTick == event.syntheticTick })
            XCTAssertEqual(try XCTUnwrap(actual.sampleStepBefore), update.playbackStepBefore, accuracy: 1e-12)
            XCTAssertTrue(["update_applied", "update_suppressed_no_change"].contains(actual.updateDisposition ?? ""))
        }
    }

    @MainActor
    func testPortamentoFixturesApplyOfflinePitchUpdatesAtPlannedRuntimeFrames() throws {
        for name in ["portamento-scaling-linear", "portamento-scaling-amiga"] {
            let fixtureURL = try referenceXMFixtureURL("generated/\(name).xm")
            let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
            let song = try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)
            let offline = PlaybackSongSyntheticAdapter.adapt(
                song, startOrderIndex: 0, orderCount: song.orders.count, sampleRate: 48_000
            )
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
            XCTAssertEqual(runtime.plan, offline, name)
            let diagnostics = offline.diagnostics
            let semanticUpdates = (
                diagnostics.portamentoSlideEffects.flatMap(\.stepUpdates) +
                diagnostics.tonePortamentoEffects.flatMap(\.stepUpdates) +
                diagnostics.finePortamentoUpEffects.flatMap(\.stepUpdates) +
                diagnostics.finePortamentoDownEffects.flatMap(\.stepUpdates) +
                diagnostics.extraFinePortamentoEffects.flatMap(\.stepUpdates)
            ).sorted { $0.scheduledFrame < $1.scheduledFrame }
            let planned = runtime.events.filter {
                if case .stepUpdate = $0.action { return true }
                return false
            }
            XCTAssertFalse(semanticUpdates.isEmpty, name)
            XCTAssertEqual(planned.count, semanticUpdates.count, name)
            for (event, update) in zip(planned, semanticUpdates) {
                XCTAssertEqual(event.syntheticTick, update.syntheticTick, name)
                XCTAssertEqual(event.scheduledFrame, update.scheduledFrame, name)
                XCTAssertEqual(event.scheduledFrame, event.source.rowIndex * 5_760 + event.syntheticTick * 960, name)
                if case let .stepUpdate(_, step) = event.action {
                    XCTAssertEqual(step, update.playbackStepAfter, name)
                }
            }

            let harness = makeRuntimeCMixerPlaybackHarness(sampleRate: 48_000)
            harness.engine.load(song: song)
            harness.engine.play(from: nil)
            defer { harness.engine.stop() }
            var rendered = 0
            let end = try XCTUnwrap(runtime.plannedSongEndFrame)
            while rendered < end {
                // Incommensurate callback boundaries exercise exact in-callback event application.
                let count = min(4_093, end - rendered)
                _ = harness.audioEngine.renderForTesting(frameCount: count)
                rendered += count
            }
            let applied = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_update_step_applied" }
            XCTAssertEqual(applied.count, planned.count, name)
            for (actual, pair) in zip(applied, zip(planned, semanticUpdates)) {
                let (event, update) = pair
                XCTAssertEqual(actual.plannedSourceRowIndex, event.source.rowIndex, name)
                XCTAssertEqual(actual.plannedSourceTickInRow, event.syntheticTick, name)
                XCTAssertEqual(actual.plannedEventFrame, event.scheduledFrame, name)
                XCTAssertEqual(actual.eventAppliedFrame, UInt64(event.scheduledFrame), name)
                XCTAssertEqual(actual.plannedVsAppliedDelta, 0, name)
                XCTAssertEqual(actual.eventApplicationTiming, "exact_frame", name)
                XCTAssertEqual(try XCTUnwrap(actual.sampleStepBefore), update.playbackStepBefore, accuracy: 1e-12, name)
                XCTAssertEqual(try XCTUnwrap(actual.sampleStepAfter), update.playbackStepAfter, accuracy: 1e-12, name)
            }
            let appliedNotes = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }
            XCTAssertEqual(appliedNotes.count, offline.pattern.events.count, name)
        }
    }

    func testSampleTimePositionResolverHandlesEndOfRangeSafely() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 1],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let plan = try XCTUnwrap(RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100).plan)
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)

        let position = try XCTUnwrap(resolver.position(atFrame: 10_000))

        XCTAssertEqual(position.source, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
        XCTAssertEqual(position.tickInRow, 0)
        XCTAssertEqual(position.status, "at_or_after_end")
    }

    private func makeLongFollowResolverSong() -> PlaybackSong {
        let orderPatternIndices = Array(0...36)
        var patternRowsByIndex = [Int: [PlaybackRow]]()
        for patternIndex in orderPatternIndices {
            patternRowsByIndex[patternIndex] = (0..<128).map { makePlaybackRow(index: $0) }
        }
        patternRowsByIndex[35]?[0x4D] = makePlaybackRow(index: 0x4D)
        patternRowsByIndex[35]?[0x4E] = makePlaybackRow(index: 0x4E, note: 64, instrument: 0, effectType: 0x03, effectParam: 0x00)
        patternRowsByIndex[35]?[0x4F] = makePlaybackRow(index: 0x4F, volumeColumn: 0x40)
        patternRowsByIndex[35]?[0x50] = makePlaybackRow(index: 0x50, note: 49, instrument: 1)
        return makePlaybackSong(
            orderPatternIndices: orderPatternIndices,
            patternRowsByIndex: patternRowsByIndex,
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
    }

    private func rowTiming(
        in plan: PlaybackSongSyntheticPlan,
        orderIndex: Int,
        rowIndex: Int
    ) throws -> PlaybackSongSyntheticRowTimingDiagnostic {
        try XCTUnwrap(plan.diagnostics.rowTiming.first {
            $0.source.orderIndex == orderIndex && $0.source.rowIndex == rowIndex
        })
    }

    func testSampleTimePositionResolverMapsLongTimelineAcrossMultiOrderBoundary() throws {
        let song = makeLongFollowResolverSong()
        let plan = PlaybackSongSyntheticAdapter.adapt(
            song,
            startOrderIndex: 0,
            orderCount: song.orders.count,
            sampleRate: 100
        )
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)
        let targetTiming = try rowTiming(in: plan, orderIndex: 35, rowIndex: 0x51)
        let target = try XCTUnwrap(resolver.position(atFrame: targetTiming.rowStartFrame))

        XCTAssertEqual(target.source, PlaybackPosition(orderIndex: 35, patternIndex: 35, rowIndex: 0x51))
        XCTAssertEqual(target.tickInRow, 0)
        XCTAssertEqual(target.status, "in_range")
        XCTAssertEqual(target.frame, targetTiming.rowStartFrame)
    }

    func testSampleTimePositionResolverHandlesHighRowsAndOrderTransition() throws {
        let song = makeLongFollowResolverSong()
        let plan = PlaybackSongSyntheticAdapter.adapt(
            song,
            startOrderIndex: 0,
            orderCount: song.orders.count,
            sampleRate: 100
        )
        let resolver = PlaybackSongSampleTimePositionResolver(plan: plan)
        let row4E = try rowTiming(in: plan, orderIndex: 35, rowIndex: 0x4E)
        let row4F = try rowTiming(in: plan, orderIndex: 35, rowIndex: 0x4F)
        let row7F = try rowTiming(in: plan, orderIndex: 35, rowIndex: 0x7F)
        let order36 = try rowTiming(in: plan, orderIndex: 36, rowIndex: 0)

        XCTAssertEqual(try XCTUnwrap(resolver.position(atFrame: row4E.rowStartFrame)).source, PlaybackPosition(orderIndex: 35, patternIndex: 35, rowIndex: 0x4E))
        XCTAssertEqual(try XCTUnwrap(resolver.position(atFrame: row4F.rowStartFrame)).source, PlaybackPosition(orderIndex: 35, patternIndex: 35, rowIndex: 0x4F))
        XCTAssertEqual(try XCTUnwrap(resolver.position(atFrame: order36.rowStartFrame - 1)).source, PlaybackPosition(orderIndex: 35, patternIndex: 35, rowIndex: 0x7F))
        XCTAssertEqual(try XCTUnwrap(resolver.position(atFrame: row7F.rowStartFrame)).source, PlaybackPosition(orderIndex: 35, patternIndex: 35, rowIndex: 0x7F))
        XCTAssertEqual(try XCTUnwrap(resolver.position(atFrame: order36.rowStartFrame)).source, PlaybackPosition(orderIndex: 36, patternIndex: 36, rowIndex: 0))
    }

    func testFullRunAndDirectStartResolverMappingsAgreeAfterBaseFrameAdjustment() throws {
        let song = makeLongFollowResolverSong()
        let fullPlan = PlaybackSongSyntheticAdapter.adapt(
            song,
            startOrderIndex: 0,
            orderCount: song.orders.count,
            sampleRate: 100
        )
        let directPlan = PlaybackSongSyntheticAdapter.adapt(
            song,
            startOrderIndex: 34,
            orderCount: 3,
            sampleRate: 100
        )
        let fullResolver = PlaybackSongSampleTimePositionResolver(plan: fullPlan)
        let directResolver = PlaybackSongSampleTimePositionResolver(plan: directPlan)
        let fullBase = try rowTiming(in: fullPlan, orderIndex: 34, rowIndex: 0)
        let fullTarget = try rowTiming(in: fullPlan, orderIndex: 35, rowIndex: 0x51)
        let directTarget = try rowTiming(in: directPlan, orderIndex: 35, rowIndex: 0x51)
        let fullPosition = try XCTUnwrap(fullResolver.position(atFrame: fullTarget.rowStartFrame))
        let directPosition = try XCTUnwrap(directResolver.position(atFrame: directTarget.rowStartFrame))

        XCTAssertEqual(fullPosition.source, directPosition.source)
        XCTAssertEqual(fullPosition.tickInRow, directPosition.tickInRow)
        XCTAssertEqual(fullPosition.frame - fullBase.rowStartFrame, directPosition.frame)
    }

    @MainActor
    private func makeRuntimeCMixerPlaybackHarness(
        backend: RuntimeAudioBackend = .cMixer,
        sampleRate: Double = 100,
        channelCount: Int = 1,
        prewarmScheduler: RuntimeAdapterPlanPrewarmScheduling = TestRuntimeAdapterPlanPrewarmScheduler(),
        environment: [String: String] = [:]
    ) -> (
        engine: PlaybackEngine,
        audioEngine: RuntimeCMixerAudioEngine,
        traceWriter: TestRuntimeCMixerTraceWriter
    ) {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            backend: backend,
            sampleRate: sampleRate,
            channelCount: channelCount,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            songEndTailPolicy: RuntimeCMixerSongEndTailPolicy.resolve(environment: environment),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        return (
            PlaybackEngine(
                audioEngine: audioEngine,
                runtimeCMixerTraceWriter: traceWriter,
                startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: prewarmScheduler,
                environment: environment
            ),
            audioEngine,
            traceWriter
        )
    }

    @MainActor
    func testPlaybackEngineFirstPlayReportsRuntimeAdapterPlanGenerationTimeForBothHosts() throws {
        for backend in [RuntimeAudioBackend.cMixer, .cMixerCoreAudio] {
            let harness = makeRuntimeCMixerPlaybackHarness(backend: backend)
            let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 128), baseSampleRate: 100)
            harness.engine.load(song: makePlaybackSong(
                orderPatternIndices: [2],
                patternRowsByIndex: [
                    2: [makePlaybackRow(index: 0, note: 49, instrument: 1)]
                ],
                instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
            ))

            let invalidated = try XCTUnwrap(harness.traceWriter.events.first { $0.runtimeAction == "adapter_plan_configured" })
            XCTAssertEqual(invalidated.runtimeAudioBackend, backend.diagnosticName)
            XCTAssertEqual(invalidated.adapterPlanGenerated, false)
            XCTAssertEqual(invalidated.plannedEventCount, 0)
            XCTAssertNil(invalidated.adapterPlanGenerationMS)
            XCTAssertFalse(harness.audioEngine.hasRuntimeAdapterEventPlan)

            harness.engine.play(from: nil)

            let configuredEvents = harness.traceWriter.events.filter { $0.runtimeAction == "adapter_plan_configured" }
            XCTAssertEqual(configuredEvents.count, 2)
            let configured = try XCTUnwrap(configuredEvents.last)
            XCTAssertEqual(configured.runtimeAudioBackend, backend.diagnosticName)
            XCTAssertEqual(configured.adapterPlanGenerated, true)
            XCTAssertEqual(configured.plannedEventCount, 2) // Trigger plus immediate final target.
            XCTAssertGreaterThanOrEqual(configured.adapterPlanGenerationMS ?? -1, 0)
            XCTAssertTrue(harness.audioEngine.hasRuntimeAdapterEventPlan)
            XCTAssertNil(harness.traceWriter.events.first { $0.runtimeAction == "backend_prepared" })
            XCTAssertNil(harness.traceWriter.events.first { $0.runtimeAction == "backend_start" })
        }
    }

    @MainActor
    func testRuntimeCMixerSongEndTailSilencesBothRuntimeBackendsAndReportsDiagnostics() throws {
        for backend in [RuntimeAudioBackend.cMixer, .cMixerCoreAudio] {
            let traceWriter = TestRuntimeCMixerTraceWriter()
            let audioEngine = RuntimeCMixerAudioEngine(
                backend: backend,
                sampleRate: 10,
                channelCount: 1,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                    RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
                ]),
                songEndTailPolicy: RuntimeCMixerSongEndTailPolicy(
                    tailSeconds: 0.2,
                    tailPolicy: "test_runtime_tail_seconds",
                    configurationWarning: nil
                ),
                startsOutputHostOnDemand: false,
                traceWriter: traceWriter
            )
            let sample = makePlaybackSample(pcm: [1, 1], baseSampleRate: 10, loopStart: 0, loopLength: 2, loopType: 1)

            audioEngine.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0))
            audioEngine.configureAdapterEventScheduleForTesting([], runtimeFrameOffset: 0, plannedSongEndFrame: 2)

            let output = audioEngine.renderForTesting(frameCount: 6)
        XCTAssertPCMEqual(output, [0, 1, 1, 1, 0, 0])

            let snapshot = audioEngine.snapshotForTesting()
            XCTAssertEqual(audioEngine.runtimeAudioBackend, backend)
            XCTAssertEqual(snapshot.plannedSongEndFrame, 2)
            XCTAssertEqual(snapshot.runtimeTailFrames, 2)
            XCTAssertEqual(snapshot.songEndStopFrame, 4)
            XCTAssertEqual(snapshot.runtimeFrameAtPlannedSongEnd, 2)
            XCTAssertEqual(snapshot.runtimeFrameAtSongEndTailStop, 4)
            XCTAssertEqual(snapshot.activeVoiceCountAtPlannedSongEnd, 1)
            XCTAssertEqual(snapshot.loadedVoiceCountAtPlannedSongEnd, 1)
            XCTAssertEqual(snapshot.activeVoiceCountAtTailStop, 1)
            XCTAssertEqual(snapshot.loadedVoiceCountAtTailStop, 1)
            XCTAssertEqual(snapshot.activeVoiceCount, 0)
            XCTAssertEqual(snapshot.loadedVoiceCount, 0)
            XCTAssertTrue(snapshot.eventQueueExhausted)

            audioEngine.stopAll(context: nil, reason: "runtime_song_end_tail")
            let stopEvent = try XCTUnwrap(traceWriter.events.last { $0.runtimeAction == "c_mixer_clear_all" })
            XCTAssertEqual(stopEvent.runtimeAudioBackend, backend.diagnosticName)
            XCTAssertEqual(stopEvent.stopReason, "song_end_tail")
            XCTAssertEqual(stopEvent.runtimeFrameAtSongEndTailStop, 4)
            XCTAssertEqual(stopEvent.activeVoiceCountAtTailStop, 1)
            XCTAssertEqual(stopEvent.loadedVoiceCountAtTailStop, 1)
            XCTAssertEqual(stopEvent.eventQueueExhausted, true)
            XCTAssertEqual(stopEvent.captureCapTriggeredPlaybackStop, false)
        }
    }

    @MainActor
    func testRuntimeCMixerStopReasonDiagnosticsDistinguishDebugStopAndCaptureCap() throws {
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("debug-stop-capture-\(UUID().uuidString).wav")
        defer {
            try? FileManager.default.removeItem(at: captureURL)
        }
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            sampleRate: 100,
            channelCount: 1,
            captureConfiguration: RuntimeCMixerCaptureConfiguration(
                url: captureURL,
                pathName: captureURL.lastPathComponent,
                seconds: 0.02,
                secondsPolicy: "env_runtime_capture_seconds",
                configurationWarning: nil
            ),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )

        _ = audioEngine.renderForTesting(frameCount: 3)
        audioEngine.stopAll(context: nil, reason: "debug_stop_after_seconds")

        let stopEvent = try XCTUnwrap(traceWriter.events.last { $0.runtimeAction == "c_mixer_clear_all" })
        let captureEvent = try XCTUnwrap(traceWriter.events.last { $0.runtimeAction == "capture_truncated" })

        XCTAssertEqual(stopEvent.stopReason, "debug_stop")
        XCTAssertEqual(stopEvent.captureCapTriggeredPlaybackStop, false)
        XCTAssertEqual(captureEvent.stopReason, "capture_cap_only")
        XCTAssertEqual(captureEvent.captureTruncated, true)
        XCTAssertEqual(captureEvent.captureCapTriggeredPlaybackStop, false)
    }

    @MainActor
    func testRuntimeCMixerDebugStopStillStopsPlaybackBeforeSongEndTail() throws {
        let harness = makeRuntimeCMixerPlaybackHarness(environment: [
            RuntimeCMixerSongEndTailPolicy.tailSecondsEnvironmentKey: "3"
        ])
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 2],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        harness.engine.stopFromDebugTimer()

        XCTAssertEqual(harness.engine.state.mode, .stopped)
        let stopEvent = try XCTUnwrap(harness.traceWriter.events.last { $0.runtimeAction == "c_mixer_clear_all" })
        XCTAssertEqual(stopEvent.stopReason, "debug_stop")
        XCTAssertNil(stopEvent.runtimeFrameAtSongEndTailStop)
    }

    @MainActor
    func testPlaybackEngineGenericAudioOutputPublishesTimerFollowPosition() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 2],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.play(from: nil)
        engine.advanceOneTick()

        XCTAssertEqual(positions, [
            PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0),
            PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1)
        ])
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(engine.currentPublishedFollowPosition?.position, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(engine.currentPublishedFollowPosition?.source, .playbackTimer)
    }

    @MainActor
    func testZeroStepHoldKeepsRenderedSampleTimeAndPlaybackFollowAdvancing() throws {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: (0..<64).map { Float($0) / 128 }, baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 5],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1), makePlaybackRow(index: 1)],
                5: [makePlaybackRow(index: 0), makePlaybackRow(index: 1)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 2, bpm: 25)
        ))
        harness.engine.play(from: nil)
        defer { harness.engine.stop() }
        let timerPosition = try XCTUnwrap(harness.engine.currentPosition)
        _ = harness.audioEngine.renderForTesting(frameCount: 3)
        harness.audioEngine.configureAdapterEventScheduleForTesting([
            RuntimeCMixerAdapterEvent(id: 1, source: timerPosition, channelIndex: 0,
                syntheticTick: 0, scheduledFrame: 3,
                action: .stepUpdate(activeEventIndex: 0, playbackStep: 0), categories: ["step_update"])
        ], runtimeFrameOffset: 0)

        // At 100 Hz and BPM 25 each tick is 10 frames; the playback timer stays idle.
        var renderedFrames = 3
        for (frame, order, pattern, row, tick) in [
            (9, 0, 2, 0, 0), (10, 0, 2, 0, 1), (20, 0, 2, 1, 0),
            (40, 1, 5, 0, 0), (50, 1, 5, 0, 1)
        ] {
            let count = frame - renderedFrames
            let pcm = harness.audioEngine.renderForTesting(frameCount: count)
            // The ramp sample stays at source frame 3 throughout the hold.
            XCTAssertEqual(pcm, Array(repeating: Float(3) / 128, count: count))
            let snapshot = harness.audioEngine.snapshotForTesting()
            XCTAssertEqual(snapshot.activeVoiceCount, 1)
            XCTAssertEqual(snapshot.currentFrame, UInt64(frame))
            XCTAssertEqual(snapshot.renderedFrameCount, UInt64(frame))
            let follow = try XCTUnwrap(harness.audioEngine.playbackFollowPosition(
                timerPosition: timerPosition, timerTickInRow: 0
            ))
            XCTAssertEqual(follow.source, .cMixerSampleTime)
            XCTAssertEqual(follow.sampleTimeFrame, frame)
            XCTAssertEqual(follow.position, PlaybackPosition(orderIndex: order, patternIndex: pattern, rowIndex: row))
            XCTAssertEqual(follow.tickInRow, tick)
            renderedFrames = frame
        }
        XCTAssertEqual(harness.engine.currentPosition, timerPosition)
        let hold = try XCTUnwrap(harness.traceWriter.events.first { $0.runtimeAction == "c_mixer_update_step_applied" })
        XCTAssertEqual(hold.sampleStepAfter, 0)
        XCTAssertEqual(hold.eventAppliedFrame, 3)
    }

    @MainActor
    func testRuntimeCMixerPlaybackFollowPublishesSampleTimePosition() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 3],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))
        var positions = [PlaybackPosition]()
        harness.engine.positionDidChange = { positions.append($0) }

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 25)
        harness.engine.advanceOneTick()

        XCTAssertEqual(harness.engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2))
        XCTAssertEqual(positions.last, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2))
        XCTAssertEqual(harness.engine.currentPublishedFollowPosition?.source, .cMixerSampleTime)
        XCTAssertEqual(harness.engine.currentPublishedFollowPosition?.position, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2))
        XCTAssertEqual(harness.engine.currentPublishedFollowPosition?.sampleTimeFrame, 25)
        XCTAssertEqual(harness.engine.currentPublishedFollowPosition?.syntheticRow, 2)
    }

    @MainActor
    func testRuntimeCMixerFollowPublicationContinuesAfterUnresolvedProviderResult() {
        let audioEngine = TestRuntimeFollowAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioEngine, startsRealtimeTimer: false)
        let row1 = PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1)
        let row2 = PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2)
        audioEngine.followPositions = [
            nil,
            PlaybackFollowPosition(position: row1, tickInRow: 0, source: .cMixerSampleTime, sampleTimeFrame: 10, sampleTimeStatus: "in_range", syntheticRow: 1),
            PlaybackFollowPosition(position: row2, tickInRow: 0, source: .cMixerSampleTime, sampleTimeFrame: 20, sampleTimeStatus: "in_range", syntheticRow: 2)
        ]
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 3],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.play(from: nil)
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertEqual(positions.last, row2)
        XCTAssertEqual(engine.currentPublishedFollowPosition?.source, .cMixerSampleTime)
        XCTAssertEqual(audioEngine.recordedFollowEvents.first?.resolverFailureReason, "resolver_unresolved")
        XCTAssertNil(audioEngine.recordedFollowEvents.last?.resolverFailureReason)
    }

    @MainActor
    func testRuntimeCMixerTraceIncludesPublishedFollowPositionSource() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 3],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))
        var consumedPositions = [PlaybackPosition]()
        harness.engine.positionDidChange = { consumedPositions.append($0) }

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 25)
        harness.engine.advanceOneTick()

        let publishedEvents = harness.traceWriter.events.filter {
            $0.runtimeAction == "playback_follow_position_published"
        }
        let latest = publishedEvents.last
        XCTAssertEqual(latest?.publishedPlaybackFollowPositionSource, "c_mixer_sample_time")
        XCTAssertEqual(latest?.publishedPlaybackFollowOrderIndex, 0)
        XCTAssertEqual(latest?.publishedPlaybackFollowPatternIndex, 2)
        XCTAssertEqual(latest?.publishedPlaybackFollowRowIndex, 2)
        XCTAssertEqual(latest?.publishedPlaybackFollowTickInRow, 0)
        XCTAssertEqual(latest?.publishedPlaybackFollowSampleTimeFrame, 25)
        XCTAssertEqual(latest?.publishedPlaybackFollowSyntheticRow, 2)
        XCTAssertEqual(latest?.publishedPlaybackFollowToCMixerFrameDelta, 0)
        XCTAssertEqual(latest?.publishedPlaybackFollowToCMixerRowDelta, 0)
        // Frame deltas measure from the current tick's start (20), not a stale
        // timer row (10); the one captured C head is five frames into that tick.
        XCTAssertEqual(latest?.playbackEngineToPublishedPlaybackFollowFrameDelta, 5)
        XCTAssertEqual(latest?.playbackEngineToPublishedPlaybackFollowRowDelta, 0)
        XCTAssertEqual(latest?.playbackEngineToCMixerFrameDelta, 5)
        XCTAssertEqual(latest?.followPublishedCount, 2)
        XCTAssertEqual(latest?.followConsumedCount, 2)
        XCTAssertEqual(latest?.followDroppedCount, 0)
        XCTAssertEqual(latest?.followSuppressedCount, 0)
        XCTAssertEqual(latest?.followUnresolvedPositionCount, 0)
        XCTAssertEqual(latest?.followLastPublishedOrder, 0)
        XCTAssertEqual(latest?.followLastPublishedRow, 2)
        XCTAssertEqual(latest?.followLastConsumedOrder, 0)
        XCTAssertEqual(latest?.followLastConsumedRow, 2)
        XCTAssertEqual(latest?.followSampleFrame, 25)
        XCTAssertNil(latest?.followResolverFailureReason)
        XCTAssertEqual(consumedPositions.last, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2))
    }

    @MainActor
    func testRuntimeCMixerFollowPublicationCanBeDisabledForDiagnostics() {
        let harness = makeRuntimeCMixerPlaybackHarness(environment: [
            RuntimeCMixerDiagnosticEnvironment.disableFollowPublicationEnvironmentKey: "1"
        ])
        var publishedPositions = [PlaybackPosition]()
        harness.engine.positionDidChange = { position in
            publishedPositions.append(position)
        }
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 2],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 25)
        harness.engine.advanceOneTick()

        XCTAssertTrue(publishedPositions.isEmpty)
        let latest = harness.traceWriter.events.last { $0.runtimeAction == "playback_follow_position_published" }
        XCTAssertEqual(latest?.playbackFollowPublicationDisabled, true)
        XCTAssertEqual(latest?.playbackFollowPublicationCount, 0)
        XCTAssertEqual(latest?.playbackFollowPublicationSuppressedCount, 2)
        XCTAssertEqual(latest?.followPublishedCount, 0)
        XCTAssertEqual(latest?.followConsumedCount, 0)
        XCTAssertEqual(latest?.followSuppressedCount, 2)
        XCTAssertEqual(latest?.followDroppedCount, 0)
    }

    @MainActor
    func testRuntimeCMixerHeldFollowPublishesSampleTimeAfterPlaybackTimerEnd() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        defer {
            harness.engine.stop()
        }
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 3, 4],
            patternRowCounts: [2: 2, 3: 2, 4: 2],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))
        var positions = [PlaybackPosition]()
        harness.engine.positionDidChange = { positions.append($0) }

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 35)
        for _ in 0..<6 {
            harness.engine.advanceOneTick()
        }
        _ = harness.audioEngine.renderForTesting(frameCount: 20)
        harness.engine.publishRuntimeCMixerHeldFollowPositionForTesting()

        XCTAssertEqual(harness.engine.state.isPlaying, true)
        XCTAssertEqual(positions.last, PlaybackPosition(orderIndex: 2, patternIndex: 4, rowIndex: 1))
        XCTAssertEqual(harness.engine.currentPublishedFollowPosition?.source, .cMixerSampleTime)
        XCTAssertEqual(harness.engine.currentPublishedFollowPosition?.sampleTimeFrame, 55)
    }

    @MainActor
    func testRuntimeCMixerStopPreservesPublishedSampleTimePosition() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 3],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 25)
        harness.engine.advanceOneTick()
        harness.engine.stop()

        XCTAssertEqual(harness.engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2))
        XCTAssertEqual(harness.traceWriter.events.last { $0.runtimeAction == "spacebarStop" }, nil)
        let stopEvent = harness.traceWriter.events.last { $0.runtimeAction == "stop" }
        XCTAssertEqual(stopEvent?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(stopEvent?.previousRowIndex, 2)
        XCTAssertEqual(stopEvent?.nextRowIndex, 2)
        XCTAssertEqual(stopEvent?.reason, "transport_stop_preserve_position")
    }

    @MainActor
    func testRuntimeCMixerConsumesPlannedNoteEventsInsteadOfSimpleRuntimeNotes() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let engine = PlaybackEngine(
            audioEngine: audioEngine,
            runtimeCMixerTraceWriter: traceWriter,
            startsRealtimeTimer: false
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 512), baseSampleRate: 44_100)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [makePlaybackRow(index: 0, note: 49, instrument: 1)]],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: nil)
        _ = audioEngine.renderForTesting(frameCount: 16)

        let addVoice = traceWriter.events.first { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(addVoice?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(addVoice?.adapterPlanGenerated, true)
        XCTAssertEqual(addVoice?.adapterEventCategory, "note_trigger")
        XCTAssertEqual(addVoice?.plannedEventCount, 2)
        XCTAssertEqual(addVoice?.consumedPlannedEventCount, 1)
        XCTAssertEqual(addVoice?.runtimeEventCategory, "note_trigger")
        XCTAssertEqual(addVoice?.plannedEventFrame, 0)
        XCTAssertEqual(addVoice?.plannedRuntimeFrame, 0)
        XCTAssertEqual(addVoice?.plannedRuntimeFrameOffset, 0)
        XCTAssertEqual(addVoice?.runtimeApplicationFrame, 0)
        XCTAssertEqual(addVoice?.cMixerRenderedFrames, 0)
        XCTAssertEqual(addVoice?.cMixerPlaybackSeconds, 0)
        XCTAssertEqual(addVoice?.cMixerSampleTimeFrame, 0)
        XCTAssertEqual(addVoice?.cMixerSampleTimeOrderIndex, 0)
        XCTAssertEqual(addVoice?.cMixerSampleTimePatternIndex, 2)
        XCTAssertEqual(addVoice?.cMixerSampleTimeRowIndex, 0)
        XCTAssertEqual(addVoice?.cMixerSampleTimeTickInRow, 0)
        XCTAssertEqual(addVoice?.playbackEngineOrderIndex, 0)
        XCTAssertEqual(addVoice?.playbackEnginePatternIndex, 2)
        XCTAssertEqual(addVoice?.playbackEngineRowIndex, 0)
        XCTAssertEqual(addVoice?.playbackEngineTickInRow, 0)
        XCTAssertEqual(addVoice?.playbackEngineToCMixerFrameDelta, 0)
        XCTAssertEqual(addVoice?.playbackEngineToCMixerPositionMismatch, false)
        XCTAssertEqual(addVoice?.eventFrameDelta, 0)
        XCTAssertEqual(addVoice?.eventApplicationTiming, "exact_frame")
        XCTAssertNil(traceWriter.events.first { $0.runtimeAction == "note_trigger" })
    }

    @MainActor
    func testRuntimeCMixerScheduledNoteInsideCallbackAppliesAtExactOffset() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0),
                    makePlaybackRow(index: 1, note: 49, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        let output = harness.audioEngine.renderForTesting(frameCount: 12)

        XCTAssertTrue(output[0..<10].allSatisfy { abs($0) < 0.000_001 })
        XCTAssertEqual(output[10], 0)
        XCTAssertGreaterThan(abs(output[11]), 0.000_001)
        let addVoice = harness.traceWriter.events.first { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(addVoice?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(addVoice?.adapterEventCategory, "note_trigger")
        XCTAssertEqual(addVoice?.plannedEventFrame, 10)
        XCTAssertEqual(addVoice?.plannedRuntimeFrame, 10)
        XCTAssertEqual(addVoice?.runtimeApplicationFrame, 10)
        XCTAssertEqual(addVoice?.eventAppliedFrame, 10)
        XCTAssertEqual(addVoice?.inCallbackOffset, 10)
        XCTAssertEqual(addVoice?.cMixerRenderedFrames, 10)
        XCTAssertEqual(addVoice?.cMixerPlaybackSeconds ?? -1, 0.1, accuracy: 0.000_001)
        XCTAssertEqual(addVoice?.cMixerSampleTimeFrame, 10)
        XCTAssertEqual(addVoice?.cMixerSampleTimeRowIndex, 1)
        XCTAssertEqual(addVoice?.cMixerSampleTimeTickInRow, 0)
        XCTAssertEqual(addVoice?.playbackEngineToCMixerFrameDelta, 0)
        XCTAssertEqual(addVoice?.playbackEngineToCMixerPositionMismatch, false)
        XCTAssertEqual(addVoice?.plannedVsAppliedDelta, 0)
        XCTAssertEqual(addVoice?.eventApplicationTiming, "exact_frame")
        XCTAssertEqual(addVoice?.callbackStartFrame, 0)
        XCTAssertEqual(addVoice?.callbackEndFrame, 12)
        XCTAssertEqual(addVoice?.exactFrameAppliedEventCount, 1)
        XCTAssertEqual(addVoice?.callbackBoundaryAppliedEventCount, 0)
        XCTAssertEqual(addVoice?.latePlannedEventCount, 0)
        XCTAssertEqual(addVoice?.maxPlannedVsAppliedDelta, 0)
    }

    @MainActor
    func testRuntimeCMixerEventsAfterCallbackRemainQueuedUntilTheirFrame() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0),
                    makePlaybackRow(index: 1, note: 49, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        let firstCallback = harness.audioEngine.renderForTesting(frameCount: 10)

        XCTAssertTrue(firstCallback.allSatisfy { abs($0) < 0.000_001 })
        XCTAssertNil(harness.traceWriter.events.first { $0.runtimeAction == "c_mixer_add_voice" })
        XCTAssertEqual(
            harness.traceWriter.events.first { $0.runtimeAction == "adapter_event_schedule_configured" }?.eventQueueBacklogCount,
            2
        )

        _ = harness.audioEngine.renderForTesting(frameCount: 1)

        let addVoice = harness.traceWriter.events.first { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(addVoice?.plannedRuntimeFrame, 10)
        XCTAssertEqual(addVoice?.eventAppliedFrame, 10)
        XCTAssertEqual(addVoice?.inCallbackOffset, 0)
        XCTAssertEqual(addVoice?.plannedVsAppliedDelta, 0)
        XCTAssertEqual(addVoice?.eventApplicationTiming, "exact_frame")
        XCTAssertEqual(addVoice?.callbackStartFrame, 10)
        XCTAssertEqual(addVoice?.callbackEndFrame, 11)
    }

    @MainActor
    func testRuntimeCMixerStopAllowsPlannedScheduleToBeConfiguredAgain() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0),
                    makePlaybackRow(index: 1, note: 49, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 12)
        harness.engine.stop()
        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 12)

        let configuredEvents = harness.traceWriter.events.filter {
            $0.runtimeAction == "adapter_event_schedule_configured"
        }
        let addVoiceEvents = harness.traceWriter.events.filter {
            $0.runtimeAction == "c_mixer_add_voice"
        }

        XCTAssertEqual(configuredEvents.count, 2)
        XCTAssertEqual(addVoiceEvents.count, 2)
        // Stop captures row 1 at native frame 12. Its next cold Play begins
        // there, so the selected row's note is correctly scheduled at frame 0.
        XCTAssertEqual(harness.engine.currentPosition?.rowIndex, 1)
        XCTAssertEqual(addVoiceEvents.map(\.plannedRuntimeFrame), [10, 0])
        XCTAssertEqual(addVoiceEvents.map(\.eventAppliedFrame), [10, 0])
        XCTAssertEqual(addVoiceEvents.map(\.plannedVsAppliedDelta), [0, 0])
    }

    @MainActor
    func testRuntimeCMixerSameFrameBurstAppliesInDeterministicOrder() {
        let harness = makeRuntimeCMixerPlaybackHarness(channelCount: 2)
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    PlaybackRow(index: 0, cells: [
                        PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                        PlaybackCell(note: 53, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
                    ])
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 1)

        let addVoices = harness.traceWriter.events.filter { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(addVoices.map(\.channelIndex), [0, 1])
        XCTAssertEqual(addVoices.map(\.plannedRuntimeFrame), [0, 0])
        XCTAssertEqual(addVoices.map(\.eventAppliedFrame), [0, 0])
        XCTAssertEqual(addVoices.map(\.sameFrameBurstSize), [4, 4]) // Two triggers and two birth targets.
        XCTAssertEqual(addVoices.map(\.plannedVsAppliedDelta), [0, 0])
    }

    @MainActor
    func testRuntimeCMixerOrderBoundarySustainedVoiceUpdatePrecedesSameFrameNewNote() {
        let harness = makeRuntimeCMixerPlaybackHarness(channelCount: 2)
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 256), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowsByIndex: [
                2: [
                    PlaybackRow(index: 0, cells: [
                        PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                        PlaybackCell(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)
                    ])
                ],
                3: [
                    PlaybackRow(index: 0, cells: [
                        PlaybackCell(note: 0, instrument: 0, volumeColumn: 0x20, effectType: 0, effectParam: 0),
                        PlaybackCell(note: 53, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
                    ])
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 12)

        let sameFrameEvents = harness.traceWriter.events.filter {
            $0.eventAppliedFrame == 10 &&
                ["c_mixer_update_gain_pan_applied", "c_mixer_add_voice"].contains($0.runtimeAction)
        }
        XCTAssertEqual(sameFrameEvents.map(\.runtimeAction), [
            "c_mixer_update_gain_pan_applied",
            "c_mixer_add_voice"
        ])

        let gainUpdate = sameFrameEvents.first
        XCTAssertEqual(gainUpdate?.sameFrameBurstID, 10)
        XCTAssertEqual(gainUpdate?.sameFrameBurstEventOrdinal, 1)
        XCTAssertEqual(gainUpdate?.sameFrameBurstSize, 4)
        XCTAssertTrue(gainUpdate?.sameFrameBurstCategories?.contains("gain_pan_update") == true)
        XCTAssertTrue(gainUpdate?.sameFrameBurstCategories?.contains("note_trigger") == true)
        XCTAssertEqual(gainUpdate?.sameFrameBurstAffectedChannels, [0, 1])
        XCTAssertEqual(gainUpdate?.sameFrameBurstGainPanUpdateCount, 1)
        XCTAssertEqual(gainUpdate?.sameFrameBurstNoteTriggerCount, 1)
        XCTAssertEqual(gainUpdate?.sameFrameBurstReplacementRampCount, 0)
        XCTAssertEqual(gainUpdate?.sameFrameBurstActiveVoiceCountBefore, 1)
        XCTAssertEqual(gainUpdate?.sameFrameBurstActiveVoiceCountAfter, 2)
        XCTAssertEqual(gainUpdate?.sameFrameBurstNewVoicesStarted, 1)
        // This diagnostic counts retained associations per applied publication:
        // the scalar metadata and both generations' final targets retain theirs.
        XCTAssertEqual(gainUpdate?.sameFrameBurstSustainedVoicesCarried, 3)
        XCTAssertEqual(gainUpdate?.sameFrameBurstAtOrderStart, true)
        XCTAssertEqual(gainUpdate?.sameFrameBurstAtRowTransition, true)
        XCTAssertEqual(gainUpdate?.adapterActiveEventIndex, 0)
        XCTAssertEqual(gainUpdate?.adapterCurrentEventIndexBefore, 0)
        XCTAssertEqual(gainUpdate?.adapterCurrentEventIndexAfter, 0)
        XCTAssertEqual(gainUpdate?.adapterChannelAssociationRetained, true)
        XCTAssertEqual(gainUpdate?.adapterSustainedVoiceUpdate, true)

        let noteTrigger = sameFrameEvents.dropFirst().first
        XCTAssertEqual(noteTrigger?.sameFrameBurstEventOrdinal, 2)
        XCTAssertEqual(noteTrigger?.sameFrameBurstID, 10)
        XCTAssertEqual(noteTrigger?.adapterSustainedVoiceUpdate, false)
        XCTAssertEqual(noteTrigger?.plannedVsAppliedDelta, 0)
    }

    @MainActor
    func testRuntimeCMixerConsumesPlannedGainPanAndStepUpdates() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let engine = PlaybackEngine(
            audioEngine: audioEngine,
            runtimeCMixerTraceWriter: traceWriter,
            startsRealtimeTimer: false
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 512), baseSampleRate: 44_100)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x01, effectParam: 0x02),
                    makePlaybackRow(index: 1, volumeColumn: 0x20)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 3, bpm: 125)
        ))

        engine.play(from: nil)
        _ = audioEngine.renderForTesting(frameCount: 4_096)

        let stepUpdate = traceWriter.events.first { $0.runtimeAction == "c_mixer_update_step_applied" }
        XCTAssertEqual(stepUpdate?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(stepUpdate?.adapterEventCategory, "step_update")
        XCTAssertEqual(stepUpdate?.updateDisposition, "update_applied")

        let gainUpdate = traceWriter.events.first { $0.runtimeAction == "c_mixer_update_gain_pan_applied" }
        XCTAssertEqual(gainUpdate?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(gainUpdate?.adapterEventCategory, "gain_pan_update")
        XCTAssertEqual(gainUpdate?.runtimeEventCategory, "gain_pan_update")
        XCTAssertEqual(gainUpdate?.updateDisposition, "update_applied")
        XCTAssertNotNil(gainUpdate?.plannedEventFrame)
        XCTAssertNotNil(gainUpdate?.runtimeApplicationFrame)
        XCTAssertTrue(gainUpdate?.adapterEventCategoriesConsumed?.contains("volume_column_update") == true)
    }

    @MainActor
    func testRuntimeCMixerGainPanUpdateAppliesAtExactOffset() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, volumeColumn: 0x20)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 12)

        let gainUpdate = harness.traceWriter.events.first { $0.runtimeAction == "c_mixer_update_gain_pan_applied" }
        XCTAssertEqual(gainUpdate?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(gainUpdate?.adapterEventCategory, "gain_pan_update")
        XCTAssertEqual(gainUpdate?.runtimeEventCategory, "gain_pan_update")
        XCTAssertEqual(gainUpdate?.plannedRuntimeFrame, 10)
        XCTAssertEqual(gainUpdate?.eventAppliedFrame, 10)
        XCTAssertEqual(gainUpdate?.inCallbackOffset, 10)
        XCTAssertEqual(gainUpdate?.plannedVsAppliedDelta, 0)
        XCTAssertEqual(gainUpdate?.eventApplicationTiming, "exact_frame")
    }

    @MainActor
    func testRuntimeCMixerStepUpdateAppliesAtExactOffset() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x01, effectParam: 0x02)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 2, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 12)

        let stepUpdate = harness.traceWriter.events.first { $0.runtimeAction == "c_mixer_update_step_applied" }
        XCTAssertEqual(stepUpdate?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(stepUpdate?.adapterEventCategory, "step_update")
        XCTAssertEqual(stepUpdate?.runtimeEventCategory, "step_pitch_update")
        XCTAssertEqual(stepUpdate?.plannedRuntimeFrame, 10)
        XCTAssertEqual(stepUpdate?.eventAppliedFrame, 10)
        XCTAssertEqual(stepUpdate?.inCallbackOffset, 10)
        XCTAssertEqual(stepUpdate?.plannedVsAppliedDelta, 0)
        XCTAssertEqual(stepUpdate?.eventApplicationTiming, "exact_frame")
    }

    @MainActor
    func testRuntimeCMixerReplacementRampAppliesAtExactOffset() {
        let harness = makeRuntimeCMixerPlaybackHarness()
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        harness.engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: 53, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        harness.engine.play(from: nil)
        _ = harness.audioEngine.renderForTesting(frameCount: 12)

        let replacementStop = harness.traceWriter.events.first {
            $0.runtimeAction == "c_mixer_stop_channel_ramped" && $0.reason == "note_replacement_stop_channel"
        }
        XCTAssertEqual(replacementStop?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(replacementStop?.adapterEventCategory, "replacement")
        XCTAssertEqual(replacementStop?.runtimeEventCategory, "replacement_stop_ramp")
        XCTAssertEqual(replacementStop?.plannedRuntimeFrame, 10)
        XCTAssertEqual(replacementStop?.eventAppliedFrame, 10)
        XCTAssertEqual(replacementStop?.inCallbackOffset, 10)
        XCTAssertEqual(replacementStop?.plannedVsAppliedDelta, 0)
        XCTAssertEqual(replacementStop?.eventApplicationTiming, "exact_frame")
    }

    @MainActor
    func testRuntimeCMixerFallsBackClearlyWhenAdapterPlanIsUnavailable() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = RuntimeCMixerAudioEngine(
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 16), baseSampleRate: 44_100)

        engine.trigger(
            AudioVoiceRequest(sample: sample, note: 49, channel: 0),
            context: AudioRuntimeTraceContext(orderIndex: 0, patternIndex: 2, rowIndex: 0, tickInRow: 0, channelIndex: 0)
        )

        let addVoice = traceWriter.events.first { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(addVoice?.runtimeEventSource, "playback_engine_simple")
        XCTAssertEqual(addVoice?.adapterPlanGenerated, false)
        XCTAssertEqual(addVoice?.plannedEventCount, 0)
        XCTAssertEqual(addVoice?.fallbackToSimpleRuntimeEventCount, 1)
        XCTAssertEqual(addVoice?.runtimeEventFallbackReason, "adapter_plan_unavailable")
    }

    @MainActor
    func testPlaybackAudioOutputFactoryTracesUnknownBackendFallback() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let output = PlaybackAudioOutputFactory.make(
            environment: [RuntimeAudioBackendSelection.environmentKey: "raw_core_audio"],
            runtimeCMixerTraceWriter: traceWriter
        )

        XCTAssertTrue(output is RuntimeCMixerAudioEngine)
        XCTAssertEqual(traceWriter.events.first?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(traceWriter.events.first?.backendFlagValue, "raw_core_audio")
        XCTAssertEqual(traceWriter.events.first?.fallbackReason, "unknown_backend")
        XCTAssertEqual(traceWriter.events.first?.runtimeOutputHostType, "coreaudio_default_output_unit")
    }

    func testRuntimeCMixerRenderCoreRendersTriggeredSampleAndStops() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
            maximumRenderFrames: 16
        )
        let sample = PlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: [1, 0.5, 0.25],
            volume: 1,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: 44_100
        )
        let request = AudioVoiceRequest(sample: sample, note: 49, channel: 0)

        XCTAssertTrue(core.trigger(request))
        var output = Array(repeating: Float(0), count: 6)
        output.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 3))
        }

        let gain = RuntimeCMixerOutputPolicy.defaultPolicy.outputGain
        let attack = Float(0.5) / 220 * gain
        XCTAssertEqual(output, [0, 0, attack, attack, attack, attack])

        core.stopAll()
        var silentOutput = Array(repeating: Float(1), count: 6)
        silentOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 3))
        }
        XCTAssertTrue(silentOutput.allSatisfy { abs($0) < 0.000_001 })

        for _ in 0..<3 {
            XCTAssertTrue(core.trigger(request))
            core.stopAll()
        }
    }

    func testRuntimeCMixerCaptureDoesNotChangeRenderedSampleValues() {
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("unchanged-capture-\(UUID().uuidString).wav")
        let captureConfiguration = RuntimeCMixerCaptureConfiguration(
            url: captureURL,
            pathName: captureURL.lastPathComponent,
            seconds: 1,
            secondsPolicy: "env_runtime_capture_seconds",
            configurationWarning: nil
        )
        let config = MixerRenderConfig(sampleRate: 100, channelCount: 1)
        let outputPolicy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
        ])
        let baseline = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 16, outputPolicy: outputPolicy)
        let captured = RuntimeCMixerRenderCore(
            config: config,
            maximumRenderFrames: 16,
            outputPolicy: outputPolicy,
            captureConfiguration: captureConfiguration
        )
        let sample = PlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: [0.25, 0.5, 0.75],
            volume: 1,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: 100
        )
        let request = AudioVoiceRequest(sample: sample, note: 49, channel: 0)

        XCTAssertTrue(baseline.trigger(request))
        XCTAssertTrue(captured.trigger(request))
        let baselineOutput = renderRuntimePCM(baseline, frames: 3)
        let capturedOutput = renderRuntimePCM(captured, frames: 3)

        XCTAssertPCMEqual(capturedOutput, baselineOutput)
        XCTAssertPCMEqual(captured.captureBlockSnapshotForWriting()?.block.interleavedPCM ?? [], capturedOutput)
    }

    @MainActor
    func testRuntimeCMixerAudioEngineWritesCaptureOnStopAndReportsDiagnostics() throws {
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("engine-capture-\(UUID().uuidString).wav")
        defer {
            try? FileManager.default.removeItem(at: captureURL)
        }
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let captureConfiguration = RuntimeCMixerCaptureConfiguration(
            url: captureURL,
            pathName: captureURL.lastPathComponent,
            seconds: 1,
            secondsPolicy: "env_runtime_capture_seconds",
            configurationWarning: nil
        )
        let audioEngine = RuntimeCMixerAudioEngine(
            sampleRate: 100,
            channelCount: 1,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            captureConfiguration: captureConfiguration,
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )

        _ = audioEngine.renderForTesting(frameCount: 2)
        audioEngine.stopAll()

        let captureEvent = try XCTUnwrap(traceWriter.events.first { $0.runtimeAction == "capture_written" })
        XCTAssertEqual(captureEvent.runtimeCaptureEnabled, true)
        XCTAssertEqual(captureEvent.runtimeCapturePathName, captureURL.lastPathComponent)
        XCTAssertEqual(captureEvent.runtimeCaptureSampleRate, 100)
        XCTAssertEqual(captureEvent.runtimeCaptureChannelCount, 1)
        XCTAssertEqual(captureEvent.runtimeCapturedFrameCount, 2)
        XCTAssertEqual(captureEvent.runtimeCaptureDurationSeconds, 0.02)
        XCTAssertEqual(captureEvent.runtimeCaptureTruncated, false)
        XCTAssertEqual(captureEvent.runtimeCaptureOutputPeak, 0)
        XCTAssertEqual(captureEvent.runtimeCaptureClippingSampleCount, 0)
        XCTAssertEqual(captureEvent.runtimeCaptureWriteSucceeded, true)
        XCTAssertNil(captureEvent.runtimeCaptureWriteError)

        let wav = try parsePCM16WAV(Data(contentsOf: captureURL))
        XCTAssertEqual(wav.sampleRate, 100)
        XCTAssertEqual(wav.channelCount, 1)
        XCTAssertEqual(wav.samples, [0, 0])
    }

    @MainActor
    func testRuntimeCMixerAudioEngineTracesCaptureTruncation() throws {
        let captureURL = FileManager.default.temporaryDirectory.appendingPathComponent("engine-truncated-capture-\(UUID().uuidString).wav")
        defer {
            try? FileManager.default.removeItem(at: captureURL)
        }
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let captureConfiguration = RuntimeCMixerCaptureConfiguration(
            url: captureURL,
            pathName: captureURL.lastPathComponent,
            seconds: 0.02,
            secondsPolicy: "env_runtime_capture_seconds",
            configurationWarning: nil
        )
        let audioEngine = RuntimeCMixerAudioEngine(
            sampleRate: 100,
            channelCount: 1,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            captureConfiguration: captureConfiguration,
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )

        _ = audioEngine.renderForTesting(frameCount: 3)
        audioEngine.stopAll()

        let captureEvent = try XCTUnwrap(traceWriter.events.first { $0.runtimeAction == "capture_truncated" })
        XCTAssertEqual(captureEvent.runtimeCaptureFrameLimit, 2)
        XCTAssertEqual(captureEvent.runtimeCapturedFrameCount, 2)
        XCTAssertEqual(captureEvent.runtimeCaptureTruncated, true)
        XCTAssertEqual(captureEvent.runtimeCaptureWriteSucceeded, true)

        let wav = try parsePCM16WAV(Data(contentsOf: captureURL))
        XCTAssertEqual(wav.samples, [0, 0])
    }

    func testRuntimeCMixerRenderCoreDiagnosticsInitializeCleanly() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 48_000, channelCount: 2),
            maximumRenderFrames: 16
        )

        let snapshot = core.snapshot()

        XCTAssertEqual(snapshot.sampleRate, 48_000)
        XCTAssertEqual(snapshot.channelCount, 2)
        XCTAssertEqual(snapshot.activeVoiceCount, 0)
        XCTAssertEqual(snapshot.loadedVoiceCount, 0)
        XCTAssertEqual(snapshot.scheduledVoiceCount, 0)
        XCTAssertEqual(snapshot.eventQueueBacklogCount, 0)
        XCTAssertEqual(snapshot.renderCallbackCount, 0)
        XCTAssertEqual(snapshot.renderCallCount, 0)
        XCTAssertEqual(snapshot.successfulRenderCount, 0)
        XCTAssertEqual(snapshot.failedRenderCount, 0)
        XCTAssertNil(snapshot.requestedFrameCount)
        XCTAssertEqual(snapshot.cumulativeRequestedFrameCount, 0)
        XCTAssertEqual(snapshot.renderedFrameCount, 0)
        XCTAssertNil(snapshot.callbackIndex)
        XCTAssertNil(snapshot.callbackRequestedFrameCount)
        XCTAssertNil(snapshot.callbackStartFrame)
        XCTAssertNil(snapshot.callbackEndFrame)
        XCTAssertNil(snapshot.minRequestedFrameCount)
        XCTAssertNil(snapshot.maxRequestedFrameCount)
        XCTAssertEqual(snapshot.zeroFillCount, 0)
        XCTAssertEqual(snapshot.underrunCount, 0)
        XCTAssertEqual(snapshot.silentOutputCallbackCount, 0)
        XCTAssertEqual(snapshot.unexpectedSilentOutputCount, 0)
        XCTAssertEqual(snapshot.outputPeak, 0)
        XCTAssertEqual(snapshot.outputRMS, 0)
        XCTAssertEqual(snapshot.outputDiscontinuityThreshold, RuntimeCMixerRenderCore.outputDiscontinuityThreshold)
        XCTAssertEqual(snapshot.outputDiscontinuityCount, 0)
        XCTAssertEqual(snapshot.outputDiscontinuityThresholdCounts.map(\.count), [0, 0, 0, 0])
        XCTAssertEqual(snapshot.maxOutputAdjacentSampleJump, 0)
        XCTAssertEqual(snapshot.topOutputAdjacentSampleJumps, [])
        XCTAssertNil(snapshot.lastOutputDiscontinuitySampleJump)
        XCTAssertNil(snapshot.lastOutputDiscontinuityCallbackIndex)
        XCTAssertNil(snapshot.lastOutputDiscontinuityRuntimeFrame)
        XCTAssertNil(snapshot.lastOutputDiscontinuityFrameOffset)
        XCTAssertNil(snapshot.lastOutputDiscontinuityChannelIndex)
        XCTAssertEqual(snapshot.outputPeakWarningThreshold, RuntimeCMixerRenderCore.outputPeakWarningThreshold)
        XCTAssertEqual(snapshot.outputPeakWarningSampleCount, 0)
        XCTAssertEqual(snapshot.topOutputPeaks, [])
        XCTAssertEqual(snapshot.overrangeSampleCount, 0)
        XCTAssertEqual(snapshot.clippingSampleCount, 0)
        XCTAssertEqual(snapshot.clippingDetected, false)
        XCTAssertEqual(snapshot.runtimeOutputGain, RuntimeCMixerOutputPolicy.defaultPolicy.outputGain)
        XCTAssertEqual(snapshot.runtimeHeadroomPolicy, "default_runtime_headroom_db")
        XCTAssertEqual(snapshot.runtimeDefaultHeadroomDB, -12)
        XCTAssertEqual(snapshot.runtimeGainPolicySource, "default")
        XCTAssertEqual(snapshot.runtimeGainPolicyIsEnvironmentOverride, false)
        XCTAssertEqual(snapshot.runtimeAutoHeadroomEnabled, false)
        XCTAssertEqual(snapshot.runtimeFixedHeadroomDB, RuntimeCMixerOutputPolicy.defaultHeadroomDB)
        XCTAssertNil(snapshot.runtimeClippingRecommendation)
        XCTAssertEqual(snapshot.runtimeUpdateEpsilon, RuntimeCMixerRenderCore.updateEpsilon)
        XCTAssertEqual(snapshot.runtimeUpdateEpsilonPolicy, "default_runtime_update_epsilon")
        XCTAssertNil(snapshot.runtimeUpdateEpsilonConfigurationWarning)
        XCTAssertEqual(snapshot.capture, .disabled)
        XCTAssertEqual(snapshot.appliedPlannedEventCount, 0)
        XCTAssertEqual(snapshot.exactFrameAppliedEventCount, 0)
        XCTAssertEqual(snapshot.callbackBoundaryAppliedEventCount, 0)
        XCTAssertEqual(snapshot.latePlannedEventCount, 0)
        XCTAssertEqual(snapshot.maxPlannedVsAppliedDelta, 0)
        XCTAssertEqual(snapshot.rampingOutVoiceCount, 0)
        XCTAssertEqual(snapshot.rampDownStartCount, 0)
        XCTAssertEqual(snapshot.rampDownCompletionCount, 0)
        XCTAssertEqual(snapshot.abruptRampDownStopCount, 0)
        XCTAssertEqual(snapshot.callbackDurationWarningThresholdMS, 2)
        XCTAssertNil(snapshot.callbackDurationMinMS)
        XCTAssertNil(snapshot.callbackDurationMaxMS)
        XCTAssertNil(snapshot.callbackDurationAverageMS)
        XCTAssertNil(snapshot.callbackMaxDurationMS)
        XCTAssertNil(snapshot.callbackAvgDurationMS)
        XCTAssertEqual(snapshot.callbackDurationWarningCount, 0)
        XCTAssertNil(snapshot.callbackRenderQuantumDurationMS)
        XCTAssertEqual(snapshot.callbackOverRenderQuantumBudgetCount, 0)
        XCTAssertEqual(snapshot.callbackNearBudgetWarningCount, 0)
        XCTAssertNil(snapshot.callbackIntervalMinMS)
        XCTAssertNil(snapshot.callbackIntervalMaxMS)
        XCTAssertNil(snapshot.callbackIntervalLastMS)
        XCTAssertFalse(snapshot.callbackAllocationWarning)
        XCTAssertTrue(snapshot.callbackRealtimeSafeDiagnostics)
        XCTAssertEqual(snapshot.callbackDiagnosticDropCount, 0)
        XCTAssertEqual(snapshot.callbackRingBufferCapacity, RuntimeCMixerRenderCore.callbackDiagnosticRingCapacity)
        XCTAssertEqual(snapshot.callbackLockFailureCount, 0)
        XCTAssertEqual(snapshot.callbackLockAttemptCount, 0)
        XCTAssertEqual(snapshot.callbackTryLockFailureCount, 0)
        XCTAssertNil(snapshot.callbackLockFailureAudioImpact)
        XCTAssertEqual(snapshot.callbackRenderedFromStaleSnapshotCount, 0)
        XCTAssertEqual(snapshot.callbackRenderedSilenceDueToUnavailableStateCount, 0)
        XCTAssertEqual(snapshot.callbackSkippedDiagnosticsDueToLockCount, 0)
        XCTAssertEqual(snapshot.callbackSkippedAudioDueToLockCount, 0)
        XCTAssertEqual(snapshot.lifecycleChangeWhileRenderingCount, 0)
        XCTAssertEqual(snapshot.audioUnitLifecycleCallWhileCallbackActiveCount, 0)
        XCTAssertEqual(snapshot.runtimeMinimalCallbackMode, false)
        XCTAssertEqual(snapshot.outputBufferCopyAttemptCount, 0)
        XCTAssertEqual(snapshot.outputBufferCopyFailureCount, 0)
        XCTAssertNil(snapshot.outputBufferCopyLastSucceeded)
        XCTAssertNil(snapshot.outputBufferCopyScratchHash)
        XCTAssertNil(snapshot.outputBufferCopyOutputHash)
    }

    func testRuntimeCMixerFixedRingBufferRecordsDeterministically() {
        var ring = RuntimeCMixerFixedRingBuffer<Int>(capacity: 3)

        ring.record(1)
        ring.record(2)
        XCTAssertEqual(ring.drain(), [1, 2])
        XCTAssertTrue(ring.isEmpty)
        XCTAssertEqual(ring.droppedCount, 0)

        ring.record(3)
        ring.record(4)
        XCTAssertEqual(ring.drain(), [3, 4])
        XCTAssertEqual(ring.capacity, 3)
    }

    func testRuntimeCMixerFixedRingBufferDropsAndReportsWhenFull() {
        var ring = RuntimeCMixerFixedRingBuffer<String>(capacity: 2)

        ring.record("a")
        ring.record("b")
        ring.record("c")

        XCTAssertEqual(ring.count, 2)
        XCTAssertEqual(ring.droppedCount, 1)
        XCTAssertEqual(ring.drain(), ["a", "b"])
        XCTAssertEqual(ring.droppedCount, 1)
    }

    func testRuntimeCMixerEmptyRingClearPreservesCapacityAndReuse() {
        for capacity in [3, RuntimeCMixerRenderCore.callbackDiagnosticRingCapacity] {
            var ring = RuntimeCMixerFixedRingBuffer<Int>(capacity: capacity)
            for value in 1...3 {
                ring.removeAll()
                ring.removeAll()
                XCTAssertTrue(ring.isEmpty)
                XCTAssertEqual(ring.count, 0)
                XCTAssertEqual(ring.capacity, capacity)
                XCTAssertEqual(ring.droppedCount, 0)
                XCTAssertEqual(ring.drain(), [])
                ring.record(value)
                XCTAssertEqual(ring.drain(), [value])
            }
        }
    }

    func testRuntimeCMixerDrainReleasesReferencesBeforeEmptyClear() {
        final class Witness {}
        var ring = RuntimeCMixerFixedRingBuffer<Witness>(capacity: 3)
        weak var witness: Witness?
        do {
            let value = Witness()
            witness = value
            ring.record(value)
        }
        var drained: [Witness]? = ring.drain()
        XCTAssertEqual(drained?.count, 1)
        withExtendedLifetime(drained) { XCTAssertNotNil(witness) }
        drained = nil
        // The drain itself must nil storage before the early-empty clear is safe.
        XCTAssertNil(witness)
        XCTAssertEqual(ring.count, 0)
        ring.removeAll()
        ring.record(Witness())
        XCTAssertEqual(ring.drain().count, 1)
        XCTAssertTrue(ring.drain().isEmpty)
    }

    func testRuntimeCMixerWrappedRingClearReleasesAllRemainingReferences() {
        final class Witness {}
        var ring = RuntimeCMixerFixedRingBuffer<Witness>(capacity: 3)
        weak var first: Witness?, second: Witness?, third: Witness?, wrapped: Witness?
        do {
            let a = Witness(), b = Witness(), c = Witness()
            first = a; second = b; third = c
            ring.record(a); ring.record(b); ring.record(c)
        }
        XCTAssertEqual(ring.drain(limit: 1).count, 1)
        XCTAssertNil(first)
        do {
            let value = Witness()
            wrapped = value
            ring.record(value)
        }
        XCTAssertTrue(ring.drain(limit: 0).isEmpty)
        XCTAssertTrue(ring.drain(limit: -1).isEmpty)
        XCTAssertEqual(ring.count, 3)
        XCTAssertNotNil(second)
        XCTAssertNotNil(third)
        XCTAssertNotNil(wrapped)
        ring.record(Witness())
        ring.removeAll(resetDroppedCount: false)
        XCTAssertNil(second)
        XCTAssertNil(third)
        XCTAssertNil(wrapped)
        XCTAssertEqual(ring.droppedCount, 1)
        XCTAssertEqual(ring.capacity, 3)
        XCTAssertTrue(ring.drain().isEmpty)
        ring.removeAll()
        ring.record(Witness())
        XCTAssertEqual(ring.drain().count, 1)
        XCTAssertTrue(ring.isEmpty)
        XCTAssertEqual(ring.droppedCount, 0)
    }

    func testRuntimeCMixerPartialRingClearReleasesReferencesAndReusesStorage() {
        final class Witness {}
        var ring = RuntimeCMixerFixedRingBuffer<Witness>(capacity: 3)
        weak var witness: Witness?
        do {
            let value = Witness()
            witness = value
            ring.record(value)
        }
        XCTAssertNotNil(witness)
        ring.removeAll()
        XCTAssertNil(witness)
        XCTAssertEqual(ring.capacity, 3)
        XCTAssertEqual(ring.count, 0)
        ring.record(Witness())
        XCTAssertEqual(ring.drain().count, 1)
        XCTAssertTrue(ring.drain().isEmpty)
    }

    func testRuntimeCMixerEmptyAndZeroCapacityRingClearsHonorDropCountPolicy() {
        for capacity in [0, 2] {
            var ring = RuntimeCMixerFixedRingBuffer<Int>(capacity: capacity)
            ring.record(1); ring.record(2); ring.record(3)
            let drops: UInt64 = capacity == 0 ? 3 : 1
            XCTAssertEqual(ring.droppedCount, drops)
            XCTAssertEqual(ring.drain(), capacity == 0 ? [] : [1, 2])
            XCTAssertTrue(ring.isEmpty)
            for _ in 0..<2 {
                ring.removeAll(resetDroppedCount: false)
                XCTAssertEqual(ring.droppedCount, drops)
                XCTAssertEqual(ring.capacity, capacity)
                XCTAssertEqual(ring.count, 0)
            }
            ring.removeAll()
            XCTAssertEqual(ring.droppedCount, 0)
            ring.recordDrop()
            ring.removeAll(resetDroppedCount: false)
            XCTAssertEqual(ring.droppedCount, 1)
            ring.removeAll()
            XCTAssertEqual(ring.droppedCount, 0)
            ring.record(4)
            XCTAssertEqual(ring.drain(), capacity == 0 ? [] : [4])
            XCTAssertEqual(ring.droppedCount, capacity == 0 ? 1 : 0)
        }
    }

    func testRuntimeCMixerRingCopiesKeepIndependentRecordsDropsAndLifetimes() {
        final class Witness {
            let id: Int
            init(_ id: Int) { self.id = id }
        }
        var original = RuntimeCMixerFixedRingBuffer<Witness>(capacity: 2)
        weak var first: Witness?, second: Witness?
        do {
            let value = Witness(1)
            first = value
            original.record(value)
        }
        var copy = original
        original.removeAll()
        XCTAssertNotNil(first)
        do {
            let value = Witness(2)
            second = value
            original.record(value)
        }
        copy.recordDrop()
        XCTAssertEqual(original.droppedCount, 0)
        XCTAssertEqual(copy.droppedCount, 1)
        XCTAssertEqual(copy.drain().map(\.id), [1])
        XCTAssertNil(first)
        XCTAssertNotNil(second)
        copy.removeAll(resetDroppedCount: false)
        copy.record(Witness(3))
        XCTAssertEqual(original.drain().map(\.id), [2])
        XCTAssertNil(second)
        original.removeAll()
        XCTAssertEqual(copy.drain().map(\.id), [3])
        XCTAssertEqual(copy.droppedCount, 1)
        XCTAssertEqual(original.capacity, 2)
        XCTAssertEqual(copy.capacity, 2)
    }

    func testRuntimeCMixerNormalRenderReportsRealtimeSafeCallbackDiagnostics() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )

        _ = renderRuntimePCM(core, frames: 4)

        let snapshot = core.snapshot()
        XCTAssertFalse(snapshot.callbackAllocationWarning)
        XCTAssertTrue(snapshot.callbackRealtimeSafeDiagnostics)
        XCTAssertEqual(snapshot.callbackDiagnosticDropCount, 0)
        XCTAssertEqual(snapshot.callbackRingBufferCapacity, RuntimeCMixerRenderCore.callbackDiagnosticRingCapacity)
        XCTAssertEqual(snapshot.callbackLockWaitCount, 0)
        XCTAssertEqual(snapshot.callbackLockFailureCount, 0)
    }

    func testRuntimeCMixerCoreAudioCallbackRecordsRealtimeAndCopyDiagnostics() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 1_000, channelCount: 2),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: [1, 0.5], baseSampleRate: 1_000)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))

        var output = Array(repeating: Float(-1), count: 4)
        output.withUnsafeMutableBufferPointer { outputBuffer in
            let audioBuffer = AudioBuffer(
                mNumberChannels: 2,
                mDataByteSize: UInt32(outputBuffer.count * MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(outputBuffer.baseAddress)
            )
            var audioBufferList = AudioBufferList(mNumberBuffers: 1, mBuffers: audioBuffer)
            let status = withUnsafeMutablePointer(to: &audioBufferList) { listPointer in
                core.render(frameCount: 2, ioData: listPointer)
            }
            XCTAssertEqual(status, noErr)
        }

        XCTAssertPCMEqual(output, [0, 0, 0.1, 0.1])
        let snapshot = core.snapshot()
        XCTAssertFalse(snapshot.callbackAllocationWarning)
        XCTAssertTrue(snapshot.callbackRealtimeSafeDiagnostics)
        XCTAssertEqual(snapshot.callbackLockWaitCount, 0)
        XCTAssertEqual(snapshot.callbackLockFailureCount, 0)
        XCTAssertNotNil(snapshot.callbackDurationMaxMS)
        XCTAssertEqual(snapshot.outputBufferCopyAttemptCount, 1)
        XCTAssertEqual(snapshot.outputBufferCopyFailureCount, 0)
        XCTAssertEqual(snapshot.outputBufferCopyLastSucceeded, true)
        XCTAssertEqual(snapshot.outputBufferCopyLayout, "single_interleaved_buffer")
    }

    func testRuntimeCMixerCoreAudioCallbackAdvancesUnderInspectionContention() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 1_000, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: [0.25, 0.5, 0.75, 1], baseSampleRate: 1_000)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertPCMEqual(renderCoreAudioRuntimePCM(core, frames: 2), [0, 0.1])

        core.beginHostRendering()
        defer { core.endHostRendering() }
        core.withRenderLockHeldForTesting {
            XCTAssertPCMEqual(renderCoreAudioRuntimePCM(core, frames: 2, initialValue: -1), [0.3, 0.6])
        }
        let snapshot = core.snapshot()
        XCTAssertEqual(snapshot.callbackLockAttemptCount, 0)
        XCTAssertEqual(snapshot.callbackTryLockFailureCount, 0)
        XCTAssertEqual(snapshot.callbackLockFailureCount, 0)
        XCTAssertEqual(snapshot.callbackRenderedFromStaleSnapshotCount, 0)
        XCTAssertEqual(snapshot.callbackSkippedAudioDueToLockCount, 0)
        XCTAssertEqual(snapshot.callbackRenderedSilenceDueToUnavailableStateCount, 0)
        XCTAssertEqual(snapshot.callbackSkippedDiagnosticsDueToLockCount, 0)
        XCTAssertNil(snapshot.callbackLockFailureAudioImpact)
        XCTAssertEqual(snapshot.currentFrame, 4)
        XCTAssertEqual(snapshot.renderCallbackCount, 2)
        XCTAssertEqual(snapshot.successfulRenderCount, 2)
        XCTAssertEqual(snapshot.failedRenderCount, 0)
    }

    func testRuntimeCMixerCoreAudioOverlapSilencesWithoutReplayingOrAdvancing() {
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 1_000, channelCount: 1),
            maximumRenderFrames: 16)
        let sample = makePlaybackSample(pcm: [0.25, 0.5, 0.75, 1], baseSampleRate: 1_000)
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertTrue(renderCoreAudioRuntimePCM(core, frames: 2).contains { $0 != 0 })
        core.withRenderOwnerHeldForTesting {
            XCTAssertPCMEqual(renderCoreAudioRuntimePCM(core, frames: 2, initialValue: -1), [0, 0])
        }
        let snapshot = core.snapshot()
        XCTAssertEqual(snapshot.callbackLockAttemptCount, 0)
        XCTAssertEqual(snapshot.callbackRenderedFromStaleSnapshotCount, 0)
        XCTAssertEqual(snapshot.callbackRenderedSilenceDueToUnavailableStateCount, 1)
        XCTAssertEqual(snapshot.currentFrame, 2)
        XCTAssertEqual(snapshot.successfulRenderCount, 1)
        XCTAssertEqual(snapshot.failedRenderCount, 0)
    }

    func testRuntimeCMixerConcurrentInspectionReadsOnlyCompletedQuantum() {
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 48_000, channelCount: 1),
                                          maximumRenderFrames: 16)
        core.beginHostRendering()
        DispatchQueue.concurrentPerform(iterations: 5) { worker in
            if worker == 0 {
                for _ in 0..<512 { _ = renderCoreAudioRuntimePCM(core, frames: 13) }
            } else {
                var previous: UInt64 = 0
                for _ in 0..<1024 {
                    let snapshot = core.snapshot()
                    XCTAssertGreaterThanOrEqual(snapshot.currentFrame, previous)
                    XCTAssertEqual(snapshot.currentFrame, snapshot.successfulRenderCount * 13)
                    if snapshot.currentFrame > 0 {
                        XCTAssertEqual(snapshot.callbackEndFrame, snapshot.currentFrame)
                        XCTAssertEqual(snapshot.callbackStartFrame, snapshot.currentFrame - 13)
                    }
                    previous = snapshot.currentFrame
                }
            }
        }
        let live = core.snapshot()
        core.endHostRendering()
        XCTAssertEqual(live.currentFrame, 512 * 13)
        XCTAssertEqual(live, core.snapshot())
    }

    func testRuntimeCMixerCallbackDiagnosticDrainSkipsInsteadOfBlockingOnRenderLock() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 1_000, channelCount: 1),
            maximumRenderFrames: 16
        )

        var drained: [RuntimeCMixerAppliedAdapterEventDiagnostic] = []
        core.withRenderLockHeldForTesting {
            drained = core.drainAppliedAdapterEventDiagnostics()
        }

        XCTAssertTrue(drained.isEmpty)
        XCTAssertEqual(core.snapshot().callbackSkippedDiagnosticsDueToLockCount, 1)
    }

    func testRuntimeCMixerLifecycleCountersReportRenderActiveOverlap() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 1_000, channelCount: 1),
            maximumRenderFrames: 16
        )

        core.withRenderCallbackActiveForTesting {
            _ = core.configureAdapterEventSchedule([], runtimeFrameOffset: 0)
            core.recordAudioUnitLifecycleCallIfCallbackActive()
        }

        let snapshot = core.snapshot()
        XCTAssertEqual(snapshot.lifecycleChangeWhileRenderingCount, 1)
        XCTAssertEqual(snapshot.audioUnitLifecycleCallWhileCallbackActiveCount, 1)
    }

    func testRuntimeCMixerCallbackRealtimeDiagnosticsUpdateCounters() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 1_000, channelCount: 2),
            maximumRenderFrames: 16
        )

        core.recordCallbackRealtimeDiagnosticsForTesting(
            durationSeconds: 0.001,
            requestedFrameCount: 10,
            intervalSeconds: nil
        )
        core.recordCallbackRealtimeDiagnosticsForTesting(
            durationSeconds: 0.012,
            requestedFrameCount: 10,
            intervalSeconds: 0.010
        )

        let snapshot = core.snapshot()
        XCTAssertEqual(snapshot.callbackDurationMinMS ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackDurationMaxMS ?? -1, 12, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackDurationAverageMS ?? -1, 6.5, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackMaxDurationMS ?? -1, 12, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackAvgDurationMS ?? -1, 6.5, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackDurationWarningCount, 1)
        XCTAssertEqual(snapshot.callbackRenderQuantumDurationMS ?? -1, 10, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackRenderQuantumMinMS ?? -1, 10, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackRenderQuantumMaxMS ?? -1, 10, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackOverRenderQuantumBudgetCount, 1)
        XCTAssertEqual(snapshot.callbackNearBudgetWarningCount, 1)
        XCTAssertEqual(snapshot.callbackIntervalMinMS ?? -1, 10, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackIntervalMaxMS ?? -1, 10, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.callbackIntervalLastMS ?? -1, 10, accuracy: 0.000_001)
    }

    func testRuntimeCMixerOutputCopyHelperWritesExpectedStereoFramesAndHashes() {
        let scratch = [Float(0.1), -0.2, 0.3, -0.4]
        var output = Array(repeating: Float(-1), count: 4)
        let captureSummary = scratch.withUnsafeBufferPointer {
            RuntimeCMixerSampleSummary.summarize($0, frameCount: 2, channelCount: 2)
        }

        let diagnostics = scratch.withUnsafeBufferPointer { scratchPointer in
            output.withUnsafeMutableBufferPointer { outputPointer in
                RuntimeCMixerOutputBufferCopy.copyInterleavedSamples(
                    scratch: scratchPointer,
                    frameCount: 2,
                    sourceChannelCount: 2,
                    into: outputPointer,
                    outputChannelCount: 2,
                    captureSummary: captureSummary
                )
            }
        }

        XCTAssertPCMEqual(output, scratch)
        XCTAssertEqual(diagnostics.requestedFrameCount, 2)
        XCTAssertEqual(diagnostics.sourceChannelCount, 2)
        XCTAssertEqual(diagnostics.outputChannelCount, 2)
        XCTAssertEqual(diagnostics.copiedFrameCount, 2)
        XCTAssertEqual(diagnostics.copiedSampleCount, 4)
        XCTAssertEqual(diagnostics.expectedSampleCount, 4)
        XCTAssertTrue(diagnostics.filledRequestedFrames)
        XCTAssertTrue(diagnostics.channelCountMatches)
        XCTAssertFalse(diagnostics.partialCopy)
        XCTAssertTrue(diagnostics.succeeded)
        XCTAssertEqual(diagnostics.scratchCaptureHashMatches, true)
        XCTAssertEqual(diagnostics.scratchOutputHashMatches, true)
    }

    func testRuntimeCMixerOutputCopyHelperDetectsPartialOutputBuffer() {
        let scratch = [Float(0.1), -0.2, 0.3, -0.4]
        var output = Array(repeating: Float(-1), count: 2)

        let diagnostics = scratch.withUnsafeBufferPointer { scratchPointer in
            output.withUnsafeMutableBufferPointer { outputPointer in
                RuntimeCMixerOutputBufferCopy.copyInterleavedSamples(
                    scratch: scratchPointer,
                    frameCount: 2,
                    sourceChannelCount: 2,
                    into: outputPointer,
                    outputChannelCount: 2
                )
            }
        }

        XCTAssertPCMEqual(output, [0.1, -0.2])
        XCTAssertEqual(diagnostics.copiedFrameCount, 1)
        XCTAssertEqual(diagnostics.copiedSampleCount, 2)
        XCTAssertEqual(diagnostics.expectedSampleCount, 4)
        XCTAssertFalse(diagnostics.filledRequestedFrames)
        XCTAssertTrue(diagnostics.partialCopy)
        XCTAssertFalse(diagnostics.succeeded)
    }

    func testRuntimeCMixerOutputCopyHelperDetectsShortScratchBuffer() {
        let scratch = [Float(0.1), -0.2]
        var output = Array(repeating: Float(-1), count: 4)

        let diagnostics = scratch.withUnsafeBufferPointer { scratchPointer in
            output.withUnsafeMutableBufferPointer { outputPointer in
                RuntimeCMixerOutputBufferCopy.copyInterleavedSamples(
                    scratch: scratchPointer,
                    frameCount: 2,
                    sourceChannelCount: 2,
                    into: outputPointer,
                    outputChannelCount: 2
                )
            }
        }

        XCTAssertPCMEqual(output, [0.1, -0.2, -1, -1])
        XCTAssertEqual(diagnostics.copiedFrameCount, 1)
        XCTAssertEqual(diagnostics.copiedSampleCount, 2)
        XCTAssertEqual(diagnostics.expectedSampleCount, 4)
        XCTAssertFalse(diagnostics.filledRequestedFrames)
        XCTAssertTrue(diagnostics.partialCopy)
        XCTAssertFalse(diagnostics.succeeded)
    }

    func testRuntimeCMixerRenderCoreReportsRenderPositionDiagnostics() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
            maximumRenderFrames: 16
        )
        let sample = PlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: [1, 0.5, 0.25],
            volume: 1,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: 44_100
        )
        let request = AudioVoiceRequest(sample: sample, note: 49, channel: 0)

        let triggerResult = core.triggerWithDiagnostics(request)
        XCTAssertTrue(triggerResult.succeeded)
        XCTAssertEqual(triggerResult.snapshotAfter.activeVoiceCount, 1)
        XCTAssertEqual(triggerResult.snapshotAfter.loadedVoiceCount, 1)

        var output = Array(repeating: Float(0), count: 4)
        output.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 2))
        }

        let snapshot = core.snapshot()
        XCTAssertEqual(snapshot.renderCallbackCount, 1)
        XCTAssertEqual(snapshot.renderCallCount, 1)
        XCTAssertEqual(snapshot.successfulRenderCount, 1)
        XCTAssertEqual(snapshot.failedRenderCount, 0)
        XCTAssertEqual(snapshot.requestedFrameCount, 2)
        XCTAssertEqual(snapshot.cumulativeRequestedFrameCount, 2)
        XCTAssertEqual(snapshot.renderedFrameCount, 2)
        XCTAssertEqual(snapshot.callbackIndex, 1)
        XCTAssertEqual(snapshot.callbackRequestedFrameCount, 2)
        XCTAssertEqual(snapshot.callbackStartFrame, 0)
        XCTAssertEqual(snapshot.callbackEndFrame, 2)
        XCTAssertEqual(snapshot.minRequestedFrameCount, 2)
        XCTAssertEqual(snapshot.maxRequestedFrameCount, 2)
        XCTAssertEqual(snapshot.lastRequestedFrameCount, 2)
        XCTAssertEqual(snapshot.lastRenderedFrameCount, 2)
        XCTAssertEqual(snapshot.lastRenderSucceeded, true)
        XCTAssertEqual(snapshot.zeroFillCount, 0)
        XCTAssertEqual(snapshot.silentOutputCallbackCount, 0)
        let gain = RuntimeCMixerOutputPolicy.defaultPolicy.outputGain
        let attackPeak = Float(0.5) / 220 * gain
        XCTAssertEqual(snapshot.lastOutputPeak, attackPeak, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.outputPeak, attackPeak, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.outputRMS, Float(sqrt(0.5)) * attackPeak, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.outputDiscontinuityCount, 0)
        XCTAssertLessThan(snapshot.maxOutputAdjacentSampleJump, RuntimeCMixerRenderCore.outputDiscontinuityThreshold)
        XCTAssertEqual(snapshot.topOutputPeaks.first?.runtimeFrame, 1)
        XCTAssertEqual(snapshot.topOutputPeaks.first?.peak ?? 0, attackPeak, accuracy: 0.000_001)
        XCTAssertNil(snapshot.lastOutputDiscontinuitySampleJump)
        XCTAssertEqual(snapshot.overrangeSampleCount, 0)
        XCTAssertEqual(snapshot.clippingSampleCount, 0)
        XCTAssertFalse(snapshot.clippingDetected)
        XCTAssertEqual(snapshot.currentFrame, 2)
        XCTAssertEqual(snapshot.appliedPlannedEventCount, 0)
        XCTAssertEqual(snapshot.exactFrameAppliedEventCount, 0)
        XCTAssertEqual(snapshot.callbackBoundaryAppliedEventCount, 0)
        XCTAssertEqual(snapshot.latePlannedEventCount, 0)
        XCTAssertEqual(snapshot.maxPlannedVsAppliedDelta, 0)
    }

    func testRuntimeCMixerRenderCoreReportsOutputDiscontinuityDiagnostics() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 256,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        // Place the discontinuities after the attack so this remains a discontinuity detector test.
        let sample = makePlaybackSample(pcm: Array(repeating: 0, count: 220) + [0, 1, -1, 1], baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        var output = Array(repeating: Float(0), count: 224)
        output.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 224))
        }

        let snapshot = core.snapshot()
        XCTAssertEqual(snapshot.outputDiscontinuityThreshold, RuntimeCMixerRenderCore.outputDiscontinuityThreshold)
        XCTAssertEqual(snapshot.outputDiscontinuityCount, 3)
        XCTAssertEqual(snapshot.outputDiscontinuityThresholdCounts.map(\.threshold), [0.25, 0.35, 0.50, RuntimeCMixerRenderCore.outputDiscontinuityThreshold])
        XCTAssertEqual(snapshot.outputDiscontinuityThresholdCounts.map(\.count), [3, 3, 3, 3])
        XCTAssertEqual(snapshot.maxOutputAdjacentSampleJump, 2, accuracy: 0.000_001)
        XCTAssertEqual(snapshot.topOutputAdjacentSampleJumps.map(\.sampleJump), [2, 2, 1, 0, 0, 0, 0, 0])
        XCTAssertEqual(snapshot.topOutputAdjacentSampleJumps.map(\.runtimeFrame), [222, 223, 221, 1, 2, 3, 4, 5])
        XCTAssertEqual(snapshot.lastOutputDiscontinuitySampleJump, 2)
        XCTAssertEqual(snapshot.lastOutputDiscontinuityCallbackIndex, 1)
        XCTAssertEqual(snapshot.lastOutputDiscontinuityRuntimeFrame, 222)
        XCTAssertEqual(snapshot.lastOutputDiscontinuityFrameOffset, 222)
        XCTAssertEqual(snapshot.lastOutputDiscontinuityChannelIndex, 0)
    }

    func testRuntimeCMixerLatePlannedEventsAreClassifiedAndAppliedAtCallbackStart() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 100)
        let song = makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100)

        XCTAssertEqual(renderRuntimePCM(core, frames: 5), Array(repeating: 0, count: 5))
        core.configureAdapterEventScheduleForTesting(plan.events, runtimeFrameOffset: 0)
        XCTAssertEqual(core.snapshot().eventQueueBacklogCount, 2)
        let output = renderRuntimePCM(core, frames: 2)
        let snapshot = core.snapshot()

        XCTAssertEqual(output[0], 0)
        XCTAssertGreaterThan(abs(output[1]), 0.000_001)
        XCTAssertEqual(snapshot.currentFrame, 7)
        XCTAssertEqual(snapshot.appliedPlannedEventCount, 2)
        XCTAssertEqual(snapshot.exactFrameAppliedEventCount, 0)
        XCTAssertEqual(snapshot.callbackBoundaryAppliedEventCount, 0)
        XCTAssertEqual(snapshot.latePlannedEventCount, 2)
        XCTAssertEqual(snapshot.maxPlannedVsAppliedDelta, 5)
        XCTAssertEqual(snapshot.eventQueueBacklogCount, 0)
    }

    func testRuntimeCMixerRenderCoreAppliesExplicitOutputGain() {
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "0.5"
        ])
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
            maximumRenderFrames: 16,
            outputPolicy: policy
        )
        let sample = makePlaybackSample(pcm: [1, -0.5], baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        var output = Array(repeating: Float(0), count: 4)
        output.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 2))
        }

        XCTAssertEqual(output, [0, 0, -0.25 / 220, -0.25 / 220])
        XCTAssertEqual(core.snapshot().runtimeHeadroomPolicy, "env_runtime_gain")
        XCTAssertEqual(core.snapshot().runtimeGainPolicySource, "environment_override")
        XCTAssertEqual(core.snapshot().runtimeGainPolicyIsEnvironmentOverride, true)
    }

    func testRuntimeCMixerClippingDiagnosticsDecreaseForHotRenderWhenGainIsApplied() {
        let unityPolicy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
        ])
        let reducedPolicy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.gainEnvironmentKey: "0.25"
        ])
        let hotSample = makePlaybackSample(pcm: Array(repeating: 0, count: 220) + [2, -2, 0.5], baseSampleRate: 44_100)

        let unityCore = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 256,
            outputPolicy: unityPolicy
        )
        XCTAssertTrue(unityCore.trigger(AudioVoiceRequest(sample: hotSample, note: 49, channel: 0)))
        var unityOutput = Array(repeating: Float(0), count: 223)
        unityOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(unityCore.render(into: buffer, frameCount: 223))
        }

        let reducedCore = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 256,
            outputPolicy: reducedPolicy
        )
        XCTAssertTrue(reducedCore.trigger(AudioVoiceRequest(sample: hotSample, note: 49, channel: 0)))
        var reducedOutput = Array(repeating: Float(0), count: 223)
        reducedOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(reducedCore.render(into: buffer, frameCount: 223))
        }

        let unitySnapshot = unityCore.snapshot()
        let reducedSnapshot = reducedCore.snapshot()
        XCTAssertTrue(unitySnapshot.clippingDetected)
        XCTAssertEqual(unitySnapshot.clippingSampleCount, 2)
        XCTAssertEqual(unitySnapshot.outputPeakWarningSampleCount, 2)
        XCTAssertEqual(unitySnapshot.topOutputPeaks.first?.peak, 2)
        XCTAssertEqual(unitySnapshot.topOutputPeaks.first?.runtimeFrame, 220)
        XCTAssertEqual(unitySnapshot.runtimeClippingRecommendation, RuntimeCMixerOutputPolicy.clippingRecommendation)
        XCTAssertFalse(reducedSnapshot.clippingDetected)
        XCTAssertEqual(reducedSnapshot.clippingSampleCount, 0)
        XCTAssertLessThan(reducedSnapshot.outputPeak, unitySnapshot.outputPeak)
    }

    func testRuntimeCMixerDefaultMinusTwelveAvoidsSyntheticHotRenderClippingSeenAtMinusTen() {
        let oldDefaultEquivalentPolicy = RuntimeCMixerOutputPolicy.resolve(environment: [
            RuntimeCMixerOutputPolicy.headroomDBEnvironmentKey: "-10"
        ])
        let hotSample = makePlaybackSample(pcm: Array(repeating: 0, count: 220) + [3.5, -3.5, 0.25], baseSampleRate: 44_100)

        let minusTenCore = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 256,
            outputPolicy: oldDefaultEquivalentPolicy
        )
        XCTAssertTrue(minusTenCore.trigger(AudioVoiceRequest(sample: hotSample, note: 49, channel: 0)))
        var minusTenOutput = Array(repeating: Float(0), count: 223)
        minusTenOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(minusTenCore.render(into: buffer, frameCount: 223))
        }

        let defaultCore = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 256
        )
        XCTAssertTrue(defaultCore.trigger(AudioVoiceRequest(sample: hotSample, note: 49, channel: 0)))
        var defaultOutput = Array(repeating: Float(0), count: 223)
        defaultOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(defaultCore.render(into: buffer, frameCount: 223))
        }

        let minusTenSnapshot = minusTenCore.snapshot()
        let defaultSnapshot = defaultCore.snapshot()
        XCTAssertEqual(minusTenSnapshot.runtimeFixedHeadroomDB, -10)
        XCTAssertEqual(defaultSnapshot.runtimeFixedHeadroomDB, -12)
        XCTAssertEqual(defaultSnapshot.runtimeGainPolicySource, "default")
        XCTAssertTrue(minusTenSnapshot.clippingDetected)
        XCTAssertEqual(minusTenSnapshot.clippingSampleCount, 2)
        XCTAssertFalse(defaultSnapshot.clippingDetected)
        XCTAssertEqual(defaultSnapshot.clippingSampleCount, 0)
        XCTAssertLessThan(defaultSnapshot.outputPeak, minusTenSnapshot.outputPeak)
    }

    func testRuntimeCMixerRenderCoreDistinguishesSilentOutputFromZeroFill() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 2
        )

        var silentOutput = Array(repeating: Float(1), count: 2)
        silentOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 2))
        }
        XCTAssertEqual(silentOutput, [0, 0])

        var snapshot = core.snapshot()
        XCTAssertEqual(snapshot.renderCallbackCount, 1)
        XCTAssertEqual(snapshot.successfulRenderCount, 1)
        XCTAssertEqual(snapshot.failedRenderCount, 0)
        XCTAssertEqual(snapshot.silentOutputCallbackCount, 1)
        XCTAssertEqual(snapshot.unexpectedSilentOutputCount, 0)
        XCTAssertEqual(snapshot.zeroFillCount, 0)

        var zeroFilledOutput = Array(repeating: Float(1), count: 4)
        zeroFilledOutput.withUnsafeMutableBufferPointer { buffer in
            XCTAssertFalse(core.render(into: buffer, frameCount: 4))
        }
        XCTAssertEqual(zeroFilledOutput, [0, 0, 0, 0])

        snapshot = core.snapshot()
        XCTAssertEqual(snapshot.renderCallbackCount, 2)
        XCTAssertEqual(snapshot.successfulRenderCount, 1)
        XCTAssertEqual(snapshot.failedRenderCount, 1)
        XCTAssertEqual(snapshot.silentOutputCallbackCount, 1)
        XCTAssertEqual(snapshot.zeroFillCount, 1)
        XCTAssertEqual(snapshot.underrunCount, 1)
        XCTAssertEqual(snapshot.lastRenderSucceeded, false)
        XCTAssertEqual(snapshot.lastRequestedFrameCount, 4)
        XCTAssertEqual(snapshot.lastRenderedFrameCount, 0)
    }

    func testRuntimeCMixerRenderCoreStopsOnlyRequestedChannel() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let loudSample = makePlaybackSample(instrumentIndex: 1, pcm: [1, 1, 1], baseSampleRate: 44_100)
        let quietSample = makePlaybackSample(instrumentIndex: 2, pcm: [0.25, 0.25, 0.25], baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: loudSample, note: 49, channel: 0)))
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: quietSample, note: 49, channel: 1)))
        let stopResult = core.stopChannelWithDiagnostics(0, reason: "test_channel_stop")

        XCTAssertEqual(stopResult.stoppedVoiceCount, 1)
        XCTAssertEqual(stopResult.snapshotBefore.activeVoiceCount, 2)
        XCTAssertEqual(stopResult.snapshotAfter.activeVoiceCount, 1)

        var output = Array(repeating: Float(0), count: 3)
        output.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 3))
        }
        let gain = RuntimeCMixerOutputPolicy.defaultPolicy.outputGain
        XCTAssertEqual(output, (0..<3).map { (Float(0.25) * Float($0) / 220) * gain })
    }

    func testG03RapidAdapterReplacementsKeepGenerationDeadlinesAndExactCallbackPCM() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            let n = Int(rate * 0.005), starts = [0, n / 2, n / 2 + 17, n / 2 + 34]
            let instruments = Dictionary(uniqueKeysWithValues: (1...2).map { i in
                (i, PlaybackInstrument(index: i, samples: [.init(instrumentIndex: i, sampleIndex: 0,
                    pcm: Array(repeating: i == 1 ? 0.5 : -0.25, count: 4096), volume: 0.25,
                    relativeNote: 0, finetune: 0, baseSampleRate: 8363,
                    loopStart: 0, loopLength: 4096, loopType: 1)], noteSampleMap: Array(repeating: 0, count: 96)))
            })
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: (0..<4).map {
                makePlaybackRow(index: $0, note: 49, instrument: UInt8($0 % 2 + 1))
            }], instrumentsByIndex: instruments, usesLinearFrequencyTable: linear)
            let seed = PlaybackSongSyntheticAdapter.adapt(song, orderIndex: 0, sampleRate: rate)
            let events = zip(seed.pattern.events, starts).map { event, start in
                SyntheticTrackerEvent(row: 0, scheduledStartFrame: start, sample: event.sample,
                    gain: event.gain, pan: event.pan, playbackStep: event.playbackStep, loop: event.loop)
            }
            let plan = PlaybackSongSyntheticPlan(timingConfig: seed.timingConfig,
                pattern: .init(rowCount: 4, events: events), diagnostics: seed.diagnostics,
                canonicalTickClock: seed.canonicalTickClock, selectionDispatchFacts: .notAdapterProduced)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate, preparedPlan: plan)
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1), end = starts.last! + n + 2
            let reference = PlaybackSongOfflineRenderer(preparedPlan: plan)
                .render(.init(song: song, config: config, frames: end)).block.interleavedPCM
            for chunk in [1, 17, 256, 997] {
                let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
                var pcm = [Float]()
                while pcm.count < end { pcm += renderRuntimePCM(core, frames: min(chunk, end - pcm.count)) }
                XCTAssertEqual(pcm, reference)
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertEqual(applied.map(\.event.id), runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex].id })
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                let births = applied.filter { if case .noteTrigger = $0.result { return true }; return false }
                XCTAssertEqual(births.map(\.event.activeEventIndex), [0, 1, 2, 3])
                for (index, birth) in births.enumerated() where index > 0 {
                    guard case let .noteTrigger(result) = birth.result else { return XCTFail("Missing generation") }
                    let stop = try XCTUnwrap(result.channelStopBeforeAdd)
                    XCTAssertEqual(stop.rampedVoiceCount, 1)
                    XCTAssertEqual(stop.replacementRampFrames, n)
                    XCTAssertEqual(stop.replacementOldVoiceState?.sampleStep, events[index - 1].playbackStep)
                }
                XCTAssertEqual(core.snapshot().rampDownStartCount, 3)
                XCTAssertEqual(core.snapshot().rampDownCompletionCount, 3)
                XCTAssertEqual(core.snapshot().activeVoiceCount, 1)
                XCTAssertEqual(core.snapshot().abruptRampDownStopCount, 0)
                XCTAssertEqual(core.adapterVoiceDiagnosticForTesting(eventIndex: 3)?.samplePosition,
                    Double(end - starts[3]) * events[3].playbackStep)
            }
        } }
    }

    func testRuntimeCMixerRenderCoreRampsPriorVoiceOnSameChannelReplacement() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 64,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let firstSample = makePlaybackSample(instrumentIndex: 1, pcm: Array(repeating: 1, count: 64), baseSampleRate: 44_100)
        let otherChannelSample = makePlaybackSample(instrumentIndex: 2, pcm: Array(repeating: 0.25, count: 64), baseSampleRate: 44_100)
        let replacementSample = makePlaybackSample(instrumentIndex: 3, pcm: Array(repeating: 0.5, count: 64), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: firstSample, note: 49, channel: 0)))
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: otherChannelSample, note: 49, channel: 1)))
        let replacement = core.triggerWithDiagnostics(AudioVoiceRequest(sample: replacementSample, note: 49, channel: 0))

        XCTAssertTrue(replacement.succeeded)
        XCTAssertEqual(replacement.channelStopBeforeAdd?.stoppedVoiceCount, 0)
        XCTAssertEqual(replacement.channelStopBeforeAdd?.rampedVoiceCount, 1)
        XCTAssertEqual(replacement.channelStopBeforeAdd?.replacementRampFrames, CSoftwareMixer.songReplacementRampFrameCount(sampleRate: 44_100))
        XCTAssertEqual(replacement.channelStopBeforeAdd?.replacementVoicesOverlap, true)
        XCTAssertEqual(replacement.snapshotAfter.activeVoiceCount, 3)
        XCTAssertEqual(replacement.snapshotAfter.rampingOutVoiceCount, 1)
        XCTAssertEqual(replacement.snapshotAfter.rampDownStartCount, 1)

        var output = Array(repeating: Float(0), count: 34)
        output.withUnsafeMutableBufferPointer { buffer in
            XCTAssertTrue(core.render(into: buffer, frameCount: 34))
        }
        // The displaced age-zero attack stays silent; the other two onsets progress normally.
        XCTAssertEqual(output[0], 0, accuracy: 0.000_001)
        XCTAssertEqual(output[30], 0.75 * 30 / 220, accuracy: 0.000_001)
        XCTAssertEqual(output[31], 0.75 * 31 / 220, accuracy: 0.000_001)
        XCTAssertEqual(output[33], 0.75 * 33 / 220, accuracy: 0.000_001)
        XCTAssertEqual(core.snapshot().activeVoiceCount, 3)
        XCTAssertEqual(core.snapshot().rampingOutVoiceCount, 1)
        XCTAssertEqual(core.snapshot().rampDownCompletionCount, 0)
        XCTAssertEqual(core.snapshot().abruptRampDownStopCount, 0)
    }

    func testRuntimeCMixerSameFrameAdapterUpdateBeforeReplacementReportsRampState() throws {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 64,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let oldEvent = SyntheticTrackerEvent(
            row: 0,
            scheduledStartFrame: 0,
            sample: MixerSampleBuffer(monoPCM: Array(repeating: Float(1), count: 64)),
            gain: 1,
            pan: 0,
            playbackStep: 1
        )
        let replacementEvent = SyntheticTrackerEvent(
            row: 0,
            scheduledStartFrame: 0,
            sample: MixerSampleBuffer(monoPCM: Array(repeating: Float(0.5), count: 64)),
            gain: 1,
            pan: 0,
            playbackStep: 1
        )
        let oldMapping = makeSyntheticEventMapping(channelIndex: 0, eventIndex: 0)
        let replacementMapping = makeSyntheticEventMapping(channelIndex: 0, eventIndex: 1)

        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(oldEvent, eventIndex: 0, mapping: oldMapping).succeeded)
        let gainPanUpdate = core.applyAdapterGainPanUpdateWithDiagnostics(
            channel: 0,
            activeEventIndex: 0,
            gain: 0.25,
            pan: 0.75
        )
        let stepUpdate = core.applyAdapterStepUpdateWithDiagnostics(
            channel: 0,
            activeEventIndex: 0,
            playbackStep: 2
        )
        let replacement = core.triggerAdapterEventWithDiagnostics(
            replacementEvent,
            eventIndex: 1,
            mapping: replacementMapping
        )
        let stop = try XCTUnwrap(replacement.channelStopBeforeAdd)

        XCTAssertEqual(gainPanUpdate.disposition, "update_applied")
        XCTAssertEqual(stepUpdate.disposition, "update_applied")
        XCTAssertEqual(stop.replacementGainPanAppliedBeforeRamp, false)
        XCTAssertEqual(stop.replacementStepAppliedBeforeRamp, false)
        XCTAssertEqual(stop.replacementOldVoiceState?.gain ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementOldVoiceState?.pan ?? -1, 0, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementRampStartState?.gainRampStart ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementRampStartState?.pan ?? -1, 0, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementRampStartState?.sampleStep ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementRampTargetGain ?? -1, 0, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementNewVoiceIndex, replacement.newVoiceIndex)
        XCTAssertEqual(stop.replacementNewVoiceChannelTag, 0)
    }

    func testRuntimeCMixerScheduledSameFrameMixedBurstOrderingIsDeterministicForReplacement() {
        func renderFirstFrame() -> Float {
            let core = RuntimeCMixerRenderCore(
                config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
                maximumRenderFrames: 64,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                    RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
                ])
            )
            let oldEvent = SyntheticTrackerEvent(
                row: 0,
                scheduledStartFrame: 0,
                sample: MixerSampleBuffer(monoPCM: Array(repeating: Float(1), count: 64)),
                gain: 1
            )
            let replacementEvent = SyntheticTrackerEvent(
                row: 0,
                scheduledStartFrame: 0,
                sample: MixerSampleBuffer(monoPCM: Array(repeating: Float(0.5), count: 64)),
                gain: 1
            )
            let oldMapping = makeSyntheticEventMapping(channelIndex: 0, eventIndex: 0)
            let replacementMapping = makeSyntheticEventMapping(channelIndex: 0, eventIndex: 1)
            XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(oldEvent, eventIndex: 0, mapping: oldMapping).succeeded)
            core.configureAdapterEventScheduleForTesting([
                RuntimeCMixerAdapterEvent(
                    id: 2,
                    source: PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0),
                    channelIndex: 0,
                    syntheticTick: 0,
                    scheduledFrame: 0,
                    action: .noteTrigger(eventIndex: 1, event: replacementEvent, mapping: replacementMapping),
                    categories: ["note_trigger", "replacement"]
                ),
                RuntimeCMixerAdapterEvent(
                    id: 1,
                    source: PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0),
                    channelIndex: 0,
                    syntheticTick: 0,
                    scheduledFrame: 0,
                    action: .gainPanUpdate(activeEventIndex: 0, gain: 0.25, pan: nil),
                    categories: ["gain_pan_update"]
                )
            ], runtimeFrameOffset: 0)
            return renderRuntimePCM(core, frames: 1)[0]
        }

        let first = renderFirstFrame()
        XCTAssertEqual(renderFirstFrame(), first, accuracy: 0.000_001)
    }

    func testRuntimeCMixerReplacementDiagnosticsExposeKeyOffFadeoutState() throws {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 64,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let oldEvent = SyntheticTrackerEvent(
            row: 0,
            scheduledStartFrame: 0,
            sample: MixerSampleBuffer(monoPCM: Array(repeating: Float(1), count: 64)),
            gain: 1,
            keyOffFrame: 0,
            fadeoutFrameDecrement: 0.25
        )
        let replacementEvent = SyntheticTrackerEvent(
            row: 0,
            scheduledStartFrame: 1,
            sample: MixerSampleBuffer(monoPCM: Array(repeating: Float(0.5), count: 64)),
            gain: 1
        )
        let oldMapping = makeSyntheticEventMapping(channelIndex: 0, eventIndex: 0)
        let replacementMapping = makeSyntheticEventMapping(channelIndex: 0, eventIndex: 1)

        XCTAssertTrue(core.triggerAdapterEventWithDiagnostics(oldEvent, eventIndex: 0, mapping: oldMapping).succeeded)
        _ = renderRuntimePCM(core, frames: 1)
        let replacement = core.triggerAdapterEventWithDiagnostics(
            replacementEvent,
            eventIndex: 1,
            mapping: replacementMapping
        )
        let stop = try XCTUnwrap(replacement.channelStopBeforeAdd)

        XCTAssertEqual(stop.replacementKeyOffAppliedBeforeRamp, true)
        XCTAssertEqual(stop.replacementFadeoutAppliedBeforeRamp, true)
        XCTAssertEqual(stop.replacementOldVoiceState?.keyOn, false)
        XCTAssertEqual(stop.replacementOldVoiceState?.fadeoutValue ?? -1, 0.75, accuracy: 0.000_001)
        XCTAssertEqual(stop.replacementRampStartState?.keyOn, false)
        XCTAssertEqual(stop.replacementRampStartState?.fadeoutValue ?? -1, 0.75, accuracy: 0.000_001)
    }

    func testRuntimeCMixerGlobalStopClearsReplacementRampImmediately() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let firstSample = makePlaybackSample(pcm: Array(repeating: 1, count: 64), baseSampleRate: 44_100)
        let replacementSample = makePlaybackSample(instrumentIndex: 2, pcm: Array(repeating: 0.5, count: 64), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: firstSample, note: 49, channel: 0)))
        XCTAssertTrue(core.triggerWithDiagnostics(AudioVoiceRequest(sample: replacementSample, note: 49, channel: 0)).succeeded)
        let stop = core.stopAllWithDiagnostics(reason: "transport_stop_all")

        XCTAssertEqual(stop.targetedAllVoices, true)
        XCTAssertEqual(stop.snapshotBefore.activeVoiceCount, 2)
        XCTAssertEqual(stop.snapshotAfter.activeVoiceCount, 0)
        XCTAssertEqual(stop.snapshotAfter.loadedVoiceCount, 0)
        XCTAssertEqual(renderRuntimePCM(core, frames: 4), [0, 0, 0, 0])
    }

    func testRuntimeCMixerGainPanUpdateTargetsOnlyRequestedChannel() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 64,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let firstSample = makePlaybackSample(pcm: Array(repeating: 1, count: 80), baseSampleRate: 44_100)
        let secondSample = makePlaybackSample(instrumentIndex: 2, pcm: Array(repeating: 2, count: 80), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: firstSample, note: 49, channel: 0)))
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: secondSample, note: 49, channel: 1)))
        let update = core.updateWithDiagnostics(
            channel: 1,
            controls: AudioChannelControls(volumeScale: 0.25, pitchOffsetSemitones: 0, panning: 0)
        )
        let output = renderRuntimePCM(core, frames: 40)

        XCTAssertEqual(update.traceAction, "c_mixer_update_gain_pan_applied")
        XCTAssertEqual(update.disposition, "update_applied")
        XCTAssertEqual(update.updateType, "gain")
        XCTAssertEqual(update.channel, 1)
        XCTAssertEqual(update.targetVoiceIndex, 1)
        XCTAssertEqual(update.gainBefore ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(update.gainAfter ?? -1, 0.25, accuracy: 0.000_001)
        XCTAssertEqual(output[39], 1.5 * 39 / 220, accuracy: 0.000_001)
    }

    func testRuntimeCMixerStepUpdateTargetsOnlyRequestedChannel() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let firstSample = makePlaybackSample(pcm: [100, 101, 102, 103, 104, 105, 106, 107], baseSampleRate: 44_100)
        let secondSample = makePlaybackSample(instrumentIndex: 2, pcm: [0, 1, 2, 3, 4, 5, 6, 7], baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: firstSample, note: 49, channel: 0)))
        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: secondSample, note: 49, channel: 1)))
        let update = core.updateWithDiagnostics(
            channel: 1,
            controls: AudioChannelControls(volumeScale: 1, pitchOffsetSemitones: 12, panning: 0)
        )
        let output = renderRuntimePCM(core, frames: 4)

        XCTAssertEqual(update.traceAction, "c_mixer_update_step_applied")
        XCTAssertEqual(update.disposition, "update_applied")
        XCTAssertEqual(update.updateType, "step")
        XCTAssertEqual(update.channel, 1)
        XCTAssertEqual(update.targetVoiceIndex, 1)
        XCTAssertEqual(update.sampleStepBefore ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(update.sampleStepAfter ?? -1, 2, accuracy: 0.000_001)
        let expected = (0..<4).map { frame -> Float in
            let onset = Float(frame) / 220
            return Float(100 + frame) * onset + Float(2 * frame) * onset
        }
        XCTAssertEqual(output, expected)
    }

    func testRuntimeCMixerCombinedGainPanStepUpdateIsDeterministic() {
        func makeCore() -> RuntimeCMixerRenderCore {
            let core = RuntimeCMixerRenderCore(
                config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
                maximumRenderFrames: 80,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                    RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
                ])
            )
            let sample = makePlaybackSample(
                pcm: (0..<160).map { Float($0) },
                baseSampleRate: 44_100
            )
            XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
            return core
        }
        let first = makeCore()
        let second = makeCore()

        let firstUpdate = first.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 0.5, pitchOffsetSemitones: 12, panning: 1)
        )
        let secondUpdate = second.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 0.5, pitchOffsetSemitones: 12, panning: 1)
        )

        XCTAssertEqual(firstUpdate.traceAction, "c_mixer_update_gain_pan_step_applied")
        XCTAssertEqual(firstUpdate.disposition, "update_applied")
        XCTAssertEqual(firstUpdate.updateType, "combined")
        XCTAssertEqual(firstUpdate.reason, "runtime_c_mixer_update_applied_combined")
        XCTAssertEqual(firstUpdate.gainBefore ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(firstUpdate.gainAfter ?? -1, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(firstUpdate.panBefore ?? -1, 0, accuracy: 0.000_001)
        XCTAssertEqual(firstUpdate.panAfter ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(firstUpdate.sampleStepBefore ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(firstUpdate.sampleStepAfter ?? -1, 2, accuracy: 0.000_001)
        XCTAssertEqual(firstUpdate, secondUpdate)
        XCTAssertEqual(renderRuntimePCM(first, frames: 40), renderRuntimePCM(second, frames: 40))
    }

    func testRuntimeCMixerGainDeltaBelowEpsilonIsSuppressedAndDoesNotRestartRamp() {
        func makeCore() -> RuntimeCMixerRenderCore {
            let core = RuntimeCMixerRenderCore(
                config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
                maximumRenderFrames: 80,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                    RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
                ])
            )
            let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 96), baseSampleRate: 44_100)
            XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
            XCTAssertEqual(
                core.updateWithDiagnostics(
                    channel: 0,
                    controls: AudioChannelControls(volumeScale: 0, pitchOffsetSemitones: 0, panning: 0)
                ).traceAction,
                "c_mixer_update_gain_pan_applied"
            )
            return core
        }
        let baseline = makeCore()
        let candidate = makeCore()

        _ = renderRuntimePCM(baseline, frames: 16)
        _ = renderRuntimePCM(candidate, frames: 16)
        let suppressed = candidate.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: Float(RuntimeCMixerRenderCore.updateEpsilon / 2),
                pitchOffsetSemitones: 0,
                panning: 0
            )
        )

        XCTAssertEqual(suppressed.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(suppressed.gainUpdateStatus, "suppressed_epsilon")
        XCTAssertTrue(suppressed.epsilonSuppressedGain)
        XCTAssertFalse(suppressed.gainPanAttempted)
        XCTAssertEqual(suppressed.reason, "runtime_c_mixer_update_suppressed_no_change_epsilon_filtered")
        XCTAssertEqual(renderRuntimePCM(candidate, frames: 24), renderRuntimePCM(baseline, frames: 24))
    }

    func testRuntimeCMixerZeroUpdateEpsilonDiagnosticAppliesTinyMotion() {
        let defaultCore = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let zeroEpsilonCore = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            updatePolicy: RuntimeCMixerUpdatePolicy.resolve(environment: [
                RuntimeCMixerUpdatePolicy.epsilonEnvironmentKey: "0"
            ])
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)
        let tinyGain = 1 - Float(RuntimeCMixerRenderCore.updateEpsilon / 2)

        XCTAssertTrue(defaultCore.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertTrue(zeroEpsilonCore.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        let defaultUpdate = defaultCore.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: tinyGain, pitchOffsetSemitones: 0, panning: 0)
        )
        let zeroEpsilonUpdate = zeroEpsilonCore.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: tinyGain, pitchOffsetSemitones: 0, panning: 0)
        )

        XCTAssertEqual(defaultUpdate.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(defaultUpdate.gainUpdateStatus, "suppressed_epsilon")
        XCTAssertEqual(zeroEpsilonUpdate.traceAction, "c_mixer_update_gain_pan_applied")
        XCTAssertEqual(zeroEpsilonUpdate.gainUpdateStatus, "applied")
        XCTAssertEqual(zeroEpsilonUpdate.updateEpsilon, 0)
        XCTAssertEqual(zeroEpsilonCore.snapshot().runtimeUpdateEpsilonPolicy, "env_runtime_update_epsilon")
    }

    func testRuntimeCMixerPanDeltaBelowEpsilonIsSuppressedAndDoesNotRestartRamp() {
        func makeCore() -> RuntimeCMixerRenderCore {
            let core = RuntimeCMixerRenderCore(
                config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
                maximumRenderFrames: 80,
                outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                    RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
                ])
            )
            let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 96), baseSampleRate: 44_100)
            XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0, panning: 0)))
            XCTAssertEqual(
                core.updateWithDiagnostics(
                    channel: 0,
                    controls: AudioChannelControls(volumeScale: 1, pitchOffsetSemitones: 0, panning: 1)
                ).traceAction,
                "c_mixer_update_gain_pan_applied"
            )
            return core
        }
        let baseline = makeCore()
        let candidate = makeCore()

        _ = renderRuntimePCM(baseline, frames: 16)
        _ = renderRuntimePCM(candidate, frames: 16)
        let suppressed = candidate.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: 1,
                pitchOffsetSemitones: 0,
                panning: 1 - Float(RuntimeCMixerRenderCore.updateEpsilon / 2)
            )
        )

        XCTAssertEqual(suppressed.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(suppressed.panUpdateStatus, "suppressed_epsilon")
        XCTAssertTrue(suppressed.epsilonSuppressedPan)
        XCTAssertFalse(suppressed.gainPanAttempted)
        XCTAssertEqual(suppressed.reason, "runtime_c_mixer_update_suppressed_no_change_epsilon_filtered")
        XCTAssertEqual(renderRuntimePCM(candidate, frames: 24), renderRuntimePCM(baseline, frames: 24))
    }

    func testRuntimeCMixerStepDeltaBelowEpsilonIsSuppressedAndDoesNotScheduleStepUpdate() {
        let baseline = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 80,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let candidate = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 80,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: (0..<128).map { Float($0) }, baseSampleRate: 44_100)
        XCTAssertTrue(baseline.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertTrue(candidate.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))

        let requestedStep = 1 + RuntimeCMixerRenderCore.updateEpsilon / 2
        let suppressed = candidate.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: 1,
                pitchOffsetSemitones: pitchOffsetSemitones(forPlaybackStep: requestedStep),
                panning: 0
            )
        )

        XCTAssertEqual(suppressed.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(suppressed.sampleStepUpdateStatus, "suppressed_epsilon")
        XCTAssertTrue(suppressed.epsilonSuppressedStep)
        XCTAssertFalse(suppressed.stepAttempted)
        XCTAssertEqual(suppressed.sampleStepRequested ?? 0, requestedStep, accuracy: 0.000_000_001)
        XCTAssertEqual(renderRuntimePCM(candidate, frames: 64), renderRuntimePCM(baseline, frames: 64))
    }

    func testRuntimeCMixerDeltaAboveEpsilonAppliesNormally() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: 1 - Float(RuntimeCMixerRenderCore.updateEpsilon * 2),
                pitchOffsetSemitones: 0,
                panning: 0
            )
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_gain_pan_applied")
        XCTAssertEqual(update.disposition, "update_applied")
        XCTAssertEqual(update.updateType, "gain")
        XCTAssertEqual(update.gainUpdateStatus, "applied")
        XCTAssertFalse(update.epsilonSuppressedGain)
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_applied_gain_pan")
    }

    func testRuntimeCMixerCombinedUpdateAppliesOnlyFieldsAboveEpsilon() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)
        let requestedStep = 1 + RuntimeCMixerRenderCore.updateEpsilon / 2

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0, panning: 0)))
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: 1 - Float(RuntimeCMixerRenderCore.updateEpsilon / 2),
                pitchOffsetSemitones: pitchOffsetSemitones(forPlaybackStep: requestedStep),
                panning: 0.5
            )
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_gain_pan_applied")
        XCTAssertEqual(update.disposition, "update_applied")
        XCTAssertEqual(update.updateType, "pan")
        XCTAssertEqual(update.gainUpdateStatus, "suppressed_epsilon")
        XCTAssertEqual(update.panUpdateStatus, "applied")
        XCTAssertEqual(update.sampleStepUpdateStatus, "suppressed_epsilon")
        XCTAssertTrue(update.epsilonSuppressedGain)
        XCTAssertFalse(update.epsilonSuppressedPan)
        XCTAssertTrue(update.epsilonSuppressedStep)
        XCTAssertTrue(update.gainPanApplied)
        XCTAssertFalse(update.stepApplied)
        XCTAssertEqual(update.gainAfter ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(update.panAfter ?? -1, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(update.sampleStepAfter ?? -1, 1, accuracy: 0.000_001)
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_applied_after_epsilon_filter")
    }

    func testRuntimeCMixerAllFieldsBelowEpsilonClassifiesSuppressedNoChange() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 2),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)
        let requestedStep = 1 + RuntimeCMixerRenderCore.updateEpsilon / 2

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0, panning: 0)))
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: 1 - Float(RuntimeCMixerRenderCore.updateEpsilon / 2),
                pitchOffsetSemitones: pitchOffsetSemitones(forPlaybackStep: requestedStep),
                panning: Float(RuntimeCMixerRenderCore.updateEpsilon / 2)
            )
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(update.disposition, "update_suppressed_no_change")
        XCTAssertEqual(update.updateType, "none")
        XCTAssertEqual(update.gainUpdateStatus, "suppressed_epsilon")
        XCTAssertEqual(update.panUpdateStatus, "suppressed_epsilon")
        XCTAssertEqual(update.sampleStepUpdateStatus, "suppressed_epsilon")
        XCTAssertTrue(update.epsilonSuppressedGain)
        XCTAssertTrue(update.epsilonSuppressedPan)
        XCTAssertTrue(update.epsilonSuppressedStep)
        XCTAssertFalse(update.gainPanAttempted)
        XCTAssertFalse(update.stepAttempted)
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_suppressed_no_change_epsilon_filtered")
    }

    @MainActor
    func testRuntimeCMixerTraceCountersRecordEpsilonSuppression() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = RuntimeCMixerAudioEngine(
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ]),
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )

        engine.update(
            channel: 0,
            controls: AudioChannelControls(
                volumeScale: 1 - Float(RuntimeCMixerRenderCore.updateEpsilon / 2),
                pitchOffsetSemitones: RuntimeCMixerRenderCore.updateEpsilon / 2,
                panning: defaultRuntimePan(forChannel: 0) + Float(RuntimeCMixerRenderCore.updateEpsilon / 2)
            )
        )

        let event = traceWriter.events.last
        XCTAssertEqual(event?.runtimeAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(event?.updateSuppressedEpsilonGainCount, 1)
        XCTAssertEqual(event?.updateSuppressedEpsilonPanCount, 1)
        XCTAssertEqual(event?.updateSuppressedEpsilonStepCount, 1)
        XCTAssertEqual(event?.updateSuppressedNoChangeCount, 1)
        XCTAssertEqual(event?.updateAppliedAfterEpsilonFilterCount, 0)
        XCTAssertEqual(event?.updateEpsilon, RuntimeCMixerRenderCore.updateEpsilon)
        XCTAssertEqual(event?.gainUpdateStatus, "suppressed_epsilon")
        XCTAssertEqual(event?.panUpdateStatus, "suppressed_epsilon")
        XCTAssertEqual(event?.sampleStepUpdateStatus, "suppressed_epsilon")
    }

    func testRuntimeCMixerNoChangeGainPanUpdateIsSuppressed() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertEqual(
            core.updateWithDiagnostics(
                channel: 0,
                controls: AudioChannelControls(volumeScale: 0.5, pitchOffsetSemitones: 0, panning: 0)
            ).traceAction,
            "c_mixer_update_gain_pan_applied"
        )
        let suppressed = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 0.5, pitchOffsetSemitones: 0, panning: 0)
        )

        XCTAssertEqual(suppressed.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(suppressed.disposition, "update_suppressed_no_change")
        XCTAssertEqual(suppressed.updateType, "none")
        XCTAssertEqual(suppressed.reason, "runtime_c_mixer_update_suppressed_no_change")
        XCTAssertNil(suppressed.succeeded)
    }

    func testRuntimeCMixerNoChangeStepUpdateIsSuppressed() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertEqual(
            core.updateWithDiagnostics(
                channel: 0,
                controls: AudioChannelControls(volumeScale: 1, pitchOffsetSemitones: 12, panning: 0)
            ).traceAction,
            "c_mixer_update_step_applied"
        )
        let suppressed = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 1, pitchOffsetSemitones: 12, panning: 0)
        )

        XCTAssertEqual(suppressed.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(suppressed.disposition, "update_suppressed_no_change")
        XCTAssertEqual(suppressed.updateType, "none")
        XCTAssertEqual(suppressed.reason, "runtime_c_mixer_update_suppressed_no_change")
        XCTAssertNil(suppressed.succeeded)
    }

    func testRuntimeCMixerGainPanUpdateWithoutActiveVoiceStoresStateForNextNote() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16,
            outputPolicy: RuntimeCMixerOutputPolicy.resolve(environment: [
                RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"
            ])
        )
        let sample = makePlaybackSample(pcm: [1, 1], baseSampleRate: 44_100)
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 0.25, pitchOffsetSemitones: 12, panning: 0),
            context: AudioRuntimeTraceContext(rowIndex: 0, tickInRow: 0, channelIndex: 0, noteValue: 49)
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_stored_channel_state")
        XCTAssertEqual(update.disposition, "update_stored_channel_state")
        XCTAssertEqual(update.updateType, "combined")
        XCTAssertTrue(update.stepAttempted)
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_stored_channel_state_update_before_note_step_deferred_no_active_voice")
        XCTAssertNil(update.targetVoiceIndex)
        XCTAssertNil(update.succeeded)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0, panning: defaultRuntimePan(forChannel: 0))))
        XCTAssertEqual(renderRuntimePCM(core, frames: 2), [0, 0.25 / 220])
    }

    func testRuntimeCMixerStepUpdateWithoutActiveVoiceStaysDeferred() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )

        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 1, pitchOffsetSemitones: 12, panning: defaultRuntimePan(forChannel: 0))
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_deferred_no_active_voice")
        XCTAssertEqual(update.disposition, "update_deferred_no_active_voice")
        XCTAssertEqual(update.updateType, "step")
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_deferred_no_active_voice_missing_runtime_channel_state")
        XCTAssertNil(update.targetVoiceIndex)
        XCTAssertNil(update.succeeded)
    }

    func testRuntimeCMixerUpdateAfterChannelStopIsClassifiedSeparately() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        XCTAssertEqual(core.stopChannelWithDiagnostics(0, reason: "test_stop").stoppedVoiceCount, 1)
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 0.5, pitchOffsetSemitones: 0, panning: 0)
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_deferred_stale_after_stop")
        XCTAssertEqual(update.disposition, "update_deferred_stale_after_stop")
        XCTAssertEqual(update.updateType, "gain")
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_deferred_stale_after_stop")
        XCTAssertNil(update.targetVoiceIndex)
        XCTAssertNil(update.succeeded)
    }

    func testRuntimeCMixerMissingUpdateDataStaysDeferredWithReason() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: .nan)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 0.5, pitchOffsetSemitones: 0, panning: 0)
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_deferred_missing_data")
        XCTAssertEqual(update.disposition, "update_deferred_missing_data")
        XCTAssertEqual(update.updateType, "step")
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_deferred_missing_data_missing_sample_step_target")
        XCTAssertEqual(update.targetVoiceIndex, 0)
        XCTAssertEqual(update.succeeded, false)
    }

    func testRuntimeCMixerUnsupportedUpdateStaysDeferredWithReason() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        let update = core.updateWithDiagnostics(
            channel: 0,
            controls: AudioChannelControls(volumeScale: 1, pitchOffsetSemitones: .nan, panning: 0)
        )

        XCTAssertEqual(update.traceAction, "c_mixer_update_deferred_unsupported")
        XCTAssertEqual(update.disposition, "update_deferred_unsupported")
        XCTAssertEqual(update.updateType, "none")
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_deferred_unsupported_invalid_update_values")
        XCTAssertEqual(update.targetVoiceIndex, 0)
        XCTAssertEqual(update.succeeded, false)
    }

    func testRuntimeCMixerUnchangedUpdateStaysDeferredWithReason() {
        let core = RuntimeCMixerRenderCore(
            config: MixerRenderConfig(sampleRate: 44_100, channelCount: 1),
            maximumRenderFrames: 16
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 1, count: 16), baseSampleRate: 44_100)

        XCTAssertTrue(core.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: 0)))
        let update = core.updateWithDiagnostics(channel: 0, controls: AudioChannelControls())

        XCTAssertEqual(update.traceAction, "c_mixer_update_suppressed_no_change")
        XCTAssertEqual(update.disposition, "update_suppressed_no_change")
        XCTAssertEqual(update.updateType, "none")
        XCTAssertEqual(update.reason, "runtime_c_mixer_update_suppressed_no_change")
        XCTAssertEqual(update.targetVoiceIndex, 0)
        XCTAssertNil(update.succeeded)
    }

    @MainActor
    func testRuntimeCMixerTraceDistinguishesAdapterNoteCutFromAllVoiceClear() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let engine = PlaybackEngine(
            audioEngine: audioEngine,
            runtimeCMixerTraceWriter: traceWriter,
            startsRealtimeTimer: false
        )
        let sample = PlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: Array(repeating: 0.25, count: 4_096),
            volume: 1,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: 8_363
        )
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xC1)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 2, bpm: 125)
        ))

        engine.play(from: nil)
        _ = audioEngine.renderForTesting(frameCount: 1_024)

        let noteCut = traceWriter.events.first { $0.runtimeAction == "c_mixer_adapter_note_cut" }
        XCTAssertEqual(noteCut?.targetScope, "channel")
        XCTAssertEqual(noteCut?.targetedAllVoices, false)
        XCTAssertEqual(noteCut?.orderIndex, 0)
        XCTAssertEqual(noteCut?.rowIndex, 0)
        XCTAssertEqual(noteCut?.channelIndex, 0)
        XCTAssertEqual(noteCut?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(noteCut?.adapterEventCategory, "note_cut")
        XCTAssertEqual(noteCut?.reason, "runtime_c_mixer_adapter_plan_note_cut_applied")
        XCTAssertNotNil(noteCut?.targetVoiceIndex)
        XCTAssertEqual(noteCut?.stopChannelCount, 0)
        XCTAssertNil(traceWriter.events.first {
            $0.runtimeAction == "c_mixer_clear_all" &&
                $0.reason == "per_channel_stop_currently_clears_all_runtime_c_voices"
        })

        engine.stop()

        let clearAll = traceWriter.events.last { $0.runtimeAction == "c_mixer_clear_all" }
        XCTAssertEqual(clearAll?.targetScope, "all_channels")
        XCTAssertEqual(clearAll?.targetedAllVoices, true)
        XCTAssertEqual(clearAll?.reason, "transport_stop")
        XCTAssertNotNil(clearAll?.stoppedVoiceCount)
        XCTAssertGreaterThanOrEqual(clearAll?.clearAllCount ?? 0, 1)
        XCTAssertGreaterThanOrEqual(clearAll?.cMixerRenderedFramesBeforeClear ?? 0, 1_024)
        XCTAssertGreaterThan(clearAll?.cMixerPlaybackSecondsBeforeClear ?? 0, 0)
    }

    @MainActor
    func testRuntimeCMixerTraceRecordsChannelScopedReplacement() {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let engine = PlaybackEngine(
            audioEngine: audioEngine,
            runtimeCMixerTraceWriter: traceWriter,
            startsRealtimeTimer: false
        )
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 4_096), baseSampleRate: 44_100)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: 53, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 125)
        ))

        engine.play(from: nil)
        _ = audioEngine.renderForTesting(frameCount: 1_024)

        let replacementStop = traceWriter.events.first {
            $0.runtimeAction == "c_mixer_stop_channel_ramped" && $0.reason == "note_replacement_stop_channel"
        }
        XCTAssertEqual(replacementStop?.targetScope, "channel")
        XCTAssertEqual(replacementStop?.targetedAllVoices, false)
        XCTAssertEqual(replacementStop?.rowIndex, 1)
        XCTAssertEqual(replacementStop?.channelIndex, 0)
        XCTAssertEqual(replacementStop?.runtimeEventSource, "offline_adapter_plan")
        XCTAssertEqual(replacementStop?.adapterEventCategory, "replacement")
        XCTAssertNil(replacementStop?.stoppedVoiceCount)
        XCTAssertEqual(replacementStop?.rampedVoiceCount, 1)
        XCTAssertEqual(replacementStop?.replacementRampFrames, CSoftwareMixer.songReplacementRampFrameCount(sampleRate: 44_100))
        XCTAssertEqual(replacementStop?.replacementVoicesOverlap, true)
        XCTAssertEqual(replacementStop?.stopChannelCount, 0)
        XCTAssertEqual(replacementStop?.replacementRampCount, 1)
        XCTAssertEqual(replacementStop?.activeVoiceCountBefore, 1)
        XCTAssertEqual(replacementStop?.activeVoiceCountAfter, 2)
        XCTAssertNil(traceWriter.events.first {
            $0.runtimeAction == "c_mixer_clear_all" &&
                $0.reason == "per_channel_stop_currently_clears_all_runtime_c_voices"
        })
    }

    @MainActor
    func testRuntimeCMixerTraceRecordsRowTransitionsWithRenderSnapshot() throws {
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let audioEngine = RuntimeCMixerAudioEngine(
            startsOutputHostOnDemand: false,
            traceWriter: traceWriter
        )
        let engine = PlaybackEngine(
            audioEngine: audioEngine,
            runtimeCMixerTraceWriter: traceWriter,
            startsRealtimeTimer: false
        )
        let sample = makePlaybackSample(pcm: [0.25, 0.25], baseSampleRate: 44_100)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: 53, instrument: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 125)
        ))

        defer { engine.stop(); engine.load(song: nil) }
        engine.play(from: nil)
        engine.advanceOneTick()
        XCTAssertEqual(engine.currentPosition?.rowIndex, 0, "No C frames means no musical row advance")

        let transitions = traceWriter.events.filter { $0.runtimeAction == "row_transition" }
        XCTAssertEqual(transitions.count, 1)
        let initialTransition = try XCTUnwrap(transitions.first)
        XCTAssertEqual(initialTransition.orderIndex, 0)
        XCTAssertEqual(initialTransition.patternIndex, 2)
        XCTAssertEqual(initialTransition.rowIndex, 0)
        XCTAssertEqual(initialTransition.sampleRate, 44_100)
        XCTAssertEqual(initialTransition.channelCount, 2)
        XCTAssertEqual(initialTransition.renderCallbackCount, 0)
        XCTAssertEqual(initialTransition.eventQueueBacklogCount, 0)
        XCTAssertEqual(initialTransition.runtimeHeadroomPolicy, "default_runtime_headroom_db")
        XCTAssertEqual(initialTransition.runtimeOutputGain, RuntimeCMixerOutputPolicy.defaultPolicy.outputGain)
        XCTAssertEqual(initialTransition.transitionPhase, "before_events")
        XCTAssertEqual(initialTransition.nextOrderIndex, 0)
        XCTAssertEqual(initialTransition.nextPatternIndex, 2)
        XCTAssertEqual(initialTransition.nextRowIndex, 0)
        XCTAssertEqual(initialTransition.transitionRuntimeFrame, 0)
        XCTAssertEqual(initialTransition.runtimeEventCategory, "row_transition")
        XCTAssertEqual(initialTransition.cMixerRenderedFrames, 0)
        XCTAssertEqual(initialTransition.cMixerSampleTimeFrame, 0)
        XCTAssertEqual(initialTransition.cMixerSampleTimeOrderIndex, 0)
        XCTAssertEqual(initialTransition.cMixerSampleTimePatternIndex, 2)
        XCTAssertEqual(initialTransition.cMixerSampleTimeRowIndex, 0)
        XCTAssertEqual(initialTransition.cMixerSampleTimeTickInRow, 0)
        XCTAssertEqual(initialTransition.playbackEngineOrderIndex, 0)
        XCTAssertEqual(initialTransition.playbackEnginePatternIndex, 2)
        XCTAssertEqual(initialTransition.playbackEngineRowIndex, 0)
        XCTAssertEqual(initialTransition.playbackEngineTickInRow, 0)
        XCTAssertEqual(initialTransition.plannedSongEndFrame, 1_764)
        XCTAssertEqual(initialTransition.plannedSongEndSeconds ?? 0, 0.04, accuracy: 0.000_001)
        XCTAssertEqual(initialTransition.playbackEngineToCMixerFrameDelta, 0)
        XCTAssertEqual(initialTransition.playbackEngineToCMixerPositionMismatch, false)
        XCTAssertEqual(initialTransition.rowTransitionDeltaCategory, "exact")
        let transitionSummaries = traceWriter.events.filter { $0.runtimeAction == "row_transition_after_events" }
        XCTAssertEqual(transitionSummaries.count, 1)
        let initialSummary = try XCTUnwrap(transitionSummaries.first)
        XCTAssertEqual(initialSummary.transitionPhase, "after_events")
        XCTAssertEqual(initialSummary.activeVoiceCountBefore, 0)
        XCTAssertEqual(initialSummary.activeVoiceCountAfter, 0)
        XCTAssertEqual(initialSummary.eventQueueBacklogCount, 4)
        XCTAssertEqual(initialSummary.transitionReplacementRampCount, 0)
        XCTAssertEqual(initialSummary.transitionUpdateCount, 0)
        // Render the actual row-1 onset at 882; frame 883 is its next-unrendered head.
        _ = audioEngine.renderForTesting(frameCount: 883)
        engine.advanceOneTick()
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(engine.currentPublishedFollowPosition?.sampleTimeFrame, 883)
        XCTAssertEqual(engine.currentPublishedFollowPosition?.position, engine.currentPosition)
        let published = try XCTUnwrap(traceWriter.events.last { $0.runtimeAction == "playback_follow_position_published" })
        XCTAssertEqual(published.publishedPlaybackFollowRowIndex, 1)
        XCTAssertEqual(published.publishedPlaybackFollowSampleTimeFrame, 883)
        XCTAssertEqual(published.publishedPlaybackFollowToCMixerFrameDelta, 0)
        let birth = try XCTUnwrap(traceWriter.events.first {
            $0.runtimeAction == "c_mixer_add_voice" && $0.plannedSourceRowIndex == 1
        })
        XCTAssertEqual(birth.plannedRuntimeFrame, 882)
        XCTAssertEqual(birth.eventAppliedFrame, 882)
        XCTAssertEqual(birth.plannedVsAppliedDelta, 0)
        XCTAssertEqual(birth.runtimeEventSource, "offline_adapter_plan")
        // Initial scheduling breadcrumbs survive; UI polling adds no synthetic row entry.
        XCTAssertEqual(traceWriter.events.filter { $0.runtimeAction == "row_transition" }.count, 1)
        XCTAssertEqual(traceWriter.events.filter { $0.runtimeAction == "row_transition_after_events" }.count, 1)
    }

    @MainActor
    func testPlaybackEngineRuntimeTraceRecordsNoteTriggerContext() {
        let audioOutput = TestPlaybackAudioOutput()
        let runtimeTraceWriter = TestRuntimeCMixerTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, runtimeCMixerTraceWriter: runtimeTraceWriter)
        let sample = PlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: Array(repeating: 0.25, count: 16),
            volume: 1,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: 8_363
        )
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x30, effectType: 0x09, effectParam: 0x02)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        let event = runtimeTraceWriter.events.first { $0.runtimeAction == "note_trigger" }
        XCTAssertEqual(event?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(event?.orderIndex, 0)
        XCTAssertEqual(event?.patternIndex, 2)
        XCTAssertEqual(event?.rowIndex, 0)
        XCTAssertEqual(event?.tickInRow, 0)
        XCTAssertEqual(event?.channelIndex, 0)
        XCTAssertEqual(event?.noteValue, 49)
        XCTAssertEqual(event?.instrumentIndex, 1)
        XCTAssertEqual(event?.effect, "0902")
        XCTAssertEqual(event?.volumeColumn, "30")
        XCTAssertEqual(event?.targetScope, "channel")
        XCTAssertEqual(event?.noteTriggerEventCount, 1)
    }

    private func loadMultiPatternLoopBoundarySong() throws -> PlaybackSong {
        let fixtureURL = try referenceXMFixtureURL("generated/multi-pattern-loop-boundary.xm")
        let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
        return try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)
    }

    private func clearAllEventsAfterRenderStarted(in events: [RuntimeCMixerTraceEvent]) -> [RuntimeCMixerTraceEvent] {
        events.filter {
            $0.runtimeAction == "c_mixer_clear_all" &&
                (($0.cMixerRenderedFramesBeforeClear ?? 0) > 0 || ($0.currentFrame ?? 0) > 0)
        }
    }

    @MainActor
    private func advanceRows(_ rowCount: Int, engine: PlaybackEngine, timing: PlaybackTiming) {
        for _ in 0..<(max(0, rowCount) * timing.ticksPerRow) {
            engine.advanceOneTick()
        }
    }

    private func makeRuntimeEditablePatternLoopSong(notesByRow: [Int: UInt8], rowCount: Int = 4) -> PlaybackSong {
        let sample = makePlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: [0.25, -0.25],
            volume: 1,
            baseSampleRate: 100
        )
        let rows = (0..<rowCount).map { rowIndex in
            makePlaybackRow(
                index: rowIndex,
                note: notesByRow[rowIndex] ?? 0,
                instrument: notesByRow[rowIndex] == nil ? 0 : 1
            )
        }
        return makePlaybackSong(
            orderPatternIndices: [0],
            patternRowsByIndex: [0: rows],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
    }

    private func assertFixturePCMEqual(_ actual: [Float], _ expected: ArraySlice<Float>,
                                       file: StaticString = #filePath, line: UInt = #line) {
        // ARM fixture renders can differ by a few low Float32 bits across chunks.
        // Use the existing fixture/window tolerance; semantic and frame checks stay exact.
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        XCTAssertTrue(actual.allSatisfy(\.isFinite) && expected.allSatisfy(\.isFinite), file: file, line: line)
        XCTAssertLessThanOrEqual(zip(actual, expected).map { abs($0 - $1) }.max() ?? 0, 1e-7,
                                 file: file, line: line)
    }

    private func referenceXMFixtureURL(_ relativePath: String) throws -> URL {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot.appendingPathComponent("tests/reference-xm").appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("Missing reference XM fixture \(relativePath)")
        }
        return url
    }
}

/// C14 keeps ordered physical requests distinct from the C voice's epsilon-filtered state.
final class R02C14OrderedPitchPolicyTests: XCTestCase {
    func testC14OrderedRequestsPreserveSupportedEpsilonAndExactCursor() throws {
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
            pcm: (0..<32768).map { Float(($0 * 137 + 731) % 16384 - 8192) / 32768 },
            volume: 0.5, panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363)
        let cells: [PlaybackCell] = [
            .init(note: 49, instrument: 1, volumeColumn: 0xA4, effectType: 0, effectParam: 0),
            .init(note: 0, instrument: 0, volumeColumn: 0xB8, effectType: 4, effectParam: 0x48),
            .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0)]
        let song = PlaybackSong(title: "Public C14 ordered pitch control",
            orders: [.init(orderIndex: 0, patternIndex: 0)],
            patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map {
                .init(index: $0.offset, cells: [$0.element])
            })], instrumentsByIndex: [1: .init(index: 1, samples: [sample],
                noteSampleMap: Array(repeating: 0, count: 96))], restartOrderIndex: 0,
            endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125),
            usesLinearFrequencyTable: true)
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let ordered = runtime.eventStorage.ordering.map { runtime.events[$0.eventIndex] }
        let n = 7680, requests = ordered.filter { $0.scheduledFrame == n }
        XCTAssertEqual(requests.map(\.id), [3, 4])
        XCTAssertEqual(requests.map(\.activeEventIndex), [0, 0])
        XCTAssertEqual(requests.compactMap { event -> Double? in
            if case let .stepUpdate(_, step) = event.action { return step }; return nil
        }, [10963.0 / 65536, 10835.0 / 65536])
        XCTAssertEqual(ordered.count, runtime.events.count)
        let semantic = try XCTUnwrap(runtime.plan?.semanticPitch(row: 1, tick: 2, channel: 0))
        XCTAssertEqual(semantic.base, .known(4608)); XCTAssertEqual(semantic.output, .known(4666))
        XCTAssertEqual(semantic.incoming, .known(4653)); XCTAssertEqual(semantic.associatedGeneration, 0)
        XCTAssertEqual(semantic.producer, .nativeWriter(span: 0, child: 3))
        for (epsilonText, held, prior): (String?, Int, Int) in [
            ("0", 10835, 11173), (nil, 10835, 11173),
            ("0.003", 10963, 11173), ("0.01", 11418, 11418)] {
            let environment = epsilonText.map { [RuntimeCMixerUpdatePolicy.epsilonEnvironmentKey: $0] } ?? [:]
            let policy = RuntimeCMixerUpdatePolicy.resolve(environment: environment)
            XCTAssertNil(policy.configurationWarning)
            var outputs = [[Float]]()
            // Replay every physical event, with independent callback splits and no coalescing.
            for (events, chunk) in [(runtime.events, 997), (ordered, 509)] {
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 48_000, channelCount: 1),
                    maximumRenderFrames: 1024,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                    updatePolicy: policy)
                core.configureAdapterEventScheduleForTesting(events, runtimeFrameOffset: 0)
                var frame = 0, pcm = [Float]()
                for boundary in [n, n + 1, n + 33] {
                    while frame < boundary {
                        let count = min(chunk, boundary - frame)
                        pcm += renderRuntimePCM(core, frames: count); frame += count
                    }
                    let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                    XCTAssertTrue(voice.active)
                    let elapsed = boundary - n
                    XCTAssertEqual(voice.sampleStep, Double(elapsed == 0 ? prior : held) / 65536)
                    XCTAssertEqual(voice.samplePosition,
                        Double(6720 * 11418 + 960 * prior + elapsed * held) / 65536)
                }
                let applied = core.drainAppliedAdapterEventDiagnostics()
                XCTAssertEqual(applied.map(\.event.id), ordered.filter { $0.scheduledFrame < n + 33 }.map(\.id))
                XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
                let accepted = applied.filter { $0.event.scheduledFrame == n }.compactMap { item -> Bool? in
                    if case let .stepUpdate(result) = item.result { return result.stepApplied }; return nil
                }
                XCTAssertEqual(accepted, epsilonText == "0.01" ? [false, false]
                    : epsilonText == "0.003" ? [true, false] : [true, true])
                outputs.append(pcm)
            }
            XCTAssertEqual(outputs[0], outputs[1])
        }
    }
}

/// ECx changes final output while the same physical source keeps running.
final class ECxRetainedSourceRuntimeTests: XCTestCase {
    func testQuickCutSilentMotionRecoveryAndHardStopAcrossRatesAndModes() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for cut in [0, 3] {
            let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0,
                pcm: (0..<2048).map { Float(64 + ($0 * 37 % 191)) / 1024 },
                volume: 0.5, panning: 128, relativeNote: 0, finetune: 0, baseSampleRate: 8363,
                loopStart: 0, loopLength: 2048, loopType: 1)
            let cells = [(49, 1, 0, 0), (0, 0, 14, 0xC0 + cut), (0, 0, 0, 0), (0, 0, 12, 32), (0, 0, 0, 0)]
            let song = PlaybackSong(title: "Original ECx runtime control", orders: [.init(orderIndex: 0, patternIndex: 0)],
                patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map { index, item in
                    .init(index: index, cells: [.init(note: UInt8(item.0), instrument: UInt8(item.1),
                        volumeColumn: 0, effectType: UInt8(item.2), effectParam: UInt8(item.3))])
                })], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                restartOrderIndex: 0, endBehavior: .stopAtEnd, initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
            let plan = PlaybackSongSyntheticAdapter.adapt(song, orderIndex: 0, sampleRate: rate)
            let events = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate, preparedPlan: plan)
            let config = MixerRenderConfig(sampleRate: rate)
            let n = (6 + cut) * Int(rate / 50), d = Int(rate * 0.005), restore = 18 * Int(rate / 50)
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                updatePolicy: .resolve(environment: [RuntimeCMixerUpdatePolicy.epsilonEnvironmentKey: "0"]))
            core.configureAdapterEventScheduleForTesting(events.events, runtimeFrameOffset: 0)
            var frame = 0, pcm = [Float]()
            for boundary in [n - 1, n, n + 1, n + d - 1, n + d, restore, restore + 1, restore + d + 1] {
                while frame < boundary {
                    let count = min(509, boundary - frame)
                    pcm += renderRuntimePCM(core, frames: count); frame += count
                }
                let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
                XCTAssertTrue(voice.active)
                XCTAssertTrue(voice.keyOn)
                XCTAssertEqual(voice.sampleStep, plan.pattern.events[0].playbackStep)
                XCTAssertEqual(voice.samplePosition, (Double(frame) * voice.sampleStep).truncatingRemainder(dividingBy: 2048), accuracy: 1e-8)
                XCTAssertNil(voice.gainRamp)
                if boundary > n && boundary <= restore {
                    let output = try XCTUnwrap(voice.audibleOutputState)
                    XCTAssertEqual(output.durationFrames, d)
                    XCTAssertEqual(output.positionFrame, min(d, boundary - n))
                    XCTAssertEqual(output.target, [0, 0, 0])
                }
            }
            let offline = PlaybackSongOfflineRenderer(preparedPlan: plan).render(.init(song: song, config: config, frames: frame))
            XCTAssertEqual(pcm, offline.block.interleavedPCM)
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            XCTAssertEqual(applied.filter { $0.event.primaryCategory == "note_cut" }.count, 1)
            XCTAssertEqual(applied.filter { if case .noteTrigger = $0.event.action { return true }; return false }.count, 1)
            let voice = try XCTUnwrap(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
            XCTAssertGreaterThan(voice.audibleOutputState?.current[0] ?? 0, 0)
            core.stop(channel: 0)
            XCTAssertTrue(renderRuntimePCM(core, frames: 64).allSatisfy { $0 == 0 })
            XCTAssertNil(core.adapterVoiceDiagnosticForTesting(eventIndex: 0))
        } } }
    }
}

/// Enabled automatic publication reaches the unchanged generation-addressed runtime C path.
final class InstrumentAutovibratoRuntimeDeliveryTests: XCTestCase {
    func testEnabledOrderedAndBlankTicksMatchOfflinePCMAtBothRatesAndModes() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            func cell(_ note: UInt8 = 0, _ instrument: UInt8 = 0, _ volume: UInt8 = 0,
                      _ effect: UInt8 = 0, _ parameter: UInt8 = 0) -> PlaybackCell {
                .init(note: note, instrument: instrument, volumeColumn: volume,
                    effectType: effect, effectParam: parameter)
            }
            let instruments = Dictionary(uniqueKeysWithValues: (1...2).map { index in
                (index, PlaybackInstrument(index: index, samples: [.init(instrumentIndex: index, sampleIndex: 0,
                    pcm: (0..<4096).map { Float(($0 * (index == 1 ? 79 : 113) + 293) % 2048 - 1024) / 4096 },
                    volume: 0.5, relativeNote: 0, finetune: 0, baseSampleRate: index == 1 ? 8363 : 12000,
                    loopStart: 17, loopLength: 2031, loopType: 1)],
                    autoVibrato: .init(waveformType: UInt8(index - 1), sweep: index == 1 ? 0 : 16, depth: 8, rate: 16),
                    noteSampleMap: Array(repeating: 0, count: 96)))
            })
            let cells = [cell(49, 1, 0xa4), cell(), cell(0, 0, 0xb8, 4, 0x48), cell(),
                cell(61, 2), cell(), cell(0, 0, 0, 6, 0), cell()]
            let song = PlaybackSong(title: "Public enabled automatic runtime delivery",
                orders: [.init(orderIndex: 0, patternIndex: 0)],
                patternsByIndex: [0: .init(index: 0, rows: cells.enumerated().map { .init(index: $0.offset, cells: [$0.element]) })],
                instrumentsByIndex: instruments, restartOrderIndex: 0, endBehavior: .stopAtEnd,
                initialTiming: .init(speed: 6, bpm: 125), usesLinearFrequencyTable: linear)
            let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate)
            let plan = try XCTUnwrap(runtime.plan)
            XCTAssertFalse(plan.instrumentAutovibratoRequests.isEmpty)
            let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
            let frames = cells.count * 6 * Int(rate / 50)
            let request = PlaybackSongOfflineRenderRequest(song: song, config: config, frames: frames)
            let renderer = PlaybackSongOfflineRenderer(preparedPlan: plan)
            let expected = renderer.render(request).block.interleavedPCM
            let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 1024,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            core.configureAdapterEventScheduleForTesting(runtime.events, runtimeFrameOffset: 0)
            var actual = [Float]()
            while actual.count < frames { actual += renderRuntimePCM(core, frames: min(997, frames - actual.count)) }
            XCTAssertEqual(actual.count, expected.count)
            XCTAssertLessThanOrEqual(zip(actual, expected).map { abs($0 - $1) }.max() ?? 0, 1e-7)
            let applied = core.drainAppliedAdapterEventDiagnostics()
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
            XCTAssertTrue(applied.contains { $0.event.categories.contains("instrument_auto_pitch") })
        } }
    }
}
