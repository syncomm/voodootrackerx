import AVFoundation
import AudioToolbox
import Foundation
import os
import Synchronization

@MainActor
protocol RuntimeAudioDiagnosticOutput: AnyObject {
    func trigger(_ request: AudioVoiceRequest, context: AudioRuntimeTraceContext?)
    func update(channel: Int, controls: AudioChannelControls, context: AudioRuntimeTraceContext?)
    func stop(channel: Int, context: AudioRuntimeTraceContext?)
    func stopAll(context: AudioRuntimeTraceContext?, reason: String)
    func recordTransition(previousContext: AudioRuntimeTraceContext?, context: AudioRuntimeTraceContext?, phase: String, reason: String)
    func recordPublishedPlaybackFollowPosition(
        timerContext: AudioRuntimeTraceContext?,
        publishedPosition: PlaybackFollowPosition,
        publicationDisabled: Bool,
        consumedByUI: Bool,
        duplicateSuppressed: Bool,
        resolverFailureReason: String?
    )
}

@MainActor
protocol RuntimeCMixerAdmissionFailureConsuming: AnyObject {
    /// Takes the current generation's first admission failure once, without resuming audio.
    func consumeRuntimeAdmissionFailure() -> RuntimeCMixerAdmissionFault?
    /// Quiesces callback publication before the final automatic-stop fault handoff.
    func quiesceOutputAndConsumeAdmissionFailure() -> RuntimeCMixerAdmissionFault?
}

@MainActor
protocol RuntimeCMixerAdapterEventConsuming: AnyObject {
    var hasRuntimeAdapterEventPlan: Bool { get }

    func configureRuntimeAdapterEventPlan(_ plan: RuntimeCMixerAdapterEventPlan, generationMS: Double?, timingSession: PlaybackTimingTraceSession?)
    func resetRuntimeAdapterEventConsumption()
    func consumeRuntimeAdapterEvents(
        context: AudioRuntimeTraceContext?,
        patternLoopRange: PlaybackPatternLoopRange?,
        timingSession: PlaybackTimingTraceSession?
    )
}

enum RuntimeUserLoopPlaybackFailure {
    case planning(RuntimeLoopNativeDeliveryFault, RuntimeLoopPlanningSession.Failure?)
    case host(RuntimeLoopNativeHostFault)
    case refresh(RuntimeLoopNativeScope, RuntimeLoopPlanningSession.RefreshRefusal)

    var scope: RuntimeLoopNativeScope {
        switch self { case let .planning(fault, _): return fault.scope; case let .host(fault): return fault.scope; case let .refresh(scope, _): return scope }
    }

    var stopReason: String {
        switch self {
        case .planning(let fault, _):
            switch fault.reason {
            case .missingSuccessor: return "loop_planning_underrun"
            case .invalidBoundary: return "loop_invalid_boundary"
            case .invalidSuccessor: return "loop_invalid_successor"
            case .invalidCommand: return "loop_invalid_command"
            case .nativeRenderFailure: return "loop_native_render_failure"
            case .nativeCommandFailure: return "loop_native_command_failure"
            }
        case .host: return "loop_host_state_unavailable"
        case .refresh: return "loop_refresh_requires_restart"
        }
    }
}

@MainActor
protocol RuntimeCMixerUserLoopConsuming: AnyObject {
    var hasRuntimeUserLoop: Bool { get }
    /// Prepares the existing quiescent host and reads its declared callback capacity.
    func prepareRuntimeUserLoopCallbackCapacity() -> Int?
    /// Installs a ready generation while the host is quiescent; no normal full-plan fallback.
    func configureRuntimeUserLoop(_ session: RuntimeLoopPlanningSession,
                                  preparation: RuntimeLoopPlanningSession.Preparation) -> Bool
    /// Missing-boundary faults become visible only after native source retirement.
    func consumeRuntimeUserLoopFailure() -> RuntimeUserLoopPlaybackFailure?
    /// Sample-time follow is a fixed atomic capsule and takes no render lock.
    func runtimeUserLoopPosition() -> RuntimeLoopNativeFollowSnapshot?
    /// Finite playback completes only after its native song-tail deadline.
    func consumeRuntimeSongContinuationCompletion() -> RuntimeLoopNativeSongCompletion?
}

extension RuntimeCMixerUserLoopConsuming {
    func consumeRuntimeSongContinuationCompletion() -> RuntimeLoopNativeSongCompletion? { nil }
}

/// One clock observation. Normal sampleTimeFrame retains its mapped plan meaning;
/// runtimeFrame is the raw next-unrendered C frame in both playback modes.
struct RuntimeCMixerPlaybackHead {
    let runtimeFrame: UInt64
    let follow: PlaybackFollowPosition
    let timing: PlaybackTiming
    let actualTickCount: Int
}

enum RuntimeCMixerPlaybackHeadCapture {
    case captured(RuntimeCMixerPlaybackHead)
    case notRendered
    case unavailable(String)
}

/// Actual C playback supplies position; a UI timer only chooses when to publish it.
@MainActor
protocol RuntimeCMixerPlaybackHeadProviding: AnyObject {
    var hasRuntimePlaybackHead: Bool { get }
    func runtimePlaybackHead() -> RuntimeCMixerPlaybackHead?
    /// Stops host delivery and captures before Core reset destroys its coordinate map.
    func quiesceAndCaptureRuntimePlaybackHead() -> RuntimeCMixerPlaybackHeadCapture
}

private struct RuntimeCMixerEventCounters: Equatable {
    var cMixerAddVoiceCount: UInt64 = 0
    var gainPanUpdateCount: UInt64 = 0
    var stepUpdateCount: UInt64 = 0
    var updateSuppressedEpsilonGainCount: UInt64 = 0
    var updateSuppressedEpsilonPanCount: UInt64 = 0
    var updateSuppressedEpsilonStepCount: UInt64 = 0
    var updateSuppressedNoChangeCount: UInt64 = 0
    var updateAppliedAfterEpsilonFilterCount: UInt64 = 0
    var stopChannelCount: UInt64 = 0
    var replacementRampCount: UInt64 = 0
    var clearAllCount: UInt64 = 0
    var consumedPlannedEventCount: UInt64 = 0
    var skippedUnmatchedPlannedEventCount: UInt64 = 0
    var fallbackToSimpleRuntimeEventCount: UInt64 = 0
}

private struct RuntimeCMixerEventTimingTraceFields: Equatable {
    let runtimeEventCategory: String?
    let plannedEventID: Int?
    let plannedSourceOrderIndex: Int?
    let plannedSourcePatternIndex: Int?
    let plannedSourceRowIndex: Int?
    let plannedSourceTickInRow: Int?
    let plannedSourceChannelIndex: Int?
    let plannedEventFrame: Int?
    let plannedRuntimeFrame: Int?
    let plannedRuntimeFrameOffset: Int?
    let runtimeApplicationFrame: UInt64?
    let eventFrameDelta: Int?
    let eventApplicationTiming: String?
    let eventAppliedFrame: UInt64?
    let inCallbackOffset: Int?
    let plannedVsAppliedDelta: Int?
    let sameFrameBurstSize: Int?
    let sameFrameBurst: RuntimeCMixerSameFrameBurstDiagnostic?
    let adapterActiveEventIndex: Int?
    let adapterCurrentEventIndexBefore: Int?
    let adapterCurrentEventIndexAfter: Int?
    let adapterChannelAssociationRetained: Bool?
    let adapterSustainedVoiceUpdate: Bool?
    let callbackIndex: UInt64?
    let callbackRequestedFrameCount: Int?
    let callbackStartFrame: UInt64?
    let callbackEndFrame: UInt64?
}

private struct RuntimeCMixerTransitionTraceFields: Equatable {
    let previousContext: AudioRuntimeTraceContext?
    let nextContext: AudioRuntimeTraceContext?
    let phase: String
    let runtimeFrame: UInt64
    let replacementRampCount: UInt64?
    let updateCount: UInt64?
}

private struct RuntimeCMixerSampleTimePositionTraceFields: Equatable {
    let cMixerRenderedFrames: UInt64
    let cMixerPlaybackSeconds: Double?
    let cMixerSampleTimeFrame: Int?
    let cMixerSampleTimePositionStatus: String?
    let cMixerSampleTimeOrderIndex: Int?
    let cMixerSampleTimePatternIndex: Int?
    let cMixerSampleTimeRowIndex: Int?
    let cMixerSampleTimeTickInRow: Int?
    let cMixerSampleTimeSyntheticRow: Int?
    let playbackEngineOrderIndex: Int?
    let playbackEnginePatternIndex: Int?
    let playbackEngineRowIndex: Int?
    let playbackEngineTickInRow: Int?
    let playbackEngineToCMixerFrameDelta: Int?
    let playbackEngineToCMixerPositionMismatch: Bool?
    let rowTransitionDeltaCategory: String?
}

private struct RuntimeCMixerPendingTransition: Equatable {
    let previousContext: AudioRuntimeTraceContext?
    let nextContext: AudioRuntimeTraceContext?
    let snapshot: RuntimeCMixerRenderSnapshot
    let replacementRampCount: UInt64
    let updateCount: UInt64
}

struct RuntimeCMixerHostFailure: Equatable {
    enum Reason { case overlap, start, stop, dispose }
    let registration: UInt64
    let reason: Reason
    let status: OSStatus
    let lastPublishedNativeFrame: UInt64
}

/// One registration, one admission window. Closing cannot race a separate reader
/// increment. The single atomic claim either owns the core or rejects immediately.
final class RuntimeCMixerCallbackContext: @unchecked Sendable {
    private static let closed = 1, active = 2, overlap = 4
    private let gate = Atomic<Int>(1)
    private let callbacks = Atomic<UInt64>(0)
    private let renderCore: RuntimeCMixerRenderCore
    let generation: UInt64

    init(generation: UInt64, core: RuntimeCMixerRenderCore) {
        self.generation = generation
        renderCore = core
    }

    fileprivate func open() { gate.store(0, ordering: .releasing) }
    func close() { _ = gate.bitwiseOr(Self.closed, ordering: .acquiringAndReleasing) }
    var drained: Bool {
        callbacks.load(ordering: .acquiring) == 0 && gate.load(ordering: .acquiring) & Self.active == 0
    }
    var overlapped: Bool { gate.load(ordering: .acquiring) & Self.overlap != 0 }

    func claim() -> Bool {
        let claim = gate.compareExchange(expected: 0, desired: Self.active, ordering: .acquiringAndReleasing)
        if claim.original == Self.active {
            // A real simultaneous pull invalidates this registration only. A
            // late call on an already closed generation must not fault its successor.
            _ = gate.bitwiseOr(Self.overlap, ordering: .releasing)
        }
        return claim.exchanged
    }

    func finish() { _ = gate.bitwiseAnd(~Self.active, ordering: .releasing) }

    func render(flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, frameCount: UInt32,
                ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
        // Include rejected calls in the lifetime fence, even though only a
        // successful claim lets a callback borrow the render state.
        _ = callbacks.wrappingAdd(1, ordering: .acquiringAndReleasing)
        defer { _ = callbacks.wrappingSubtract(1, ordering: .releasing) }
        guard let ioData else { return noErr }
        guard claim() else {
            flags.pointee.insert(.unitRenderAction_OutputIsSilence)
            let buffers = UnsafeMutableAudioBufferListPointer(ioData)
            // This host negotiates mono/stereo Float32. Bound invalid layouts
            // as well as the ordinary split and interleaved case.
            for index in 0..<min(buffers.count, 2) {
                let buffer = buffers[index]
                guard let data = buffer.mData else { continue }
                let samples = min(Int(frameCount), 16_384) * min(2, max(1, Int(buffer.mNumberChannels)))
                memset(data, 0, min(Int(buffer.mDataByteSize), samples * MemoryLayout<Float>.stride))
            }
            return noErr
        }
        defer { finish() }
        return renderCore.render(frameCount: frameCount, ioData: ioData)
    }
}

private let runtimeCMixerDefaultOutputUnitRenderCallback: AURenderCallback = { refcon, flags, _, _, frames, buffers in
    // AU registration pins this object through successful Stop and callback
    // replacement/disposal. No host or payload ownership transfers on this stack.
    Unmanaged<RuntimeCMixerCallbackContext>.fromOpaque(refcon)._withUnsafeGuaranteedRef {
        $0.render(flags: flags, frameCount: frames, ioData: buffers)
    }
}

/// Control-side calls only. Dependency injection permits real lifecycle tests
/// for Stop/disposal errors without changing hardware or a global Audio Unit.
struct RuntimeCMixerUnitCalls {
    var create: (UnsafeMutablePointer<AudioUnit?>) -> OSStatus = { unit in
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_DefaultOutput, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return kAudio_ParamError }
        return AudioComponentInstanceNew(component, unit)
    }
    var setFormat: (AudioUnit, inout AudioStreamBasicDescription) -> OSStatus = {
        AudioUnitSetProperty($0, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &$1,
                             UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
    }
    var install: (AudioUnit, inout AURenderCallbackStruct) -> OSStatus = {
        AudioUnitSetProperty($0, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &$1,
                             UInt32(MemoryLayout<AURenderCallbackStruct>.size))
    }
    var initialize: (AudioUnit) -> OSStatus = AudioUnitInitialize
    var start: (AudioUnit) -> OSStatus = AudioOutputUnitStart
    var stop: (AudioUnit) -> OSStatus = AudioOutputUnitStop
    var uninitialize: (AudioUnit) -> OSStatus = AudioUnitUninitialize
    var dispose: (AudioUnit) -> OSStatus = AudioComponentInstanceDispose
    var capacity: (AudioUnit) -> Int? = { unit in
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global, 0, &frames, &size)
        return status == noErr && frames > 0 ? Int(frames) : nil
    }
}

/// Main controls this owner. Its final release may hand a failed, closed unit
/// to off-audio custody, which is never read or written by the callback.
private final class RuntimeCMixerDefaultOutputUnitHost: @unchecked Sendable {
    private struct Custody {
        var owners: [RuntimeCMixerDefaultOutputUnitHost] = []
        var checking = false
    }
    private static let unfinished = Mutex(Custody())
    private let renderCore: RuntimeCMixerRenderCore
    private let configuration: RuntimeCMixerCoreAudioHostConfiguration
    private let calls: RuntimeCMixerUnitCalls
    private var outputUnit: AudioUnit?
    private var lifecycle = RuntimeCMixerOutputHostLifecycle()
    private(set) var registration: RuntimeCMixerCallbackContext?
    private var generation: UInt64 = 0
    private var initialized = false
    private var borrowed = false
    private var registrationUsed = false
    private var requiresStop = false
    private var notification: RuntimeCMixerHostFailure?
    private var failedGeneration: UInt64?
    private(set) var retirementRequired = false
    var session: RuntimeLoopPlanningSession?

    init(configuration: RuntimeCMixerCoreAudioHostConfiguration, renderCore: RuntimeCMixerRenderCore,
         calls: RuntimeCMixerUnitCalls) {
        self.configuration = configuration
        self.renderCore = renderCore
        self.calls = calls
    }

    var isPrepared: Bool { outputUnit != nil && initialized && !retirementRequired }
    var isRunning: Bool { lifecycle.state == .running }
    var permitsMutation: Bool { !borrowed && !retirementRequired }
    var lastPrepareStatus: OSStatus? { lifecycle.lastPrepareStatus }
    var lastInitializeStatus: OSStatus? { lifecycle.lastInitializeStatus }
    var lastStartStatus: OSStatus? { lifecycle.lastStartStatus }
    var lastStopStatus: OSStatus? { lifecycle.lastStopStatus }
    var lastErrorStatus: OSStatus? { lifecycle.lastErrorStatus }

    private func fail(_ reason: RuntimeCMixerHostFailure.Reason, _ status: OSStatus) {
        lifecycle.recordError(status)
        guard failedGeneration != generation else { return }
        failedGeneration = generation
        notification = .init(registration: generation, reason: reason, status: status,
                             lastPublishedNativeFrame: renderCore.realtimeCurrentFrame)
    }

    func consumeFailure() -> RuntimeCMixerHostFailure? {
        if registration?.overlapped == true { fail(.overlap, kAudioUnitErr_CannotDoInCurrentContext) }
        defer { notification = nil }
        return notification
    }

    private func beginRegistration() -> Bool {
        guard permitsMutation, registration?.drained != false, generation < .max else { return false }
        generation += 1
        notification = nil
        return true
    }

    private func install(on unit: AudioUnit) -> OSStatus {
        let next = RuntimeCMixerCallbackContext(generation: generation, core: renderCore)
        var callback = AURenderCallbackStruct(inputProc: runtimeCMixerDefaultOutputUnitRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(next).toOpaque())
        renderCore.recordAudioUnitLifecycleCallIfCallbackActive()
        let status = calls.install(unit, &callback)
        if status == noErr {
            registration = next
            registrationUsed = false
        }
        return status
    }

    @discardableResult
    func prepare() -> OSStatus {
        if isPrepared { return noErr }
        guard beginRegistration(), Self.finishAbandonedUnits() else { return kAudioUnitErr_CannotDoInCurrentContext }
        var unit: AudioUnit?
        renderCore.recordAudioUnitLifecycleCallIfCallbackActive()
        let created = calls.create(&unit)
        guard created == noErr, let unit else {
            let status = created == noErr ? kAudio_ParamError : created
            lifecycle.prepare(status: status)
            return status
        }
        outputUnit = unit
        var format = configuration.streamDescription
        renderCore.recordAudioUnitLifecycleCallIfCallbackActive()
        let formatStatus = calls.setFormat(unit, &format)
        let registrationStatus = formatStatus == noErr ? install(on: unit) : formatStatus
        if registrationStatus == noErr { renderCore.recordAudioUnitLifecycleCallIfCallbackActive() }
        let status = registrationStatus == noErr ? calls.initialize(unit) : registrationStatus
        lifecycle.prepare(status: status, initializeStatus: registrationStatus == noErr ? status : nil)
        initialized = status == noErr
        if status != noErr { _ = reset() }
        return status
    }

    func prepareCallbackCapacity() -> Int? {
        guard permitsMutation, prepare() == noErr, let unit = outputUnit else { return nil }
        return calls.capacity(unit)
    }

    @discardableResult
    func start() -> OSStatus {
        guard !retirementRequired else { return kAudioUnitErr_CannotDoInCurrentContext }
        if isRunning { return noErr }
        let prepared = prepare()
        guard prepared == noErr, let unit = outputUnit else {
            fail(.start, prepared)
            return prepared
        }
        if registrationUsed {
            let installed = beginRegistration() ? install(on: unit) : kAudioUnitErr_CannotDoInCurrentContext
            guard installed == noErr else {
                fail(.start, installed)
                _ = reset()
                return installed
            }
        }
        registrationUsed = true
        borrowed = true
        renderCore.beginHostRendering()
        // A failed Start can already have delivered a callback. Require the
        // same Stop barrier even if the OS reports that Start failed.
        requiresStop = true
        renderCore.recordAudioUnitLifecycleCallIfCallbackActive()
        registration?.open()
        let status = calls.start(unit)
        lifecycle.start(status: status)
        if status != noErr {
            fail(.start, status)
            _ = reset()
        }
        return status
    }

    @discardableResult
    func stop() -> OSStatus {
        guard !retirementRequired else { return kAudioUnitErr_CannotDoInCurrentContext }
        guard borrowed else { return noErr }
        let status = closeRegistration()
        if status == noErr { returnBorrow() }
        return status
    }

    func closeAdmission() { registration?.close() }

    private func closeRegistration() -> OSStatus {
        closeAdmission()
        var status = noErr
        if requiresStop, let outputUnit {
            renderCore.recordAudioUnitLifecycleCallIfCallbackActive()
            status = calls.stop(outputUnit)
            lifecycle.stop(status: status)
            requiresStop = status != noErr
        }
        guard status == noErr, registration?.drained != false else {
            let failure = status != noErr ? status : kAudioUnitErr_CannotDoInCurrentContext
            retirementRequired = true
            fail(.stop, failure)
            return failure
        }
        if registration?.overlapped == true { fail(.overlap, kAudioUnitErr_CannotDoInCurrentContext) }
        return noErr
    }

    private func returnBorrow() {
        if borrowed {
            renderCore.endHostRendering()
            borrowed = false
        }
    }

    /// At most one Stop and one disposal attempt. Failure preserves the closed
    /// registration, session and C state. Only a later control turn may retry.
    @discardableResult
    func reset() -> Bool {
        guard let unit = outputUnit else { return true }
        guard closeRegistration() == noErr else { return false }
        if initialized { renderCore.recordAudioUnitLifecycleCallIfCallbackActive() }
        let uninitialized = initialized ? calls.uninitialize(unit) : noErr
        if uninitialized == noErr {
            initialized = false
            renderCore.recordAudioUnitLifecycleCallIfCallbackActive()
        }
        let status = uninitialized == noErr ? calls.dispose(unit) : uninitialized
        guard status == noErr else {
            retirementRequired = true
            fail(.dispose, status)
            return false
        }
        returnBorrow()
        outputUnit = nil
        registration = nil
        lifecycle.reset()
        retirementRequired = false
        return true
    }

    func releaseOwner() {
        closeAdmission()
        session?.cancel()
        if !endLifetime() {
            Self.unfinished.withLock { $0.owners.append(self) }
        }
    }

    private func endLifetime() -> Bool {
        guard reset() else { return false }
        if let session {
            renderCore.stopAll()
            session.cancelAndWait()
            self.session = nil
        }
        return true
    }

    // Only abandoned failures live here. No new unit can be created until
    // they retire, so repeated failed Play attempts cannot accumulate owners.
    private static func finishAbandonedUnits() -> Bool {
        guard let batch = unfinished.withLock({ custody -> [RuntimeCMixerDefaultOutputUnitHost]? in
            guard !custody.checking else { return nil }
            custody.checking = true
            defer { custody.owners = [] }
            return custody.owners
        }) else { return false }
        // Device calls and the producer join must not run inside the mutex.
        let remaining = batch.filter { !$0.endLifetime() }
        return unfinished.withLock { custody in
            custody.owners.append(contentsOf: remaining)
            custody.checking = false
            return custody.owners.isEmpty
        }
    }
}

@MainActor
final class RuntimeCMixerAudioEngine: PlaybackAudioOutput, PlaybackAudioBackendProviding, PlaybackFollowPositionProviding, RuntimeAudioDiagnosticOutput, RuntimeCMixerAdapterEventConsuming, RuntimeCMixerAdmissionFailureConsuming, RuntimeCMixerUserLoopConsuming, RuntimeCMixerPlaybackHeadProviding {
    private let logger = Logger(subsystem: "com.syncomm.VoodooTrackerX", category: "Audio")
    private let backend: RuntimeAudioBackend
    private let format: AVAudioFormat
    private let coreAudioOutputHost: RuntimeCMixerDefaultOutputUnitHost
    private let renderCore: RuntimeCMixerRenderCore
    private let traceWriter: RuntimeCMixerTraceWriting
    private let runtimeMixerMetricsTraceWriter: RuntimeMixerMetricsTraceWriting
    private let runtimeSampleRateSelection: RuntimeCMixerSampleRateSelection?
    private let routeLabel: String?
    private let startsOutputHostOnDemand: Bool
    private var isPrepared = false
    private var runtimeOutputHostStartCount: UInt64 = 0
    private var audioGraphFormatChangeCount: UInt64 = 0
    private var audioOutputRouteChangeCount: UInt64 = 0
    private var lastAudioGraphFormatSignature: [String]?
    private var lastAudioGraphWasPrepared = false
    private var lastAudioOutputRouteSignature: [String]?
    private var lastAudioGraphDiagnostics: RuntimeCMixerAudioGraphDiagnostics?
    private var playbackFollowPublicationCount: UInt64 = 0
    private var playbackFollowPublicationSuppressedCount: UInt64 = 0
    private var playbackFollowConsumedCount: UInt64 = 0
    private var playbackFollowDroppedCount: UInt64 = 0
    private var playbackFollowUnresolvedPositionCount: UInt64 = 0
    private var playbackFollowLastPublishedPosition: PlaybackFollowPosition?
    private var playbackFollowLastConsumedPosition: PlaybackFollowPosition?
    private var playbackFollowLastResolverFailureReason: String?
    private var eventCounters = RuntimeCMixerEventCounters()
    private var adapterEventPlan = RuntimeCMixerAdapterEventPlan.unavailable()
    private var nativeLoopSession: RuntimeLoopPlanningSession? {
        get { coreAudioOutputHost.session }
        set { coreAudioOutputHost.session = newValue }
    }
    private var retiring = false
    private var consumedAdapterEventIDs = Set<Int>()
    private var consumedAdapterEventCategories = Set<String>()
    private var plannedRuntimeFrameOffset: Int?
    private var sampleTimePositionResolver: PlaybackSongSampleTimePositionResolver?
#if DEBUG
    private(set) var sampleTimePositionResolverBuildCountForTesting = 0
#endif
    private var adapterEventLoopRange: RuntimeCMixerAdapterEventLoopRange?
    private var adapterEventScheduleConfigured = false
    private var pendingTransition: RuntimeCMixerPendingTransition?

    init(
        backend: RuntimeAudioBackend = .cMixer,
        sampleRate: Double = MixerRenderConfig.defaultSampleRate,
        channelCount: Int = MixerRenderConfig.defaultChannelCount,
        outputPolicy: RuntimeCMixerOutputPolicy = .defaultPolicy,
        updatePolicy: RuntimeCMixerUpdatePolicy = .defaultPolicy,
        captureConfiguration: RuntimeCMixerCaptureConfiguration? = nil,
        callbackDiagnostics: RuntimeCMixerCallbackDiagnosticsConfiguration = .defaultConfiguration,
        songEndTailPolicy: RuntimeCMixerSongEndTailPolicy = .defaultPolicy,
        runtimeSampleRateSelection: RuntimeCMixerSampleRateSelection? = nil,
        routeLabel: String? = nil,
        startsOutputHostOnDemand: Bool = true,
        traceWriter: RuntimeCMixerTraceWriting = NoopRuntimeCMixerTraceWriter.shared,
        runtimeMixerMetricsTraceWriter: RuntimeMixerMetricsTraceWriting = NoopRuntimeMixerMetricsTraceWriter.shared,
        unitCalls: RuntimeCMixerUnitCalls = .init()
    ) {
        let resolvedBackend = backend.usesRuntimeCMixer ? backend : .cMixer
        self.backend = resolvedBackend
        self.startsOutputHostOnDemand = startsOutputHostOnDemand
        let config = MixerRenderConfig(sampleRate: sampleRate, channelCount: channelCount)
        renderCore = RuntimeCMixerRenderCore(
            config: config,
            outputPolicy: outputPolicy,
            updatePolicy: updatePolicy,
            captureConfiguration: captureConfiguration,
            callbackDiagnostics: callbackDiagnostics,
            songEndTailPolicy: songEndTailPolicy
        )
        self.traceWriter = traceWriter
        self.runtimeMixerMetricsTraceWriter = runtimeMixerMetricsTraceWriter
        self.runtimeSampleRateSelection = runtimeSampleRateSelection
        self.routeLabel = RuntimeCMixerDeviceIdentityRedactor.safeRouteLabel(routeLabel)
        format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: renderCore.config.sampleRate,
            channels: AVAudioChannelCount(renderCore.config.channelCount),
            interleaved: false
        )!
        coreAudioOutputHost = RuntimeCMixerDefaultOutputUnitHost(
            configuration: RuntimeCMixerCoreAudioHostConfiguration(
                sampleRate: renderCore.config.sampleRate,
                channelCount: renderCore.config.channelCount
            ),
            renderCore: renderCore, calls: unitCalls
        )
        logger.info(
            "Initialized CoreAudio C mixer runtime backend=\(self.backend.diagnosticName, privacy: .public) host_type=\(self.backend.runtimeOutputHostType, privacy: .public) sample_rate=\(self.renderCore.config.sampleRate, privacy: .public) channel_count=\(self.renderCore.config.channelCount, privacy: .public)"
        )
        recordRuntimeEvent(
            action: "backend_initialized",
            context: nil,
            targetScope: "none",
            snapshot: renderCore.snapshot(),
            succeeded: nil,
            reason: "runtime_c_mixer_initialized"
        )
    }

    deinit { coreAudioOutputHost.releaseOwner() }

    func consumeHostFailure() -> RuntimeCMixerHostFailure? { coreAudioOutputHost.consumeFailure() }

    func closeHostAdmission() { coreAudioOutputHost.closeAdmission() }

    var hostRetirementPending: Bool { retiring || coreAudioOutputHost.retirementRequired }

    /// A retry first disposes the *old* closed registration. Only then may
    /// its final diagnostics, C voices, native producer and PCM owners retire.
    func recoverHostBeforeTransport() -> Bool {
        guard !retiring else { return false }
        guard coreAudioOutputHost.retirementRequired else { return true }
        retiring = true
        defer { retiring = false }
        guard coreAudioOutputHost.reset() else { return false }
        isPrepared = false
        finishStop(context: nil, reason: "host_retirement")
        adapterEventPlan = .unavailable(sampleRate: format.sampleRate)
        sampleTimePositionResolver = nil
        return true
    }

    var runtimeAudioBackend: RuntimeAudioBackend {
        backend
    }

    var audioBufferSampleRate: Double {
        format.sampleRate
    }

    func renderForTesting(frameCount: Int) -> [Float] {
        let safeFrameCount = max(0, frameCount)
        var output = Array(repeating: Float(0), count: safeFrameCount * renderCore.config.channelCount)
        guard !retiring, coreAudioOutputHost.permitsMutation else { return output }
        output.withUnsafeMutableBufferPointer { buffer in
            _ = renderCore.render(into: buffer, frameCount: safeFrameCount)
        }
        drainAppliedRuntimeAdapterEvents()
        return output
    }

#if DEBUG
    func configureAdapterEventScheduleForTesting(
        _ events: [RuntimeCMixerAdapterEvent],
        runtimeFrameOffset: Int,
        plannedSongEndFrame: Int? = nil
    ) {
        guard !retiring, coreAudioOutputHost.permitsMutation else { return }
        _ = renderCore.configureAdapterEventSchedule(
            events,
            runtimeFrameOffset: runtimeFrameOffset,
            plannedSongEndFrame: plannedSongEndFrame
        )
    }

    func snapshotForTesting() -> RuntimeCMixerRenderSnapshot {
        renderCore.snapshot()
    }

    /// Records requested host lifecycle and live callback atomics without OS queries
    /// or a running render-lock holder. Lifecycle flags do not prove device progress.
    func hostProgressForTesting() -> [String: String] {
        var fields = renderCore.callbackProgressForTesting().mapValues { String($0) }
        fields["nativeLoopHostFaulted"] = coreAudioOutputHost.registration?.overlapped == true ? "1" : "0"
        fields["hostPrepared"] = String(coreAudioOutputHost.isPrepared)
        fields["hostRunning"] = String(coreAudioOutputHost.isRunning)
        fields["lastPrepareStatus"] = String(describing: coreAudioOutputHost.lastPrepareStatus)
        fields["lastInitializeStatus"] = String(describing: coreAudioOutputHost.lastInitializeStatus)
        fields["lastStartStatus"] = String(describing: coreAudioOutputHost.lastStartStatus)
        fields["lastStopStatus"] = String(describing: coreAudioOutputHost.lastStopStatus)
        fields["lastErrorStatus"] = String(describing: coreAudioOutputHost.lastErrorStatus)
        return fields
    }

    /// Quiesce for final Loop diagnostics. The test must subsequently Stop the engine.
    func quiescedSnapshotForTesting() -> RuntimeCMixerRenderSnapshot {
        coreAudioOutputHost.stop()
        return renderCore.snapshot()
    }
#endif

    var hasRuntimeAdapterEventPlan: Bool {
        nativeLoopSession != nil || adapterEventPlan.generated
    }

    var hasRuntimeUserLoop: Bool { nativeLoopSession != nil }

    func prepareRuntimeUserLoopCallbackCapacity() -> Int? {
        retiring ? nil : coreAudioOutputHost.prepareCallbackCapacity()
    }

    func configureRuntimeUserLoop(_ session: RuntimeLoopPlanningSession,
                                  preparation: RuntimeLoopPlanningSession.Preparation) -> Bool {
        guard !retiring, preparation.channel === session.channel, preparation.scope == session.scope,
              preparation.scope.sampleRateBits == format.sampleRate.bitPattern, !session.isCancelled else { return false }
        retiring = true
        defer { retiring = false }
        let previous = nativeLoopSession
        closeHostAdmission()
        previous?.cancel()
        guard coreAudioOutputHost.stop() == noErr else { return false }
        drainNativeLoopOccurrencesAfterHostStop(reason: "loop_session_replacement")
        renderCore.stopAll()
        previous?.cancelAndWait()
        nativeLoopSession = nil
        adapterEventPlan = .unavailable(sampleRate: format.sampleRate)
        sampleTimePositionResolver = nil
        clearConsumption()
        nativeLoopSession = session
        renderCore.configureNativeLoopDelivery(channel: session.channel, scope: session.scope,
            trackerChannelCount: preparation.trackerChannelCount, keepingAlive: session,
            recordsOccurrences: traceWriter.isEnabled || runtimeMixerMetricsTraceWriter.isEnabled)
        adapterEventScheduleConfigured = true
        prepareIfNeeded()
        return true
    }

    func consumeRuntimeUserLoopFailure() -> RuntimeUserLoopPlaybackFailure? {
        if let fault = renderCore.consumeNativeLoopPlanningFailure() {
            return .planning(fault, nativeLoopSession?.latestProductionFailure())
        }
        return nil
    }

    func runtimeUserLoopPosition() -> RuntimeLoopNativeFollowSnapshot? { renderCore.nativeLoopFollowPosition() }

    func consumeRuntimeSongContinuationCompletion() -> RuntimeLoopNativeSongCompletion? {
        renderCore.consumeRuntimeSongContinuationCompletion()
    }

    /// Reads the opt-in first successful C-host render stamp off audio.
    func firstHostOutputObservation() -> RuntimeCMixerFirstHostOutputObservation? {
        renderCore.firstHostOutputObservation()
    }

    var hasRuntimePlaybackHead: Bool {
        nativeLoopSession != nil || (adapterEventPlan.generated && adapterEventScheduleConfigured)
    }

    func runtimePlaybackHead() -> RuntimeCMixerPlaybackHead? {
        if nativeLoopSession != nil {
            // All native geometry/timing comes from one coherent publication.
            return renderCore.nativeLoopFollowPosition().map(nativePlaybackHead)
        }
        return normalPlaybackHead(at: renderCore.realtimeCurrentFrame)
    }

    func quiesceAndCaptureRuntimePlaybackHead() -> RuntimeCMixerPlaybackHeadCapture {
        guard hasRuntimePlaybackHead else { return .notRendered }
        guard !retiring else { return .unavailable("output_host_did_not_quiesce") }
        retiring = true
        defer { retiring = false }
        guard coreAudioOutputHost.stop() == noErr, !coreAudioOutputHost.isRunning else {
            return .unavailable("output_host_did_not_quiesce")
        }
        let captured = renderCore.quiescentPlaybackHead()
        let head: RuntimeCMixerPlaybackHead?
        if nativeLoopSession != nil {
            // The active metadata remains pinned until the subsequent C reset/join.
            head = captured.nativeFollow.map(nativePlaybackHead)
        } else { head = normalPlaybackHead(at: captured.frame) }
        if let head { return .captured(head) }
        return captured.frame == 0 ? .notRendered : .unavailable("native_head_unresolved_after_quiescence")
    }

    private func nativePlaybackHead(_ position: RuntimeLoopNativeFollowSnapshot) -> RuntimeCMixerPlaybackHead {
        .init(runtimeFrame: position.nativeFrame,
            follow: .init(position: position.source, tickInRow: position.tickInRow, source: .cMixerSampleTime,
                sampleTimeFrame: Int(clamping: position.nativeFrame),
                sampleTimeStatus: position.isTerminal ? "terminal" : "in_range", syntheticRow: position.syntheticRow),
            timing: .init(speed: position.effectiveSpeed, bpm: position.effectiveBPM),
            actualTickCount: position.actualTickCount)
    }

    private func normalPlaybackHead(at runtimeFrame: UInt64) -> RuntimeCMixerPlaybackHead? {
        guard adapterEventPlan.generated, adapterEventScheduleConfigured,
              let offset = plannedRuntimeFrameOffset,
              let frame = plannedFrame(runtimeFrame: runtimeFrame, runtimeFrameOffset: offset),
              let position = sampleTimePositionResolver?.position(atFrame: frame) else { return nil }
        return .init(runtimeFrame: runtimeFrame,
            follow: .init(position: position.source, tickInRow: position.tickInRow, source: .cMixerSampleTime,
                sampleTimeFrame: position.frame, sampleTimeStatus: position.status, syntheticRow: position.syntheticRow),
            timing: .init(speed: position.effectiveSpeed, bpm: position.effectiveBPM),
            actualTickCount: position.actualTickCount)
    }

    /// Consumes only the notification; the render core remains silent until stopped and reset.
    func consumeRuntimeAdmissionFailure() -> RuntimeCMixerAdmissionFault? {
        renderCore.consumeAdmissionFault()
    }

    /// Closes the callback race before the existing transport reset can retire the generation.
    func quiesceOutputAndConsumeAdmissionFailure() -> RuntimeCMixerAdmissionFault? {
        guard !retiring else { return nil }
        retiring = true
        defer { retiring = false }
        guard coreAudioOutputHost.stop() == noErr else { return nil }
        return renderCore.consumeAdmissionFault()
    }

    func playbackFollowPosition(timerPosition: PlaybackPosition, timerTickInRow: Int) -> PlaybackFollowPosition? {
        if hasRuntimePlaybackHead { return runtimePlaybackHead()?.follow }
        guard adapterEventPlan.generated,
             let cMixerPosition = resolvedSampleTimePosition(
                 context: traceContext(position: timerPosition, tickInRow: timerTickInRow),
                 currentFrame: renderCore.realtimeCurrentFrame
             ) else {
            return nil
        }
        return PlaybackFollowPosition(
            position: cMixerPosition.source,
            tickInRow: cMixerPosition.tickInRow,
            source: .cMixerSampleTime,
            sampleTimeFrame: cMixerPosition.frame,
            sampleTimeStatus: cMixerPosition.status,
            syntheticRow: cMixerPosition.syntheticRow
        )
    }

    func configureRuntimeAdapterEventPlan(_ plan: RuntimeCMixerAdapterEventPlan, generationMS: Double?, timingSession _: PlaybackTimingTraceSession?) {
        guard !retiring, coreAudioOutputHost.permitsMutation else { return }
        adapterEventPlan = plan
        sampleTimePositionResolver = plan.plan.map(PlaybackSongSampleTimePositionResolver.init(plan:))
#if DEBUG
        if plan.plan != nil { sampleTimePositionResolverBuildCountForTesting += 1 }
#endif
        adapterEventLoopRange = nil
        resetRuntimeAdapterEventConsumption()
        recordRuntimeEvent(
            action: "adapter_plan_configured",
            context: nil,
            targetScope: "none",
            snapshot: renderCore.snapshot(),
            succeeded: plan.generated,
            runtimeEventSource: plan.generated ? RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue : RuntimeCMixerAdapterEventSource.playbackEngineSimple.rawValue,
            adapterPlanGenerationMS: generationMS,
            reason: plan.generated ? "runtime_c_mixer_adapter_plan_generated" : "runtime_c_mixer_adapter_plan_unavailable"
        )
    }

    func resetRuntimeAdapterEventConsumption() {
        guard !retiring, coreAudioOutputHost.permitsMutation else { return }
        clearConsumption()
    }

    private func clearConsumption() {
        consumedAdapterEventIDs.removeAll()
        consumedAdapterEventCategories.removeAll()
        eventCounters.consumedPlannedEventCount = 0
        eventCounters.skippedUnmatchedPlannedEventCount = 0
        eventCounters.fallbackToSimpleRuntimeEventCount = 0
        plannedRuntimeFrameOffset = nil
        // The plan is immutable. Transport resets must keep its already sorted
        // timeline; rebuilding it here makes every Stop scale with song length.
        adapterEventLoopRange = nil
        adapterEventScheduleConfigured = false
        pendingTransition = nil
        playbackFollowPublicationCount = 0
        playbackFollowPublicationSuppressedCount = 0
        playbackFollowConsumedCount = 0
        playbackFollowDroppedCount = 0
        playbackFollowUnresolvedPositionCount = 0
        playbackFollowLastPublishedPosition = nil
        playbackFollowLastConsumedPosition = nil
        playbackFollowLastResolverFailureReason = nil
        renderCore.clearAdapterEventSchedule()
    }

    func consumeRuntimeAdapterEvents(
        context: AudioRuntimeTraceContext?,
        patternLoopRange: PlaybackPatternLoopRange?,
        timingSession: PlaybackTimingTraceSession?
    ) {
        guard !retiring, !coreAudioOutputHost.retirementRequired else { return }
        if let session = nativeLoopSession {
            // Refill and admission have no MainActor dependency. Main only starts
            // the established output host after both initial slots are prepared.
            let core = renderCore
            session.startProduction(nativeFrame: { [weak core] in core?.realtimeCurrentFrame },
                nativeQuantum: { [weak core] in core?.nativeLoopObservedCallbackFrames })
            if startsOutputHostOnDemand, !startEngineIfNeeded() {
                session.cancel()
            }
            return
        }
        let consumptionStart = timingSession?.beginPhase()
        drainAppliedRuntimeAdapterEvents()
        guard adapterEventPlan.generated else {
            eventCounters.fallbackToSimpleRuntimeEventCount &+= 1
            recordRuntimeEvent(
                action: "adapter_plan_unavailable",
                context: context,
                targetScope: "none",
                snapshot: renderCore.snapshot(),
                succeeded: nil,
                runtimeEventSource: RuntimeCMixerAdapterEventSource.playbackEngineSimple.rawValue,
                runtimeEventFallbackReason: "adapter_plan_unavailable",
                reason: "runtime_c_mixer_adapter_plan_unavailable"
            )
            timingSession?.recordPhase(
                "runtime_adapter_event_consumption_schedule_setup",
                startedAt: consumptionStart,
                fields: [
                    PlaybackTimingTraceField("plan_generated", false),
                    PlaybackTimingTraceField("schedule_configured", adapterEventScheduleConfigured),
                ]
            )
            return
        }

        configureAdapterEventScheduleIfNeeded(
            context: context,
            patternLoopRange: patternLoopRange,
            timingSession: timingSession
        )
        timingSession?.recordPhase(
            "runtime_adapter_event_consumption_schedule_setup",
            startedAt: consumptionStart,
            fields: [
                PlaybackTimingTraceField("plan_generated", true),
                PlaybackTimingTraceField("schedule_configured", adapterEventScheduleConfigured),
                PlaybackTimingTraceField("planned_event_count", adapterEventPlan.plannedEventCount),
                PlaybackTimingTraceField("pattern_loop_requested", patternLoopRange != nil),
                PlaybackTimingTraceField("pattern_loop_configured", adapterEventLoopRange != nil),
            ]
        )
    }

    private func configureAdapterEventScheduleIfNeeded(
        context: AudioRuntimeTraceContext?,
        patternLoopRange: PlaybackPatternLoopRange?,
        timingSession: PlaybackTimingTraceSession?
    ) {
        guard !adapterEventScheduleConfigured, coreAudioOutputHost.permitsMutation else {
            return
        }
        let snapshot = renderCore.snapshot()
        guard let offset = resolvedPlannedRuntimeFrameOffset(context: context, snapshot: snapshot) else {
            return
        }
        let resolvedLoopRange = patternLoopRange.flatMap { adapterEventPlan.adapterEventLoopRange(for: $0) }
        let scheduleStorage = resolvedLoopRange?.eventStorage ?? adapterEventPlan.eventStorage
        let plannedSongEndFrame = resolvedLoopRange == nil ? adapterEventPlan.plannedSongEndFrame : nil
        let scheduleStart = timingSession?.beginPhase()
        let result = renderCore.configureAdapterEventSchedule(
            scheduleStorage,
            runtimeFrameOffset: offset,
            plannedSongEndFrame: plannedSongEndFrame,
            loopRange: resolvedLoopRange,
            measurePreparation: timingSession != nil
        )
        adapterEventLoopRange = resolvedLoopRange
        if let conversionMS = result.conversionMS, let orderingMS = result.orderingMS, let installMS = result.installMS {
            timingSession?.recordMeasuredPhase("runtime_adapter_queue_descriptor_conversion", elapsedMS: conversionMS)
            timingSession?.recordMeasuredPhase("runtime_adapter_queue_descriptor_ordering", elapsedMS: orderingMS)
            timingSession?.recordMeasuredPhase("runtime_adapter_queue_descriptor_install", elapsedMS: installMS)
        }
        timingSession?.recordPhase(
            "runtime_adapter_event_schedule_configure",
            startedAt: scheduleStart,
            fields: [
                PlaybackTimingTraceField("queued_event_count", result.queuedEventCount),
                PlaybackTimingTraceField("skipped_negative_runtime_frame_count", result.skippedNegativeRuntimeFrameCount),
                PlaybackTimingTraceField("skipped_overflow_count", result.skippedOverflowCount),
                PlaybackTimingTraceField("queue_descriptor_stride", result.descriptorStride),
                PlaybackTimingTraceField("queue_descriptor_sort_count", result.descriptorSortCount),
                PlaybackTimingTraceField("queue_plan_storage_shared", result.planStorageShared),
                PlaybackTimingTraceField("full_queued_event_copy_count", result.fullQueuedEventCopyCount),
                PlaybackTimingTraceField("full_event_queue_sort_count", result.fullEventSortCount),
                PlaybackTimingTraceField("pattern_loop_configured", resolvedLoopRange != nil),
                PlaybackTimingTraceField("pattern_loop_order", resolvedLoopRange?.playbackRange.orderIndex ?? -1),
                PlaybackTimingTraceField("pattern_loop_pattern", resolvedLoopRange?.playbackRange.patternIndex ?? -1),
                PlaybackTimingTraceField("pattern_loop_frame_count", resolvedLoopRange?.frameCount ?? 0),
            ]
        )
        adapterEventScheduleConfigured = true
        if startsOutputHostOnDemand {
            let wasPrepared = isPrepared
            let prepareStart = timingSession?.beginPhase()
            prepareIfNeeded()
            timingSession?.recordPhase(
                "coreaudio_output_prepare",
                startedAt: prepareStart,
                fields: [
                    PlaybackTimingTraceField("was_prepared_before", wasPrepared),
                    PlaybackTimingTraceField("is_prepared_after", isPrepared),
                ]
            )
            let wasRunning = coreAudioOutputHost.isRunning
            let startEngineStart = timingSession?.beginPhase()
            let started = startEngineIfNeeded()
            timingSession?.recordPhase(
                "coreaudio_output_start",
                startedAt: startEngineStart,
                fields: [
                    PlaybackTimingTraceField("was_running_before", wasRunning),
                    PlaybackTimingTraceField("is_running_after", coreAudioOutputHost.isRunning),
                    PlaybackTimingTraceField("start_succeeded", started),
                ]
            )
        }
        recordRuntimeEvent(
            action: "adapter_event_schedule_configured",
            context: context,
            targetScope: "none",
            snapshot: renderCore.snapshot(),
            succeeded: true,
            runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
            reason: "runtime_c_mixer_adapter_event_schedule_configured queued=\(result.queuedEventCount) skipped_before_runtime_start=\(result.skippedNegativeRuntimeFrameCount) skipped_overflow=\(result.skippedOverflowCount)"
        )
    }

    private func transitionTimingTraceFields(
        context: AudioRuntimeTraceContext?,
        snapshot: RuntimeCMixerRenderSnapshot
    ) -> RuntimeCMixerEventTimingTraceFields? {
        transitionTimingTraceFields(
            context: context,
            currentFrame: snapshot.currentFrame,
            callbackEndFrame: snapshot.callbackEndFrame
        )
    }

    private func transitionTimingTraceFields(
        context: AudioRuntimeTraceContext?,
        currentFrame: UInt64,
        callbackEndFrame: UInt64? = nil
    ) -> RuntimeCMixerEventTimingTraceFields? {
        guard let context,
              let plannedRowStartFrame = adapterEventPlan.plannedRowStartFrame(matching: context) else {
            return nil
        }
        let offset = resolvedPlannedRuntimeFrameOffset(context: context, currentFrame: currentFrame)
        let plannedRuntimeFrame = offset.flatMap { safeAdding(plannedRowStartFrame, $0) }
        let frameDelta = plannedRuntimeFrame.flatMap { delta(runtimeFrame: currentFrame, plannedFrame: $0) }
        return RuntimeCMixerEventTimingTraceFields(
            runtimeEventCategory: "row_transition",
            plannedEventID: nil,
            plannedSourceOrderIndex: context.orderIndex,
            plannedSourcePatternIndex: context.patternIndex,
            plannedSourceRowIndex: context.rowIndex,
            plannedSourceTickInRow: context.tickInRow,
            plannedSourceChannelIndex: context.channelIndex,
            plannedEventFrame: plannedRowStartFrame,
            plannedRuntimeFrame: plannedRuntimeFrame,
            plannedRuntimeFrameOffset: offset,
            runtimeApplicationFrame: currentFrame,
            eventFrameDelta: frameDelta,
            eventApplicationTiming: eventApplicationTiming(
                plannedRuntimeFrame: plannedRuntimeFrame,
                runtimeApplicationFrame: currentFrame,
                context: context,
                callbackEndFrame: callbackEndFrame
            ),
            eventAppliedFrame: currentFrame,
            inCallbackOffset: nil,
            plannedVsAppliedDelta: frameDelta,
            sameFrameBurstSize: nil,
            sameFrameBurst: nil,
            adapterActiveEventIndex: nil,
            adapterCurrentEventIndexBefore: nil,
            adapterCurrentEventIndexAfter: nil,
            adapterChannelAssociationRetained: nil,
            adapterSustainedVoiceUpdate: nil,
            callbackIndex: nil,
            callbackRequestedFrameCount: nil,
            callbackStartFrame: nil,
            callbackEndFrame: nil
        )
    }

    private func sampleTimePositionTraceFields(
        context: AudioRuntimeTraceContext?,
        snapshot: RuntimeCMixerRenderSnapshot,
        isRowTransition: Bool
    ) -> RuntimeCMixerSampleTimePositionTraceFields {
        sampleTimePositionTraceFields(
            context: context,
            currentFrame: snapshot.currentFrame,
            sampleRate: snapshot.sampleRate,
            isRowTransition: isRowTransition
        )
    }

    private func sampleTimePositionTraceFields(
        context: AudioRuntimeTraceContext?,
        currentFrame: UInt64,
        sampleRate: Double,
        isRowTransition: Bool
    ) -> RuntimeCMixerSampleTimePositionTraceFields {
        let playbackSeconds = sampleRate > 0
            ? Double(currentFrame) / sampleRate
            : nil
        let offset = plannedRuntimeFrameOffset ?? resolvedPlannedRuntimeFrameOffset(
            context: context,
            currentFrame: currentFrame
        )
        let cMixerSampleTimeFrame = offset.flatMap { plannedFrame(runtimeFrame: currentFrame, runtimeFrameOffset: $0) }
        let cMixerPosition = cMixerSampleTimeFrame.flatMap { sampleTimePositionResolver?.position(atFrame: $0) }
        let playbackEnginePlannedFrame = adapterEventPlan.plannedFrame(matching: context)
        let playbackEngineRuntimeFrame = playbackEnginePlannedFrame.flatMap { plannedFrame in
            offset.flatMap { safeAdding(plannedFrame, $0) }
        }
        let frameDelta = playbackEngineRuntimeFrame.flatMap { plannedFrame in
            delta(runtimeFrame: currentFrame, plannedFrame: plannedFrame)
        }
        let mismatch = positionMismatch(context: context, cMixerPosition: cMixerPosition)
        return RuntimeCMixerSampleTimePositionTraceFields(
            cMixerRenderedFrames: currentFrame,
            cMixerPlaybackSeconds: playbackSeconds,
            cMixerSampleTimeFrame: cMixerSampleTimeFrame,
            cMixerSampleTimePositionStatus: cMixerPosition?.status,
            cMixerSampleTimeOrderIndex: cMixerPosition?.source.orderIndex,
            cMixerSampleTimePatternIndex: cMixerPosition?.source.patternIndex,
            cMixerSampleTimeRowIndex: cMixerPosition?.source.rowIndex,
            cMixerSampleTimeTickInRow: cMixerPosition?.tickInRow,
            cMixerSampleTimeSyntheticRow: cMixerPosition?.syntheticRow,
            playbackEngineOrderIndex: context?.orderIndex,
            playbackEnginePatternIndex: context?.patternIndex,
            playbackEngineRowIndex: context?.rowIndex,
            playbackEngineTickInRow: context?.tickInRow,
            playbackEngineToCMixerFrameDelta: frameDelta,
            playbackEngineToCMixerPositionMismatch: mismatch,
            rowTransitionDeltaCategory: isRowTransition
                ? rowTransitionDeltaCategory(delta: frameDelta, context: context, cMixerPosition: cMixerPosition, sampleRate: sampleRate)
                : nil
        )
    }

    private func resolvedSampleTimePosition(
        context: AudioRuntimeTraceContext?,
        snapshot: RuntimeCMixerRenderSnapshot
    ) -> PlaybackSongSampleTimePosition? {
        let offset = plannedRuntimeFrameOffset ?? resolvedPlannedRuntimeFrameOffset(context: context, snapshot: snapshot)
        let frame = offset.flatMap { plannedFrame(runtimeFrame: snapshot.currentFrame, runtimeFrameOffset: $0) }
        return frame.flatMap { sampleTimePositionResolver?.position(atFrame: $0) }
    }

    private func resolvedSampleTimePosition(
        context: AudioRuntimeTraceContext?,
        currentFrame: UInt64
    ) -> PlaybackSongSampleTimePosition? {
        let offset = plannedRuntimeFrameOffset ?? resolvedPlannedRuntimeFrameOffset(
            context: context,
            currentFrame: currentFrame
        )
        let frame = offset.flatMap { plannedFrame(runtimeFrame: currentFrame, runtimeFrameOffset: $0) }
        return frame.flatMap { sampleTimePositionResolver?.position(atFrame: $0) }
    }

    private func plannedFrame(runtimeFrame: UInt64, runtimeFrameOffset: Int) -> Int? {
        guard let frame = intFrame(runtimeFrame) else {
            return nil
        }
        let (value, overflow) = frame.subtractingReportingOverflow(runtimeFrameOffset)
        guard !overflow else {
            return nil
        }
        return loopWrappedPlannedFrame(value)
    }

    private func plannedFrame(for publishedPosition: PlaybackFollowPosition) -> Int? {
        if let sampleTimeFrame = publishedPosition.sampleTimeFrame {
            return sampleTimeFrame
        }
        return adapterEventPlan.plannedFrame(matching: traceContext(
            position: publishedPosition.position,
            tickInRow: publishedPosition.tickInRow
        ))
    }

    private func plannedPosition(for publishedPosition: PlaybackFollowPosition) -> PlaybackSongSampleTimePosition? {
        plannedFrame(for: publishedPosition).flatMap { sampleTimePositionResolver?.position(atFrame: $0) }
    }

    private func plannedPosition(for context: AudioRuntimeTraceContext) -> PlaybackSongSampleTimePosition? {
        adapterEventPlan.plannedFrame(matching: context).flatMap { sampleTimePositionResolver?.position(atFrame: $0) }
    }

    private func loopWrappedPlannedFrame(_ plannedFrame: Int) -> Int {
        guard let adapterEventLoopRange,
              adapterEventLoopRange.frameCount > 0,
              plannedFrame >= adapterEventLoopRange.plannedEndFrame else {
            return plannedFrame
        }
        let offset = (plannedFrame - adapterEventLoopRange.plannedStartFrame) % adapterEventLoopRange.frameCount
        return adapterEventLoopRange.plannedStartFrame + offset
    }

    private func followFreezeDetected(sampleTimePosition: RuntimeCMixerSampleTimePositionTraceFields) -> Bool {
        guard let cMixerSyntheticRow = sampleTimePosition.cMixerSampleTimeSyntheticRow,
              let lastConsumedPosition = playbackFollowLastConsumedPosition,
              let lastConsumedPlannedPosition = plannedPosition(for: lastConsumedPosition) else {
            return false
        }
        return cMixerSyntheticRow - lastConsumedPlannedPosition.syntheticRow > 1
    }

    private func positionMismatch(
        context: AudioRuntimeTraceContext?,
        cMixerPosition: PlaybackSongSampleTimePosition?
    ) -> Bool? {
        guard let context,
              let cMixerPosition,
              let orderIndex = context.orderIndex,
              let patternIndex = context.patternIndex,
              let rowIndex = context.rowIndex else {
            return nil
        }
        let tickInRow = context.tickInRow ?? 0
        return cMixerPosition.source.orderIndex != orderIndex ||
            cMixerPosition.source.patternIndex != patternIndex ||
            cMixerPosition.source.rowIndex != rowIndex ||
            cMixerPosition.tickInRow != tickInRow
    }

    private func rowTransitionDeltaCategory(
        delta: Int?,
        context: AudioRuntimeTraceContext?,
        cMixerPosition: PlaybackSongSampleTimePosition?,
        sampleRate: Double
    ) -> String? {
        guard let delta else {
            return nil
        }
        let magnitude = abs(delta)
        if magnitude == 0 {
            return "exact"
        }
        if magnitude <= 1 {
            return "within_one_frame"
        }
        if let context,
           let cMixerPosition {
            if cMixerPosition.source.orderIndex != context.orderIndex ||
                cMixerPosition.source.patternIndex != context.patternIndex ||
                cMixerPosition.source.rowIndex != context.rowIndex {
                return "different_row_or_order"
            }
            if cMixerPosition.tickInRow != (context.tickInRow ?? 0) {
                return "same_row_different_tick"
            }
        }
        let tickFrames: Int?
        if let cMixerPosition {
            tickFrames = max(1, cMixerPosition.rowDurationFrames / max(1, cMixerPosition.actualTickCount))
        } else {
            let bpm = context?.bpm ?? PlaybackTiming.xmDefault.bpm
            tickFrames = sampleRate.isFinite && sampleRate > 0
                ? Int((sampleRate * 2.5 / Double(max(1, bpm))).rounded(.up))
                : nil
        }
        if let tickFrames,
           magnitude < max(1, tickFrames) {
            return "within_tick"
        }
        return "different_row_or_order"
    }

    private func resolvedPlannedRuntimeFrameOffset(
        context: AudioRuntimeTraceContext?,
        snapshot: RuntimeCMixerRenderSnapshot
    ) -> Int? {
        resolvedPlannedRuntimeFrameOffset(context: context, currentFrame: snapshot.currentFrame)
    }

    private func resolvedPlannedRuntimeFrameOffset(
        context: AudioRuntimeTraceContext?,
        currentFrame: UInt64
    ) -> Int? {
        if let plannedRuntimeFrameOffset {
            return plannedRuntimeFrameOffset
        }
        guard currentFrame <= UInt64(Int.max),
              let plannedRowStartFrame = adapterEventPlan.plannedRowStartFrame(matching: context) else {
            return nil
        }
        let offset = Int(currentFrame) - plannedRowStartFrame
        plannedRuntimeFrameOffset = offset
        return offset
    }

    private func eventApplicationTiming(
        plannedRuntimeFrame: Int?,
        runtimeApplicationFrame: UInt64,
        context: AudioRuntimeTraceContext?,
        snapshot: RuntimeCMixerRenderSnapshot
    ) -> String {
        eventApplicationTiming(
            plannedRuntimeFrame: plannedRuntimeFrame,
            runtimeApplicationFrame: runtimeApplicationFrame,
            context: context,
            callbackEndFrame: snapshot.callbackEndFrame
        )
    }

    private func eventApplicationTiming(
        plannedRuntimeFrame: Int?,
        runtimeApplicationFrame: UInt64,
        context: AudioRuntimeTraceContext?,
        callbackEndFrame: UInt64?
    ) -> String {
        if let plannedRuntimeFrame,
           let applicationFrame = intFrame(runtimeApplicationFrame),
           applicationFrame == plannedRuntimeFrame {
            return "exact_frame"
        }
        if callbackEndFrame == runtimeApplicationFrame {
            return "callback_start"
        }
        if context?.tickInRow == 0 {
            return "row_boundary"
        }
        if context?.tickInRow != nil {
            return "tick_boundary"
        }
        return "unknown"
    }

    private func diagnosticCategory(for event: RuntimeCMixerAdapterEvent) -> String {
        if event.categories.contains("key_off") {
            return "key_off_fadeout"
        }
        if event.categories.contains("gxx_global_volume_update") {
            return "gxx_global_volume"
        }
        if event.categories.contains("hxy_global_volume_update") {
            return "hxy_global_volume"
        }
        if event.categories.contains("global_volume_update") {
            return "global_volume"
        }
        if event.categories.contains("lxx_set_envelope_position") {
            return "lxx_set_envelope_position"
        }
        if event.categories.contains("note_cut") ||
            event.categories.contains("note_delay") ||
            event.categories.contains("retrigger") {
            return "ecx_edx_e9x"
        }
        switch event.action {
        case .noteTrigger:
            return "note_trigger"
        case .gainPanUpdate:
            return "gain_pan_update"
        case .stepUpdate:
            return "step_pitch_update"
        case .playbackStateChange:
            return "carried_playback_state"
        case .envelopeSemanticUpdate:
            return "xm_envelope_semantic_tick"
        case .channelSemanticUpdate:
            return "xm_channel_semantic_tick"
        case .sourceStop:
            return "empty_route_source_stop"
        case .audibleTargetUpdate:
            return "xm_audible_output_target"
        case .envelopePositionUpdate:
            return "lxx_set_envelope_position"
        case .noteCut:
            return "ecx_edx_e9x"
        }
    }

    private func safeAdding(_ lhs: Int, _ rhs: Int) -> Int? {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? nil : value
    }

    private func delta(runtimeFrame: UInt64, plannedFrame: Int) -> Int? {
        guard let applicationFrame = intFrame(runtimeFrame) else {
            return nil
        }
        let (value, overflow) = applicationFrame.subtractingReportingOverflow(plannedFrame)
        return overflow ? nil : value
    }

    private func intFrame(_ frame: UInt64) -> Int? {
        guard frame <= UInt64(Int.max) else {
            return nil
        }
        return Int(frame)
    }

    private func seconds(frame: Int?, sampleRate: Double) -> Double? {
        guard let frame,
              sampleRate.isFinite,
              sampleRate > 0 else {
            return nil
        }
        return Double(frame) / sampleRate
    }

    private func seconds(frame: UInt64?, sampleRate: Double) -> Double? {
        guard let frame,
              sampleRate.isFinite,
              sampleRate > 0 else {
            return nil
        }
        return Double(frame) / sampleRate
    }

    private func audioGraphDiagnostics(snapshot: RuntimeCMixerRenderSnapshot) -> RuntimeCMixerAudioGraphDiagnostics {
        let outputDevice = RuntimeCMixerAudioOutputDeviceDiagnostics.currentDefaultOutputDevice()
        return RuntimeCMixerAudioGraphDiagnostics(
            snapshot: snapshot,
            routeLabel: routeLabel,
            outputDevice: outputDevice,
            outputHostRunning: coreAudioOutputHost.isRunning
        )
    }

    private func updateAudioGraphChangeCounters(_ graph: RuntimeCMixerAudioGraphDiagnostics) -> RuntimeCMixerAudioGraphChanges {
        let formatChanged: Bool
        if lastAudioGraphWasPrepared,
           graph.outputHostRunning,
           let lastAudioGraphFormatSignature {
            formatChanged = lastAudioGraphFormatSignature != graph.formatSignature
        } else {
            formatChanged = false
        }
        if formatChanged {
            audioGraphFormatChangeCount &+= 1
        }
        lastAudioGraphFormatSignature = graph.formatSignature
        lastAudioGraphWasPrepared = graph.outputHostRunning

        let routeChanged: Bool
        if let lastAudioOutputRouteSignature {
            routeChanged = lastAudioOutputRouteSignature != graph.routeSignature
        } else {
            routeChanged = false
        }
        if routeChanged {
            audioOutputRouteChangeCount &+= 1
        }
        lastAudioOutputRouteSignature = graph.routeSignature
        let previousGraph = lastAudioGraphDiagnostics
        let changes = RuntimeCMixerAudioGraphChanges(
            formatChanged: formatChanged,
            routeChanged: routeChanged,
            outputDeviceChanged: previousGraph.map {
                $0.outputDeviceIdentitySignature != graph.outputDeviceIdentitySignature
            } ?? false,
            outputSampleRateChanged: previousGraph.map {
                Self.sampleRateChanged($0.hardwareNominalSampleRate, graph.hardwareNominalSampleRate)
            } ?? false,
            outputChannelCountChanged: previousGraph.map {
                $0.cMixerRenderChannelCount != graph.cMixerRenderChannelCount
            } ?? false,
            hardwareIOBufferDurationChanged: previousGraph.map {
                Self.doubleChanged($0.hardwareIOBufferDuration, graph.hardwareIOBufferDuration)
            } ?? false
        )
        lastAudioGraphDiagnostics = graph
        return changes
    }

    private static func sampleRateChanged(_ lhs: Double?, _ rhs: Double?) -> Bool {
        guard let lhs,
              let rhs else {
            return lhs != nil || rhs != nil
        }
        return !RuntimeCMixerFormatDiagnostics.sampleRatesMatch(lhs, rhs)
    }

    private static func doubleChanged(_ lhs: Double?, _ rhs: Double?) -> Bool {
        guard let lhs,
              let rhs else {
            return lhs != nil || rhs != nil
        }
        return lhs.isFinite && rhs.isFinite ? abs(lhs - rhs) > 0.000_001 : lhs != rhs
    }

    /// Reads fixed native capsules only after host stop, before Core reset destroys
    /// their ring. This never changes the legacy raw-unique-ID counter or source IDs.
    private func drainNativeLoopOccurrencesAfterHostStop(reason: String) {
        guard let session = nativeLoopSession, coreAudioOutputHost.permitsMutation,
              traceWriter.isEnabled || runtimeMixerMetricsTraceWriter.isEnabled else { return }
        let finite = session.scope.transportKind == .finiteSong
        let drained = renderCore.drainNativeLoopOccurrences()
        guard drained.attempts > 0 || drained.drops > 0 || !drained.events.isEmpty else { return }
        if traceWriter.isEnabled {
            for occurrence in drained.events {
                let delta = occurrence.appliedFrame >= occurrence.plannedFrame
                    ? Int(clamping: occurrence.appliedFrame - occurrence.plannedFrame)
                    : -Int(clamping: occurrence.plannedFrame - occurrence.appliedFrame)
                traceWriter.record(.init(schemaVersion: finite ? 2 : 1,
                    runtimeAction: finite ? "ordinary_native_occurrence" : "user_loop_native_occurrence",
                    runtimeAudioBackend: runtimeAudioBackend.diagnosticName,
                    runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                    runtimeEventCategory: finite ? "ordinary_native_occurrence" : "user_loop_native_occurrence",
                    plannedEventID: occurrence.eventID, nativeTransportKind: finite ? "finite_song" : nil,
                    loopOccurrence: .init(occurrence),
                    plannedSourceOrderIndex: occurrence.source.orderIndex,
                    plannedSourcePatternIndex: occurrence.source.patternIndex,
                    plannedSourceRowIndex: occurrence.source.rowIndex, plannedSourceTickInRow: occurrence.tick,
                    plannedSourceChannelIndex: occurrence.channel,
                    plannedRuntimeFrame: Int(clamping: occurrence.plannedFrame),
                    runtimeApplicationFrame: occurrence.appliedFrame, eventFrameDelta: delta,
                    eventApplicationTiming: delta == 0 ? "exact_frame" : delta > 0 ? "late" : "early",
                    eventAppliedFrame: occurrence.appliedFrame, plannedVsAppliedDelta: delta,
                    adapterActiveEventIndex: occurrence.localSourceIndex >= 0 ? occurrence.localSourceIndex : nil,
                    cMixerCallSucceeded: occurrence.disposition == 0 ? true : occurrence.disposition == 3 ? false : nil,
                    reason: finite ? "runtime_ordinary_song_stopped_occurrence_drain" : "runtime_user_loop_stopped_occurrence_drain"))
            }
            let summary = RuntimeLoopNativeTraceSummary(attemptedOccurrences: drained.attempts,
                appliedOccurrences: drained.applied, suppressedOccurrences: drained.suppressed,
                failedOccurrences: drained.failures, recordedOccurrences: drained.events.count,
                droppedOccurrences: drained.drops)
            traceWriter.record(.init(schemaVersion: finite ? 2 : 1,
                runtimeAction: finite ? "ordinary_native_summary" : "user_loop_native_summary",
                runtimeAudioBackend: runtimeAudioBackend.diagnosticName,
                nativeTransportKind: finite ? "finite_song" : nil,
                loopOccurrenceSummary: summary, reason: reason))
        }
        if runtimeMixerMetricsTraceWriter.isEnabled {
            var fields = [RuntimeMixerMetricsTraceField("attempted_occurrences", drained.attempts), .init("applied_occurrences", drained.applied),
                .init("suppressed_occurrences", drained.suppressed), .init("failed_occurrences", drained.failures),
                .init("recorded_occurrences", drained.events.count), .init("dropped_occurrences", drained.drops)
            ]
            if finite { fields.append(.init("native_transport_kind", "finite_song")) }
            runtimeMixerMetricsTraceWriter.record(.init(
                phase: finite ? "ordinary_native_summary" : "user_loop_native_summary", fields: fields))
        }
    }

    private func drainAppliedRuntimeAdapterEvents(drainAllAvailable: Bool = false) {
        guard coreAudioOutputHost.permitsMutation else { return }
        repeat {
            let diagnostics = renderCore.drainAppliedAdapterEventDiagnostics()
            guard !diagnostics.isEmpty else {
                return
            }
            for diagnostic in diagnostics {
                if !consumedAdapterEventIDs.contains(diagnostic.event.id) {
                    consumedAdapterEventIDs.insert(diagnostic.event.id)
                    eventCounters.consumedPlannedEventCount &+= 1
                    consumedAdapterEventCategories.formUnion(diagnostic.event.categories)
                }
                recordAppliedRuntimeAdapterEvent(diagnostic)
            }
        } while drainAllAvailable
    }

    private func recordAppliedRuntimeAdapterEvent(_ diagnostic: RuntimeCMixerAppliedAdapterEventDiagnostic) {
        let eventContext = contextWithFallbackChannel(diagnostic.context, channel: diagnostic.event.channelIndex)
        switch diagnostic.result {
        case let .noteTrigger(result):
            let timing = eventTimingTraceFields(for: diagnostic)
            if let channelStop = result.channelStopBeforeAdd {
                eventCounters.replacementRampCount &+= 1
                recordRuntimeEvent(
                    action: "c_mixer_stop_channel_ramped",
                    context: eventContext,
                    targetScope: "channel",
                    snapshotBefore: channelStop.snapshotBefore,
                    snapshot: channelStop.snapshotAfter,
                    succeeded: true,
                    stoppedVoiceCount: nil,
                    rampedVoiceCount: channelStop.rampedVoiceCount,
                    replacementRampFrames: channelStop.replacementRampFrames,
                    replacementVoicesOverlap: channelStop.replacementVoicesOverlap,
                    replacementOldVoiceState: channelStop.replacementOldVoiceState,
                    replacementRampStartState: channelStop.replacementRampStartState,
                    replacementRampTargetGain: channelStop.replacementRampTargetGain,
                    replacementNewVoiceIndex: channelStop.replacementNewVoiceIndex,
                    replacementNewVoiceChannelTag: channelStop.replacementNewVoiceChannelTag,
                    replacementGainPanAppliedBeforeRamp: channelStop.replacementGainPanAppliedBeforeRamp,
                    replacementStepAppliedBeforeRamp: channelStop.replacementStepAppliedBeforeRamp,
                    replacementKeyOffAppliedBeforeRamp: channelStop.replacementKeyOffAppliedBeforeRamp,
                    replacementFadeoutAppliedBeforeRamp: channelStop.replacementFadeoutAppliedBeforeRamp,
                    targetVoiceIndex: channelStop.replacementOldVoiceState?.voiceIndex,
                    runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                    adapterEventCategory: "replacement",
                    eventTiming: eventTimingTraceFields(for: diagnostic, runtimeEventCategory: "replacement_stop_ramp"),
                    reason: channelStop.reason
                )
            }
            if result.succeeded {
                eventCounters.cMixerAddVoiceCount &+= 1
            }
            recordRuntimeEvent(
                action: "c_mixer_add_voice",
                context: eventContext,
                targetScope: "channel",
                snapshotBefore: result.snapshotBefore,
                snapshot: result.snapshotAfter,
                succeeded: result.succeeded,
                targetVoiceIndex: result.newVoiceIndex,
                runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                adapterEventCategory: diagnostic.event.primaryCategory,
                eventTiming: timing,
                reason: result.reason ?? "runtime_c_mixer_adapter_plan_note_trigger"
            )
            if !result.succeeded {
                eventCounters.skippedUnmatchedPlannedEventCount &+= 1
            }

        case let .gainPanUpdate(result):
            recordRuntimeUpdateCounters(result)
            recordRuntimeUpdateEvent(
                result,
                context: eventContext,
                runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                adapterEventCategory: diagnostic.event.primaryCategory,
                eventTiming: eventTimingTraceFields(for: diagnostic)
            )
            if result.targetVoiceIndex == nil {
                eventCounters.skippedUnmatchedPlannedEventCount &+= 1
            }

        case let .stepUpdate(result):
            recordRuntimeUpdateCounters(result)
            recordRuntimeUpdateEvent(
                result,
                context: eventContext,
                runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                adapterEventCategory: diagnostic.event.primaryCategory,
                eventTiming: eventTimingTraceFields(for: diagnostic)
            )
            if result.targetVoiceIndex == nil {
                eventCounters.skippedUnmatchedPlannedEventCount &+= 1
            }

        case let .playbackStateChange(_, accepted):
            recordRuntimeEventWithoutRenderSnapshot(
                action: "c_mixer_carried_playback_state", context: eventContext,
                eventTiming: eventTimingTraceFields(for: diagnostic),
                reason: accepted ? "scheduled" : "inactive_or_stale_voice")
            if !accepted { eventCounters.skippedUnmatchedPlannedEventCount &+= 1 }

        case let .envelopePositionUpdate(result):
            recordRuntimeEvent(
                action: "c_mixer_adapter_envelope_position_update",
                context: eventContext,
                targetScope: "channel",
                snapshotBefore: result.snapshotBefore,
                snapshot: result.snapshotAfter,
                succeeded: result.succeeded,
                targetVoiceIndex: result.targetVoiceIndex,
                runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                adapterEventCategory: diagnostic.event.primaryCategory,
                eventTiming: eventTimingTraceFields(for: diagnostic),
                reason: result.reason
            )
            if result.targetVoiceIndex == nil {
                eventCounters.skippedUnmatchedPlannedEventCount &+= 1
            }

        case let .noteCut(result):
            recordRuntimeEvent(
                action: "c_mixer_adapter_note_cut",
                context: eventContext,
                targetScope: "channel",
                snapshotBefore: result.snapshotBefore,
                snapshot: result.snapshotAfter,
                succeeded: result.succeeded,
                targetVoiceIndex: result.targetVoiceIndex,
                runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
                adapterEventCategory: diagnostic.event.primaryCategory,
                eventTiming: eventTimingTraceFields(for: diagnostic),
                reason: result.reason
            )
            if result.targetVoiceIndex == nil {
                eventCounters.skippedUnmatchedPlannedEventCount &+= 1
            }
        }
    }

    private func eventTimingTraceFields(
        for diagnostic: RuntimeCMixerAppliedAdapterEventDiagnostic,
        runtimeEventCategory: String? = nil
    ) -> RuntimeCMixerEventTimingTraceFields {
        RuntimeCMixerEventTimingTraceFields(
            runtimeEventCategory: runtimeEventCategory ?? diagnosticCategory(for: diagnostic.event),
            plannedEventID: diagnostic.event.id,
            plannedSourceOrderIndex: diagnostic.event.source.orderIndex,
            plannedSourcePatternIndex: diagnostic.event.source.patternIndex,
            plannedSourceRowIndex: diagnostic.event.source.rowIndex,
            plannedSourceTickInRow: diagnostic.event.syntheticTick,
            plannedSourceChannelIndex: diagnostic.event.channelIndex,
            plannedEventFrame: diagnostic.event.scheduledFrame,
            plannedRuntimeFrame: diagnostic.plannedRuntimeFrame,
            plannedRuntimeFrameOffset: diagnostic.plannedRuntimeFrame - diagnostic.event.scheduledFrame,
            runtimeApplicationFrame: diagnostic.appliedFrame,
            eventFrameDelta: diagnostic.eventFrameDelta,
            eventApplicationTiming: diagnostic.eventApplicationTiming,
            eventAppliedFrame: diagnostic.appliedFrame,
            inCallbackOffset: diagnostic.inCallbackOffset,
            plannedVsAppliedDelta: diagnostic.eventFrameDelta,
            sameFrameBurstSize: diagnostic.sameFrameBurstSize,
            sameFrameBurst: diagnostic.sameFrameBurst,
            adapterActiveEventIndex: diagnostic.adapterActiveEventIndex,
            adapterCurrentEventIndexBefore: diagnostic.adapterCurrentEventIndexBefore,
            adapterCurrentEventIndexAfter: diagnostic.adapterCurrentEventIndexAfter,
            adapterChannelAssociationRetained: diagnostic.adapterChannelAssociationRetained,
            adapterSustainedVoiceUpdate: diagnostic.adapterSustainedVoiceUpdate,
            callbackIndex: diagnostic.callbackIndex,
            callbackRequestedFrameCount: diagnostic.callbackRequestedFrameCount,
            callbackStartFrame: diagnostic.callbackStartFrame,
            callbackEndFrame: diagnostic.callbackEndFrame
        )
    }

    func trigger(_ request: AudioVoiceRequest) {
        trigger(request, context: nil)
    }

    func trigger(_ request: AudioVoiceRequest, context: AudioRuntimeTraceContext?) {
        guard !retiring, coreAudioOutputHost.permitsMutation else { return }
        drainAppliedRuntimeAdapterEvents()
        if startsOutputHostOnDemand {
            prepareIfNeeded()
            guard coreAudioOutputHost.permitsMutation else { return }
        }
        let fallbackReason = recordSimpleRuntimeFallbackIfNeeded()
        let source: PlaybackPosition? = context.flatMap {
            guard let order = $0.orderIndex, let pattern = $0.patternIndex, let row = $0.rowIndex else { return nil }
            return PlaybackPosition(orderIndex: order, patternIndex: pattern, rowIndex: row)
        }
        let result = renderCore.triggerWithDiagnostics(request, source: source)
        if let channelStop = result.channelStopBeforeAdd {
            eventCounters.replacementRampCount &+= 1
            recordRuntimeEvent(
                action: "c_mixer_stop_channel_ramped",
                context: contextWithFallbackChannel(context, channel: channelStop.channel),
                targetScope: "channel",
                snapshotBefore: channelStop.snapshotBefore,
                snapshot: channelStop.snapshotAfter,
                succeeded: true,
                stoppedVoiceCount: nil,
                rampedVoiceCount: channelStop.rampedVoiceCount,
                replacementRampFrames: channelStop.replacementRampFrames,
                replacementVoicesOverlap: channelStop.replacementVoicesOverlap,
                replacementOldVoiceState: channelStop.replacementOldVoiceState,
                replacementRampStartState: channelStop.replacementRampStartState,
                replacementRampTargetGain: channelStop.replacementRampTargetGain,
                replacementNewVoiceIndex: channelStop.replacementNewVoiceIndex,
                replacementNewVoiceChannelTag: channelStop.replacementNewVoiceChannelTag,
                replacementGainPanAppliedBeforeRamp: channelStop.replacementGainPanAppliedBeforeRamp,
                replacementStepAppliedBeforeRamp: channelStop.replacementStepAppliedBeforeRamp,
                replacementKeyOffAppliedBeforeRamp: channelStop.replacementKeyOffAppliedBeforeRamp,
                replacementFadeoutAppliedBeforeRamp: channelStop.replacementFadeoutAppliedBeforeRamp,
                targetVoiceIndex: channelStop.replacementOldVoiceState?.voiceIndex,
                runtimeEventSource: simpleRuntimeEventSource().rawValue,
                adapterEventCategory: nil,
                runtimeEventFallbackReason: fallbackReason,
                reason: channelStop.reason
            )
        }
        if result.succeeded {
            eventCounters.cMixerAddVoiceCount &+= 1
        }
        recordRuntimeEvent(
            action: "c_mixer_add_voice",
            context: context,
            targetScope: "channel",
            snapshotBefore: result.snapshotBefore,
            snapshot: result.snapshotAfter,
            succeeded: result.succeeded,
            targetVoiceIndex: result.newVoiceIndex,
            runtimeEventSource: simpleRuntimeEventSource().rawValue,
            adapterEventCategory: nil,
            runtimeEventFallbackReason: fallbackReason,
            reason: result.reason
        )
        guard result.succeeded else {
            logger.debug("CoreAudio C mixer runtime rejected a trigger reason=\(result.reason ?? "unknown", privacy: .public)")
            return
        }
        guard startsOutputHostOnDemand else {
            return
        }
        _ = startEngineIfNeeded()
    }

    func update(channel: Int, controls: AudioChannelControls) {
        update(channel: channel, controls: controls, context: nil)
    }

    func update(channel: Int, controls: AudioChannelControls, context: AudioRuntimeTraceContext?) {
        guard !retiring, coreAudioOutputHost.permitsMutation else { return }
        drainAppliedRuntimeAdapterEvents()
        let fallbackReason = recordSimpleRuntimeFallbackIfNeeded()
        let result = renderCore.updateWithDiagnostics(channel: channel, controls: controls, context: context)
        recordRuntimeUpdateCounters(result)
        recordRuntimeUpdateEvent(
            result,
            context: contextWithFallbackChannel(context, channel: channel),
            runtimeEventSource: simpleRuntimeEventSource().rawValue,
            adapterEventCategory: nil,
            runtimeEventFallbackReason: fallbackReason
        )
    }

    private func recordRuntimeUpdateCounters(_ result: RuntimeCMixerUpdateResult) {
        if result.gainPanAttempted {
            eventCounters.gainPanUpdateCount &+= 1
        }
        if result.stepAttempted {
            eventCounters.stepUpdateCount &+= 1
        }
        if result.epsilonSuppressedGain {
            eventCounters.updateSuppressedEpsilonGainCount &+= 1
        }
        if result.epsilonSuppressedPan {
            eventCounters.updateSuppressedEpsilonPanCount &+= 1
        }
        if result.epsilonSuppressedStep {
            eventCounters.updateSuppressedEpsilonStepCount &+= 1
        }
        if result.disposition == "update_suppressed_no_change" {
            eventCounters.updateSuppressedNoChangeCount &+= 1
        }
        if result.appliedAfterEpsilonFilter {
            eventCounters.updateAppliedAfterEpsilonFilterCount &+= 1
        }
    }

    private func recordRuntimeUpdateEvent(
        _ result: RuntimeCMixerUpdateResult,
        context: AudioRuntimeTraceContext?,
        runtimeEventSource: String?,
        adapterEventCategory: String?,
        eventTiming: RuntimeCMixerEventTimingTraceFields? = nil,
        runtimeEventFallbackReason: String? = nil
    ) {
        recordRuntimeEvent(
            action: result.traceAction,
            context: context,
            targetScope: "channel",
            snapshotBefore: result.snapshotBefore,
            snapshot: result.snapshotAfter,
            succeeded: result.succeeded,
            targetVoiceIndex: result.targetVoiceIndex,
            gainBefore: result.gainBefore,
            gainAfter: result.gainAfter,
            panBefore: result.panBefore,
            panAfter: result.panAfter,
            sampleStepBefore: result.sampleStepBefore,
            sampleStepAfter: result.sampleStepAfter,
            updateDisposition: result.disposition,
            updateType: result.updateType,
            updateEpsilon: result.updateEpsilon,
            gainRequested: result.gainRequested,
            panRequested: result.panRequested,
            sampleStepRequested: result.sampleStepRequested,
            gainDelta: result.gainDelta,
            panDelta: result.panDelta,
            sampleStepDelta: result.sampleStepDelta,
            gainUpdateStatus: result.gainUpdateStatus,
            panUpdateStatus: result.panUpdateStatus,
            sampleStepUpdateStatus: result.sampleStepUpdateStatus,
            runtimeEventSource: runtimeEventSource,
            adapterEventCategory: adapterEventCategory,
            eventTiming: eventTiming,
            runtimeEventFallbackReason: runtimeEventFallbackReason,
            reason: result.reason
        )
    }

    func stop(channel: Int) {
        stop(channel: channel, context: nil)
    }

    func stop(channel: Int, context: AudioRuntimeTraceContext?) {
        guard !retiring, coreAudioOutputHost.permitsMutation else { return }
        drainAppliedRuntimeAdapterEvents()
        let result = renderCore.stopChannelWithDiagnostics(channel, reason: "channel_stop")
        eventCounters.stopChannelCount &+= 1
        recordRuntimeEvent(
            action: "c_mixer_stop_channel",
            context: contextWithFallbackChannel(context, channel: channel),
            targetScope: "channel",
            snapshotBefore: result.snapshotBefore,
            snapshot: result.snapshotAfter,
            succeeded: true,
            stoppedVoiceCount: result.stoppedVoiceCount,
            reason: result.reason
        )
    }

    func stopAll() {
        stopAll(context: nil, reason: "transport_stop_all")
    }

    func stopAll(context: AudioRuntimeTraceContext?, reason: String) {
        guard !retiring else { return }
        retiring = true
        defer { retiring = false }
        closeHostAdmission()
        nativeLoopSession?.cancel()
        guard coreAudioOutputHost.stop() == noErr else { return }
        finishStop(context: context, reason: reason)
    }

    private func finishStop(context: AudioRuntimeTraceContext?, reason: String) {
        let loopSession = nativeLoopSession
        drainAppliedRuntimeAdapterEvents(drainAllAvailable: true)
        drainNativeLoopOccurrencesAfterHostStop(reason: reason)
        let result = renderCore.stopAllWithDiagnostics(reason: reason)
        // C sources and tails no longer reference the generation's shared PCM.
        // Join its serial producer before dropping the final native buffer owners.
        loopSession?.cancelAndWait()
        if let loopSession, loopSession.scope.transportKind == .explicitLoop {
            consumedAdapterEventIDs.formUnion(loopSession.consumedRawEventIDsAfterShutdown())
            eventCounters.consumedPlannedEventCount = UInt64(consumedAdapterEventIDs.count)
        }
        nativeLoopSession = nil
        eventCounters.clearAllCount &+= 1
        recordRuntimeEvent(
            action: "c_mixer_clear_all",
            context: context,
            targetScope: "all_channels",
            targetedAllVoices: result.targetedAllVoices,
            snapshotBefore: result.snapshotBefore,
            snapshot: result.snapshotAfter,
            succeeded: true,
            stoppedVoiceCount: result.stoppedVoiceCount,
            reason: result.reason
        )
        recordRuntimeMixerMetricsSummary(reason: result.reason, snapshot: result.snapshotBefore)
        finishRuntimeCaptureIfNeeded(reason: reason)
        clearConsumption()
    }

    func recordTransition(
        previousContext: AudioRuntimeTraceContext?,
        context: AudioRuntimeTraceContext?,
        phase: String,
        reason: String
    ) {
        if !coreAudioOutputHost.permitsMutation {
            recordRunningRuntimeTransition(
                previousContext: previousContext,
                context: context,
                phase: phase,
                reason: reason
            )
            return
        }
        drainAppliedRuntimeAdapterEvents()
        let snapshot = renderCore.snapshot()
        let eventTiming = transitionTimingTraceFields(context: context, snapshot: snapshot)
        let transition: RuntimeCMixerTransitionTraceFields
        let action: String
        switch phase {
        case "after_events":
            action = "row_transition_after_events"
            let updateCount = eventCounters.gainPanUpdateCount &+ eventCounters.stepUpdateCount
            let replacementDelta: UInt64?
            let updateDelta: UInt64?
            let snapshotBefore: RuntimeCMixerRenderSnapshot?
            if let pendingTransition,
               pendingTransition.nextContext?.orderIndex == context?.orderIndex,
               pendingTransition.nextContext?.patternIndex == context?.patternIndex,
               pendingTransition.nextContext?.rowIndex == context?.rowIndex {
                replacementDelta = eventCounters.replacementRampCount &- pendingTransition.replacementRampCount
                updateDelta = updateCount &- pendingTransition.updateCount
                snapshotBefore = pendingTransition.snapshot
            } else {
                replacementDelta = nil
                updateDelta = nil
                snapshotBefore = nil
            }
            transition = RuntimeCMixerTransitionTraceFields(
                previousContext: previousContext,
                nextContext: context,
                phase: phase,
                runtimeFrame: snapshot.currentFrame,
                replacementRampCount: replacementDelta,
                updateCount: updateDelta
            )
            recordRuntimeEvent(
                action: action,
                context: context,
                targetScope: "none",
                snapshotBefore: snapshotBefore,
                snapshot: snapshot,
                succeeded: nil,
                eventTiming: eventTiming,
                transition: transition,
                reason: reason
            )
            pendingTransition = nil
            return
        default:
            action = "row_transition"
            let updateCount = eventCounters.gainPanUpdateCount &+ eventCounters.stepUpdateCount
            pendingTransition = RuntimeCMixerPendingTransition(
                previousContext: previousContext,
                nextContext: context,
                snapshot: snapshot,
                replacementRampCount: eventCounters.replacementRampCount,
                updateCount: updateCount
            )
            transition = RuntimeCMixerTransitionTraceFields(
                previousContext: previousContext,
                nextContext: context,
                phase: phase,
                runtimeFrame: snapshot.currentFrame,
                replacementRampCount: nil,
                updateCount: nil
            )
        }
        recordRuntimeEvent(
            action: action,
            context: context,
            targetScope: "none",
            snapshot: snapshot,
            succeeded: nil,
            eventTiming: eventTiming,
            transition: transition,
            reason: reason
        )
    }

    func recordPublishedPlaybackFollowPosition(
        timerContext: AudioRuntimeTraceContext?,
        publishedPosition: PlaybackFollowPosition,
        publicationDisabled: Bool,
        consumedByUI: Bool,
        duplicateSuppressed: Bool,
        resolverFailureReason: String?
    ) {
        playbackFollowLastPublishedPosition = publishedPosition
        playbackFollowLastResolverFailureReason = resolverFailureReason
        if resolverFailureReason != nil {
            playbackFollowUnresolvedPositionCount &+= 1
        }
        if publicationDisabled || duplicateSuppressed {
            playbackFollowPublicationSuppressedCount &+= 1
        } else {
            playbackFollowPublicationCount &+= 1
        }
        if consumedByUI {
            playbackFollowConsumedCount &+= 1
            playbackFollowLastConsumedPosition = publishedPosition
        } else if duplicateSuppressed {
            playbackFollowDroppedCount &+= 1
        }
        if !coreAudioOutputHost.permitsMutation {
            recordRuntimeEventWithoutRenderSnapshot(
                action: "playback_follow_position_published",
                context: timerContext,
                publishedPlaybackFollowPosition: publishedPosition,
                playbackFollowPublicationDisabled: publicationDisabled,
                followResolverFailureReason: resolverFailureReason,
                reason: "playback_follow_position_published"
            )
            return
        }
        drainAppliedRuntimeAdapterEvents()
        recordRuntimeEvent(
            action: "playback_follow_position_published",
            context: timerContext,
            targetScope: "none",
            snapshot: renderCore.snapshot(),
            succeeded: nil,
            publishedPlaybackFollowPosition: publishedPosition,
            playbackFollowPublicationDisabled: publicationDisabled,
            followResolverFailureReason: resolverFailureReason,
            reason: "playback_follow_position_published"
        )
    }

    private func recordRunningRuntimeTransition(
        previousContext: AudioRuntimeTraceContext?,
        context: AudioRuntimeTraceContext?,
        phase: String,
        reason: String
    ) {
        let currentFrame = renderCore.realtimeCurrentFrame
        let action = phase == "after_events" ? "row_transition_after_events" : "row_transition"
        let eventTiming = transitionTimingTraceFields(context: context, currentFrame: currentFrame)
        let transition = RuntimeCMixerTransitionTraceFields(
            previousContext: previousContext,
            nextContext: context,
            phase: phase,
            runtimeFrame: currentFrame,
            replacementRampCount: nil,
            updateCount: nil
        )
        recordRuntimeEventWithoutRenderSnapshot(
            action: action,
            context: context,
            eventTiming: eventTiming,
            transition: transition,
            reason: reason
        )
    }

    func reset() {
        guard !retiring else { return }
        retiring = true
        defer { retiring = false }
        closeHostAdmission()
        nativeLoopSession?.cancel()
        guard !coreAudioOutputHost.retirementRequired, coreAudioOutputHost.reset() else { return }
        finishStop(context: nil, reason: "transport_stop_all")
        isPrepared = false
        recordRuntimeEvent(
            action: "backend_reset",
            context: nil,
            targetScope: "all_channels",
            targetedAllVoices: true,
            snapshot: renderCore.snapshot(),
            succeeded: true,
            reason: "runtime_c_mixer_backend_reset"
        )
    }

    private func prepareIfNeeded() {
        guard !isPrepared, coreAudioOutputHost.permitsMutation else {
            return
        }
        let status = coreAudioOutputHost.prepare()
        isPrepared = status == noErr
        recordRuntimeEvent(
            action: status == noErr ? "backend_prepared" : "backend_prepare_failed",
            context: nil,
            targetScope: "none",
            snapshot: renderCore.snapshot(),
            succeeded: status == noErr,
            reason: status == noErr
                ? "runtime_c_mixer_coreaudio_output_unit_prepared"
                : "runtime_c_mixer_coreaudio_output_unit_prepare_failed_status_\(status)"
        )
    }

    private func startEngineIfNeeded() -> Bool {
        guard !coreAudioOutputHost.retirementRequired else { return false }
        guard !coreAudioOutputHost.isRunning else { return true }
        retiring = true
        defer { retiring = false }
        let startupSnapshot = renderCore.snapshot()
        let status = coreAudioOutputHost.start()
        guard status == noErr else {
            logger.error(
                "CoreAudio C mixer output unit start succeeded=false status=\(status, privacy: .public)"
            )
            isPrepared = coreAudioOutputHost.isPrepared
            guard coreAudioOutputHost.permitsMutation else { return false }
            if nativeLoopSession != nil {
                drainNativeLoopOccurrencesAfterHostStop(reason: "output_host_start_failed")
            }
            renderCore.stopAll()
            recordRuntimeEvent(
                action: "backend_start_failed",
                context: nil,
                targetScope: "none",
                snapshot: renderCore.snapshot(),
                succeeded: false,
                reason: "runtime_c_mixer_coreaudio_output_unit_start_failed_status_\(status)"
            )
            return false
        }
        isPrepared = true
        runtimeOutputHostStartCount &+= 1
        logger.info(
            "CoreAudio C mixer output unit start succeeded=true sample_rate=\(self.format.sampleRate, privacy: .public) channel_count=\(self.format.channelCount, privacy: .public)"
        )
        recordRuntimeEvent(
            action: "backend_start",
            context: nil,
            targetScope: "none",
            snapshot: startupSnapshot,
            succeeded: true,
            reason: "runtime_c_mixer_coreaudio_output_unit_started"
        )
        return true
    }

    private func finishRuntimeCaptureIfNeeded(reason: String) {
        guard coreAudioOutputHost.permitsMutation, let capture = renderCore.captureBlockSnapshotForWriting() else {
            return
        }
        let captureAction: String
        let writeSucceeded: Bool
        let writeError: String?
        let captureReason: String
        do {
            try RuntimeCMixerCaptureWAVWriter.write(capture)
            writeSucceeded = true
            writeError = nil
            captureAction = capture.snapshot.truncated ? "capture_truncated" : "capture_written"
            captureReason = capture.snapshot.truncated
                ? "runtime_c_mixer_capture_truncated"
                : "runtime_c_mixer_capture_finished_\(reason)"
        } catch {
            logger.error(
                "Runtime C mixer capture write failed path_name=\(capture.configuration.pathName, privacy: .public) error=capture_wav_write_failed"
            )
            writeSucceeded = false
            writeError = "capture_wav_write_failed"
            captureAction = "capture_write_failed"
            captureReason = "runtime_c_mixer_capture_write_failed"
        }
        recordRuntimeEvent(
            action: captureAction,
            context: nil,
            targetScope: "none",
            snapshot: renderCore.snapshot(),
            succeeded: writeSucceeded,
            captureWriteSucceeded: writeSucceeded,
            captureWriteError: writeError,
            reason: captureReason
        )
        renderCore.resetCaptureBuffer()
    }

    private func recordRuntimeMixerMetricsSummary(reason: String, snapshot: RuntimeCMixerRenderSnapshot) {
        guard runtimeMixerMetricsTraceWriter.isEnabled,
              snapshot.renderCallbackCount > 0 ||
              snapshot.renderedFrameCount > 0 ||
              snapshot.cumulativeRequestedFrameCount > 0 else {
            return
        }

        let adjacentJumpCountGT025 = discontinuityCount(in: snapshot, threshold: 0.25)
        let adjacentJumpCountGT035 = discontinuityCount(in: snapshot, threshold: 0.35)
        let adjacentJumpCountGT050 = discontinuityCount(in: snapshot, threshold: 0.50)
        let continuityStatus = RuntimeMixerMetricsClassification.continuityStatus(
            outputDiscontinuityCount: snapshot.outputDiscontinuityCount,
            adjacentJumpCountGT025: adjacentJumpCountGT025,
            maxOutputAdjacentSampleJump: snapshot.maxOutputAdjacentSampleJump
        )
        let outputLevelStatus = RuntimeMixerMetricsClassification.outputLevelStatus(
            overrangeSampleCount: snapshot.overrangeSampleCount,
            clippingSampleCount: snapshot.clippingSampleCount,
            clippingDetected: snapshot.clippingDetected
        )

        var fields = [
            RuntimeMixerMetricsTraceField("runtime_audio_backend", runtimeAudioBackend.diagnosticName),
            RuntimeMixerMetricsTraceField("runtime_output_host_type", runtimeAudioBackend.runtimeOutputHostType),
            RuntimeMixerMetricsTraceField("stop_reason", reason),
            RuntimeMixerMetricsTraceField("sample_rate", snapshot.sampleRate),
            RuntimeMixerMetricsTraceField("channel_count", snapshot.channelCount),
            RuntimeMixerMetricsTraceField("render_callback_count", snapshot.renderCallbackCount),
            RuntimeMixerMetricsTraceField("render_call_count", snapshot.renderCallCount),
            RuntimeMixerMetricsTraceField("successful_render_count", snapshot.successfulRenderCount),
            RuntimeMixerMetricsTraceField("failed_render_count", snapshot.failedRenderCount),
            RuntimeMixerMetricsTraceField("rendered_frame_count", snapshot.renderedFrameCount),
            RuntimeMixerMetricsTraceField("cumulative_requested_frame_count", snapshot.cumulativeRequestedFrameCount),
            RuntimeMixerMetricsTraceField("output_peak", snapshot.outputPeak),
            RuntimeMixerMetricsTraceField("output_rms", snapshot.outputRMS),
            RuntimeMixerMetricsTraceField("last_output_peak", snapshot.lastOutputPeak),
            RuntimeMixerMetricsTraceField("last_output_rms", snapshot.lastOutputRMS),
            RuntimeMixerMetricsTraceField("overrange_sample_count", snapshot.overrangeSampleCount),
            RuntimeMixerMetricsTraceField("clipping_sample_count", snapshot.clippingSampleCount),
            RuntimeMixerMetricsTraceField("clipping_detected", snapshot.clippingDetected),
            RuntimeMixerMetricsTraceField("output_discontinuity_threshold", snapshot.outputDiscontinuityThreshold),
            RuntimeMixerMetricsTraceField("output_discontinuity_count", snapshot.outputDiscontinuityCount),
            RuntimeMixerMetricsTraceField("adjacent_jump_count_gt_0_25", adjacentJumpCountGT025),
            RuntimeMixerMetricsTraceField("adjacent_jump_count_gt_0_35", adjacentJumpCountGT035),
            RuntimeMixerMetricsTraceField("adjacent_jump_count_gt_0_50", adjacentJumpCountGT050),
            RuntimeMixerMetricsTraceField("max_output_adjacent_sample_jump", snapshot.maxOutputAdjacentSampleJump),
            RuntimeMixerMetricsTraceField("continuity_status", continuityStatus),
            RuntimeMixerMetricsTraceField("output_level_status", outputLevelStatus),
            RuntimeMixerMetricsTraceField("runtime_output_gain", snapshot.runtimeOutputGain),
            RuntimeMixerMetricsTraceField("runtime_headroom_policy", snapshot.runtimeHeadroomPolicy),
            RuntimeMixerMetricsTraceField("runtime_default_headroom_db", snapshot.runtimeDefaultHeadroomDB),
            RuntimeMixerMetricsTraceField("runtime_gain_policy_source", snapshot.runtimeGainPolicySource),
            RuntimeMixerMetricsTraceField("runtime_gain_policy_is_environment_override", snapshot.runtimeGainPolicyIsEnvironmentOverride),
            RuntimeMixerMetricsTraceField("runtime_auto_headroom_enabled", snapshot.runtimeAutoHeadroomEnabled),
        ]
        if let lastRequestedFrameCount = snapshot.lastRequestedFrameCount {
            fields.append(RuntimeMixerMetricsTraceField("last_requested_frame_count", lastRequestedFrameCount))
        }
        if let lastRenderedFrameCount = snapshot.lastRenderedFrameCount {
            fields.append(RuntimeMixerMetricsTraceField("last_rendered_frame_count", lastRenderedFrameCount))
        }
        if let runtimeFixedHeadroomDB = snapshot.runtimeFixedHeadroomDB {
            fields.append(RuntimeMixerMetricsTraceField("runtime_fixed_headroom_db", runtimeFixedHeadroomDB))
        }
        if let runtimeGainConfigurationWarning = snapshot.runtimeGainConfigurationWarning {
            fields.append(RuntimeMixerMetricsTraceField("runtime_gain_configuration_warning", runtimeGainConfigurationWarning))
        }
        if let runtimeClippingRecommendation = snapshot.runtimeClippingRecommendation {
            fields.append(RuntimeMixerMetricsTraceField("runtime_clipping_recommendation", runtimeClippingRecommendation))
        }
        if let lastDiscontinuityJump = snapshot.lastOutputDiscontinuitySampleJump {
            fields.append(RuntimeMixerMetricsTraceField("last_output_discontinuity_sample_jump", lastDiscontinuityJump))
        }
        if let lastDiscontinuityFrame = snapshot.lastOutputDiscontinuityRuntimeFrame {
            fields.append(RuntimeMixerMetricsTraceField("last_output_discontinuity_runtime_frame", lastDiscontinuityFrame))
        }
        if let lastDiscontinuityChannel = snapshot.lastOutputDiscontinuityChannelIndex {
            fields.append(RuntimeMixerMetricsTraceField("last_output_discontinuity_channel_index", lastDiscontinuityChannel))
        }
        if let topPeak = snapshot.topOutputPeaks.first {
            fields.append(RuntimeMixerMetricsTraceField("top_output_peak", topPeak.peak))
            fields.append(RuntimeMixerMetricsTraceField("top_output_peak_runtime_frame", topPeak.runtimeFrame))
            fields.append(RuntimeMixerMetricsTraceField("top_output_peak_channel_index", topPeak.channelIndex))
        }
        if let topJump = snapshot.topOutputAdjacentSampleJumps.first {
            fields.append(RuntimeMixerMetricsTraceField("top_adjacent_sample_jump", topJump.sampleJump))
            fields.append(RuntimeMixerMetricsTraceField("top_adjacent_sample_jump_runtime_frame", topJump.runtimeFrame))
            fields.append(RuntimeMixerMetricsTraceField("top_adjacent_sample_jump_channel_index", topJump.channelIndex))
        }

        runtimeMixerMetricsTraceWriter.record(RuntimeMixerMetricsTraceRecord(
            phase: "stop_summary",
            fields: fields
        ))
        runtimeMixerMetricsTraceWriter.flush()
    }

    private func discontinuityCount(in snapshot: RuntimeCMixerRenderSnapshot, threshold: Float) -> UInt64 {
        snapshot.outputDiscontinuityThresholdCounts.first { abs($0.threshold - threshold) < 0.000_001 }?.count ?? 0
    }

    private func simpleRuntimeEventSource() -> RuntimeCMixerAdapterEventSource {
        adapterEventPlan.generated ? .hybrid : .playbackEngineSimple
    }

    private func recordRuntimeEventWithoutRenderSnapshot(
        action: String,
        context: AudioRuntimeTraceContext?,
        eventTiming: RuntimeCMixerEventTimingTraceFields? = nil,
        transition: RuntimeCMixerTransitionTraceFields? = nil,
        publishedPlaybackFollowPosition: PlaybackFollowPosition? = nil,
        playbackFollowPublicationDisabled: Bool? = nil,
        followResolverFailureReason: String? = nil,
        reason: String?
    ) {
        guard traceWriter.isEnabled else {
            return
        }
        let currentFrame = renderCore.realtimeCurrentFrame
        let sampleRate = renderCore.config.sampleRate
        let sampleTimePosition = sampleTimePositionTraceFields(
            context: context,
            currentFrame: currentFrame,
            sampleRate: sampleRate,
            isRowTransition: action.hasPrefix("row_transition") || eventTiming?.runtimeEventCategory == "row_transition"
        )
        let publishedPlannedFrame = publishedPlaybackFollowPosition.flatMap { plannedFrame(for: $0) }
        let publishedPlannedPosition = publishedPlaybackFollowPosition.flatMap { plannedPosition(for: $0) }
        let playbackEnginePlannedPosition = context.flatMap { plannedPosition(for: $0) }
        let playbackEnginePlannedFrame = context.flatMap { adapterEventPlan.plannedFrame(matching: $0) }
        let publishedToCMixerFrameDelta = publishedPlannedFrame.flatMap { publishedFrame in
            sampleTimePosition.cMixerSampleTimeFrame.map { $0 - publishedFrame }
        }
        let publishedToCMixerRowDelta = publishedPlannedPosition.flatMap { publishedPosition in
            sampleTimePosition.cMixerSampleTimeSyntheticRow.map { $0 - publishedPosition.syntheticRow }
        }
        let playbackEngineToPublishedFrameDelta = publishedPlannedFrame.flatMap { publishedFrame in
            playbackEnginePlannedFrame.map { publishedFrame - $0 }
        }
        let playbackEngineToPublishedRowDelta = publishedPlannedPosition.flatMap { publishedPosition in
            playbackEnginePlannedPosition.map { publishedPosition.syntheticRow - $0.syntheticRow }
        }
        let effectiveFollowResolverFailureReason = followResolverFailureReason ?? playbackFollowLastResolverFailureReason
        let resolverEnded = sampleTimePosition.cMixerSampleTimePositionStatus == "at_or_after_end" ||
            publishedPlaybackFollowPosition?.sampleTimeStatus == "at_or_after_end"
        let event = RuntimeCMixerTraceEvent(
            runtimeAction: action,
            runtimeAudioBackend: runtimeAudioBackend.diagnosticName,
            runtimeEventSource: RuntimeCMixerAdapterEventSource.offlineAdapterPlan.rawValue,
            adapterPlanGenerated: adapterEventPlan.generated,
            plannedEventCount: adapterEventPlan.plannedEventCount,
            consumedPlannedEventCount: nativeLoopSession?.scope.transportKind == .finiteSong ? nil :
                Int(min(nativeLoopSession?.acknowledgedRawUniqueEventCount ??
                    eventCounters.consumedPlannedEventCount, UInt64(Int.max))),
            skippedUnmatchedPlannedEventCount: Int(min(eventCounters.skippedUnmatchedPlannedEventCount, UInt64(Int.max))),
            runtimeRowOrderMapping: runtimeRowOrderMapping(for: context),
            adapterEventCategoriesConsumed: consumedAdapterEventCategories.sorted(),
            runtimeEventCategory: eventTiming?.runtimeEventCategory,
            plannedSourceOrderIndex: eventTiming?.plannedSourceOrderIndex,
            plannedSourcePatternIndex: eventTiming?.plannedSourcePatternIndex,
            plannedSourceRowIndex: eventTiming?.plannedSourceRowIndex,
            plannedSourceTickInRow: eventTiming?.plannedSourceTickInRow,
            plannedEventFrame: eventTiming?.plannedEventFrame,
            plannedRuntimeFrame: eventTiming?.plannedRuntimeFrame,
            plannedRuntimeFrameOffset: eventTiming?.plannedRuntimeFrameOffset,
            runtimeApplicationFrame: eventTiming?.runtimeApplicationFrame,
            eventFrameDelta: eventTiming?.eventFrameDelta,
            eventApplicationTiming: eventTiming?.eventApplicationTiming,
            eventAppliedFrame: eventTiming?.eventAppliedFrame,
            plannedVsAppliedDelta: eventTiming?.plannedVsAppliedDelta,
            runtimeOutputHostType: runtimeAudioBackend.runtimeOutputHostType,
            runtimeOutputHostRunning: coreAudioOutputHost.isRunning,
            runtimeOutputHostStartCount: runtimeOutputHostStartCount,
            runtimeOutputHostPrepareStatus: coreAudioOutputHost.lastPrepareStatus.map(Int.init),
            runtimeOutputHostInitializeStatus: coreAudioOutputHost.lastInitializeStatus.map(Int.init),
            runtimeOutputHostStartStatus: coreAudioOutputHost.lastStartStatus.map(Int.init),
            runtimeOutputHostStopStatus: coreAudioOutputHost.lastStopStatus.map(Int.init),
            runtimeOutputHostLastErrorStatus: coreAudioOutputHost.lastErrorStatus.map(Int.init),
            sampleRate: sampleRate,
            selectedRuntimeSampleRate: runtimeSampleRateSelection?.sampleRate ?? sampleRate,
            cMixerRuntimeSampleRate: sampleRate,
            runtimeSampleRatePolicy: runtimeSampleRateSelection?.policy,
            runtimeSampleRateSource: runtimeSampleRateSelection?.source,
            runtimeSampleRateConfigurationWarning: runtimeSampleRateSelection?.configurationWarning,
            cMixerRenderSampleRate: sampleRate,
            cMixerRenderChannelCount: renderCore.config.channelCount,
            cMixerRenderedFrames: sampleTimePosition.cMixerRenderedFrames,
            cMixerPlaybackSeconds: sampleTimePosition.cMixerPlaybackSeconds,
            cMixerSampleTimeFrame: sampleTimePosition.cMixerSampleTimeFrame,
            cMixerSampleTimePositionStatus: sampleTimePosition.cMixerSampleTimePositionStatus,
            cMixerSampleTimeOrderIndex: sampleTimePosition.cMixerSampleTimeOrderIndex,
            cMixerSampleTimePatternIndex: sampleTimePosition.cMixerSampleTimePatternIndex,
            cMixerSampleTimeRowIndex: sampleTimePosition.cMixerSampleTimeRowIndex,
            cMixerSampleTimeTickInRow: sampleTimePosition.cMixerSampleTimeTickInRow,
            playbackEngineOrderIndex: sampleTimePosition.playbackEngineOrderIndex,
            playbackEnginePatternIndex: sampleTimePosition.playbackEnginePatternIndex,
            playbackEngineRowIndex: sampleTimePosition.playbackEngineRowIndex,
            playbackEngineTickInRow: sampleTimePosition.playbackEngineTickInRow,
            playbackEngineToCMixerFrameDelta: sampleTimePosition.playbackEngineToCMixerFrameDelta,
            playbackEngineToCMixerPositionMismatch: sampleTimePosition.playbackEngineToCMixerPositionMismatch,
            rowTransitionDeltaCategory: sampleTimePosition.rowTransitionDeltaCategory,
            publishedPlaybackFollowPositionSource: publishedPlaybackFollowPosition?.source.rawValue,
            publishedPlaybackFollowOrderIndex: publishedPlaybackFollowPosition?.position.orderIndex,
            publishedPlaybackFollowPatternIndex: publishedPlaybackFollowPosition?.position.patternIndex,
            publishedPlaybackFollowRowIndex: publishedPlaybackFollowPosition?.position.rowIndex,
            publishedPlaybackFollowTickInRow: publishedPlaybackFollowPosition?.tickInRow,
            publishedPlaybackFollowSampleTimeFrame: publishedPlannedFrame,
            publishedPlaybackFollowPositionStatus: publishedPlaybackFollowPosition?.sampleTimeStatus ?? publishedPlannedPosition?.status,
            publishedPlaybackFollowSyntheticRow: publishedPlannedPosition?.syntheticRow ?? publishedPlaybackFollowPosition?.syntheticRow,
            publishedPlaybackFollowToCMixerFrameDelta: publishedToCMixerFrameDelta,
            publishedPlaybackFollowToCMixerRowDelta: publishedToCMixerRowDelta,
            playbackEngineToPublishedPlaybackFollowFrameDelta: playbackEngineToPublishedFrameDelta,
            playbackEngineToPublishedPlaybackFollowRowDelta: playbackEngineToPublishedRowDelta,
            playbackFollowPublicationDisabled: playbackFollowPublicationDisabled,
            playbackFollowPublicationCount: playbackFollowPublicationCount,
            playbackFollowPublicationSuppressedCount: playbackFollowPublicationSuppressedCount,
            followPublishedCount: playbackFollowPublicationCount,
            followConsumedCount: playbackFollowConsumedCount,
            followDroppedCount: playbackFollowDroppedCount,
            followSuppressedCount: playbackFollowPublicationSuppressedCount,
            followUnresolvedPositionCount: playbackFollowUnresolvedPositionCount,
            followLastPublishedOrder: playbackFollowLastPublishedPosition?.position.orderIndex,
            followLastPublishedRow: playbackFollowLastPublishedPosition?.position.rowIndex,
            followLastPublishedTick: playbackFollowLastPublishedPosition?.tickInRow,
            followLastConsumedOrder: playbackFollowLastConsumedPosition?.position.orderIndex,
            followLastConsumedRow: playbackFollowLastConsumedPosition?.position.rowIndex,
            followLastConsumedTick: playbackFollowLastConsumedPosition?.tickInRow,
            followSampleFrame: publishedPlaybackFollowPosition?.sampleTimeFrame ?? sampleTimePosition.cMixerSampleTimeFrame,
            followResolverFailureReason: effectiveFollowResolverFailureReason,
            followFreezeDetected: followFreezeDetected(sampleTimePosition: sampleTimePosition),
            directStartOffsetFrame: plannedRuntimeFrameOffset,
            resolverTimelineStartOrder: adapterEventPlan.plan?.diagnostics.requestedStartOrderIndex,
            resolverTimelineBaseFrame: plannedRuntimeFrameOffset,
            resolverMaxFrame: adapterEventPlan.plannedSongEndFrame,
            resolverEndReached: resolverEnded,
            channelCount: renderCore.config.channelCount,
            context: context,
            currentFrame: currentFrame,
            runtimeRenderedFrameCount: currentFrame,
            previousOrderIndex: transition?.previousContext?.orderIndex,
            previousPatternIndex: transition?.previousContext?.patternIndex,
            previousRowIndex: transition?.previousContext?.rowIndex,
            nextOrderIndex: transition?.nextContext?.orderIndex,
            nextPatternIndex: transition?.nextContext?.patternIndex,
            nextRowIndex: transition?.nextContext?.rowIndex,
            transitionPhase: transition?.phase,
            transitionRuntimeFrame: transition?.runtimeFrame,
            cMixerCallSucceeded: nil,
            reason: reason
        )
        traceWriter.record(event)
    }

    @discardableResult
    private func recordSimpleRuntimeFallbackIfNeeded() -> String? {
        guard !adapterEventPlan.generated else {
            return nil
        }
        eventCounters.fallbackToSimpleRuntimeEventCount &+= 1
        return "adapter_plan_unavailable"
    }

    private func recordRuntimeEvent(
        action: String,
        context: AudioRuntimeTraceContext?,
        targetScope: String,
        targetedAllVoices: Bool = false,
        snapshotBefore: RuntimeCMixerRenderSnapshot? = nil,
        snapshot: RuntimeCMixerRenderSnapshot,
        succeeded: Bool?,
        stoppedVoiceCount: Int? = nil,
        rampedVoiceCount: Int? = nil,
        replacementRampFrames: Int? = nil,
        replacementVoicesOverlap: Bool? = nil,
        replacementOldVoiceState: RuntimeCMixerReplacementVoiceState? = nil,
        replacementRampStartState: RuntimeCMixerReplacementVoiceState? = nil,
        replacementRampTargetGain: Float? = nil,
        replacementNewVoiceIndex: Int? = nil,
        replacementNewVoiceChannelTag: Int? = nil,
        replacementGainPanAppliedBeforeRamp: Bool? = nil,
        replacementStepAppliedBeforeRamp: Bool? = nil,
        replacementKeyOffAppliedBeforeRamp: Bool? = nil,
        replacementFadeoutAppliedBeforeRamp: Bool? = nil,
        targetVoiceIndex: Int? = nil,
        gainBefore: Float? = nil,
        gainAfter: Float? = nil,
        panBefore: Float? = nil,
        panAfter: Float? = nil,
        sampleStepBefore: Double? = nil,
        sampleStepAfter: Double? = nil,
        updateDisposition: String? = nil,
        updateType: String? = nil,
        updateEpsilon: Double? = nil,
        gainRequested: Float? = nil,
        panRequested: Float? = nil,
        sampleStepRequested: Double? = nil,
        gainDelta: Double? = nil,
        panDelta: Double? = nil,
        sampleStepDelta: Double? = nil,
        gainUpdateStatus: String? = nil,
        panUpdateStatus: String? = nil,
        sampleStepUpdateStatus: String? = nil,
        runtimeEventSource: String? = nil,
        adapterEventCategory: String? = nil,
        adapterPlanGenerationMS: Double? = nil,
        eventTiming: RuntimeCMixerEventTimingTraceFields? = nil,
        transition: RuntimeCMixerTransitionTraceFields? = nil,
        runtimeEventFallbackReason: String? = nil,
        publishedPlaybackFollowPosition: PlaybackFollowPosition? = nil,
        playbackFollowPublicationDisabled: Bool? = nil,
        followResolverFailureReason: String? = nil,
        captureWriteSucceeded: Bool? = nil,
        captureWriteError: String? = nil,
        reason: String?
    ) {
        guard traceWriter.isEnabled else {
            return
        }
        let sampleTimePosition = sampleTimePositionTraceFields(
            context: context,
            snapshot: snapshot,
            isRowTransition: action.hasPrefix("row_transition") || eventTiming?.runtimeEventCategory == "row_transition"
        )
        let publishedPlannedFrame = publishedPlaybackFollowPosition.flatMap { plannedFrame(for: $0) }
        let publishedPlannedPosition = publishedPlaybackFollowPosition.flatMap { plannedPosition(for: $0) }
        let playbackEnginePlannedPosition = context.flatMap { plannedPosition(for: $0) }
        let playbackEnginePlannedFrame = context.flatMap { adapterEventPlan.plannedFrame(matching: $0) }
        let publishedToCMixerFrameDelta = publishedPlannedFrame.flatMap { publishedFrame in
            sampleTimePosition.cMixerSampleTimeFrame.map { $0 - publishedFrame }
        }
        let publishedToCMixerRowDelta = publishedPlannedPosition.flatMap { publishedPosition in
            sampleTimePosition.cMixerSampleTimeSyntheticRow.map { $0 - publishedPosition.syntheticRow }
        }
        let playbackEngineToPublishedFrameDelta = publishedPlannedFrame.flatMap { publishedFrame in
            playbackEnginePlannedFrame.map { publishedFrame - $0 }
        }
        let playbackEngineToPublishedRowDelta = publishedPlannedPosition.flatMap { publishedPosition in
            playbackEnginePlannedPosition.map { publishedPosition.syntheticRow - $0.syntheticRow }
        }
        let effectiveFollowResolverFailureReason = followResolverFailureReason ?? playbackFollowLastResolverFailureReason
        let resolverEnded = sampleTimePosition.cMixerSampleTimePositionStatus == "at_or_after_end" ||
            publishedPlaybackFollowPosition?.sampleTimeStatus == "at_or_after_end"
        let lifecycleSnapshot = snapshotBefore ?? snapshot
        let plannedSongEndFrame = adapterEventPlan.plannedSongEndFrame ?? lifecycleSnapshot.plannedSongEndFrame ?? snapshot.plannedSongEndFrame
        let plannedSongEndRuntimeFrame = lifecycleSnapshot.plannedSongEndRuntimeFrame ?? snapshot.plannedSongEndRuntimeFrame
        let runtimeFrameAtPlannedSongEnd = lifecycleSnapshot.runtimeFrameAtPlannedSongEnd ?? snapshot.runtimeFrameAtPlannedSongEnd
        let songEndStopFrame = lifecycleSnapshot.songEndStopFrame ?? snapshot.songEndStopFrame
        let songEndStopRuntimeFrame = lifecycleSnapshot.songEndStopRuntimeFrame ?? snapshot.songEndStopRuntimeFrame
        let runtimeFrameAtSongEndTailStop = lifecycleSnapshot.runtimeFrameAtSongEndTailStop ?? snapshot.runtimeFrameAtSongEndTailStop
        let stopReason = normalizedStopReason(action: action, reason: reason, snapshot: snapshot, snapshotBefore: snapshotBefore)
        let audioGraph = audioGraphDiagnostics(snapshot: snapshot)
        let audioGraphChanges = updateAudioGraphChangeCounters(audioGraph)
        let event = RuntimeCMixerTraceEvent(
            runtimeAction: action,
            runtimeAudioBackend: runtimeAudioBackend.diagnosticName,
            runtimeEventSource: runtimeEventSource,
            adapterPlanGenerated: adapterEventPlan.generated,
            adapterPlanGenerationMS: adapterPlanGenerationMS,
            plannedEventCount: adapterEventPlan.plannedEventCount,
            consumedPlannedEventCount: nativeLoopSession?.scope.transportKind == .finiteSong ? nil :
                Int(min(nativeLoopSession?.acknowledgedRawUniqueEventCount ??
                    eventCounters.consumedPlannedEventCount, UInt64(Int.max))),
            skippedUnmatchedPlannedEventCount: Int(min(eventCounters.skippedUnmatchedPlannedEventCount, UInt64(Int.max))),
            runtimeRowOrderMapping: runtimeRowOrderMapping(for: context),
            adapterEventCategory: adapterEventCategory,
            adapterEventCategoriesConsumed: consumedAdapterEventCategories.sorted(),
            runtimeEventCategory: eventTiming?.runtimeEventCategory,
            plannedEventID: eventTiming?.plannedEventID,
            plannedSourceOrderIndex: eventTiming?.plannedSourceOrderIndex,
            plannedSourcePatternIndex: eventTiming?.plannedSourcePatternIndex,
            plannedSourceRowIndex: eventTiming?.plannedSourceRowIndex,
            plannedSourceTickInRow: eventTiming?.plannedSourceTickInRow,
            plannedSourceChannelIndex: eventTiming?.plannedSourceChannelIndex,
            plannedEventFrame: eventTiming?.plannedEventFrame,
            plannedRuntimeFrame: eventTiming?.plannedRuntimeFrame,
            plannedRuntimeFrameOffset: eventTiming?.plannedRuntimeFrameOffset,
            runtimeApplicationFrame: eventTiming?.runtimeApplicationFrame,
            eventFrameDelta: eventTiming?.eventFrameDelta,
            eventApplicationTiming: eventTiming?.eventApplicationTiming,
            eventAppliedFrame: eventTiming?.eventAppliedFrame,
            inCallbackOffset: eventTiming?.inCallbackOffset,
            plannedVsAppliedDelta: eventTiming?.plannedVsAppliedDelta,
            sameFrameBurstSize: eventTiming?.sameFrameBurstSize,
            sameFrameBurstID: eventTiming?.sameFrameBurst?.id,
            sameFrameBurstEventOrdinal: eventTiming?.sameFrameBurst?.eventOrdinal,
            sameFrameBurstCategories: eventTiming?.sameFrameBurst?.categories,
            sameFrameBurstAffectedChannels: eventTiming?.sameFrameBurst?.affectedChannels,
            sameFrameBurstNoteTriggerCount: eventTiming?.sameFrameBurst?.noteTriggerCount,
            sameFrameBurstReplacementRampCount: eventTiming?.sameFrameBurst?.replacementRampCount,
            sameFrameBurstGainPanUpdateCount: eventTiming?.sameFrameBurst?.gainPanUpdateCount,
            sameFrameBurstStepUpdateCount: eventTiming?.sameFrameBurst?.stepUpdateCount,
            sameFrameBurstNoteCutCount: eventTiming?.sameFrameBurst?.noteCutCount,
            sameFrameBurstKeyOffCount: eventTiming?.sameFrameBurst?.keyOffCount,
            sameFrameBurstGlobalVolumeUpdateCount: eventTiming?.sameFrameBurst?.globalVolumeUpdateCount,
            sameFrameBurstActiveVoiceCountBefore: eventTiming?.sameFrameBurst?.activeVoiceCountBefore,
            sameFrameBurstActiveVoiceCountAfter: eventTiming?.sameFrameBurst?.activeVoiceCountAfter,
            sameFrameBurstLoadedVoiceCountBefore: eventTiming?.sameFrameBurst?.loadedVoiceCountBefore,
            sameFrameBurstLoadedVoiceCountAfter: eventTiming?.sameFrameBurst?.loadedVoiceCountAfter,
            sameFrameBurstVoicesEnteringRampDown: eventTiming?.sameFrameBurst?.voicesEnteringRampDown,
            sameFrameBurstVoicesCompletingRampDown: eventTiming?.sameFrameBurst?.voicesCompletingRampDown,
            sameFrameBurstNewVoicesStarted: eventTiming?.sameFrameBurst?.newVoicesStarted,
            sameFrameBurstSustainedVoicesCarried: eventTiming?.sameFrameBurst?.sustainedVoicesCarried,
            sameFrameBurstAtOrderStart: eventTiming?.sameFrameBurst?.atOrderStart,
            sameFrameBurstAtRowTransition: eventTiming?.sameFrameBurst?.atRowTransition,
            adapterActiveEventIndex: eventTiming?.adapterActiveEventIndex,
            adapterCurrentEventIndexBefore: eventTiming?.adapterCurrentEventIndexBefore,
            adapterCurrentEventIndexAfter: eventTiming?.adapterCurrentEventIndexAfter,
            adapterChannelAssociationRetained: eventTiming?.adapterChannelAssociationRetained,
            adapterSustainedVoiceUpdate: eventTiming?.adapterSustainedVoiceUpdate,
            maxPlannedVsAppliedDelta: snapshot.maxPlannedVsAppliedDelta,
            appliedPlannedEventCount: snapshot.appliedPlannedEventCount,
            exactFrameAppliedEventCount: snapshot.exactFrameAppliedEventCount,
            callbackBoundaryAppliedEventCount: snapshot.callbackBoundaryAppliedEventCount,
            latePlannedEventCount: snapshot.latePlannedEventCount,
            fallbackToSimpleRuntimeEventCount: eventCounters.fallbackToSimpleRuntimeEventCount,
            runtimeEventFallbackReason: runtimeEventFallbackReason,
            runtimeOutputHostType: runtimeAudioBackend.runtimeOutputHostType,
            runtimeOutputHostRunning: coreAudioOutputHost.isRunning,
            runtimeOutputHostStartCount: runtimeOutputHostStartCount,
            runtimeOutputHostPrepareStatus: coreAudioOutputHost.lastPrepareStatus.map(Int.init),
            runtimeOutputHostInitializeStatus: coreAudioOutputHost.lastInitializeStatus.map(Int.init),
            runtimeOutputHostStartStatus: coreAudioOutputHost.lastStartStatus.map(Int.init),
            runtimeOutputHostStopStatus: coreAudioOutputHost.lastStopStatus.map(Int.init),
            runtimeOutputHostLastErrorStatus: coreAudioOutputHost.lastErrorStatus.map(Int.init),
            sampleRate: snapshot.sampleRate,
            selectedRuntimeSampleRate: runtimeSampleRateSelection?.sampleRate ?? snapshot.sampleRate,
            cMixerRuntimeSampleRate: snapshot.sampleRate,
            runtimeSampleRatePolicy: runtimeSampleRateSelection?.policy,
            runtimeSampleRateSource: runtimeSampleRateSelection?.source,
            runtimeSampleRateConfigurationWarning: runtimeSampleRateSelection?.configurationWarning,
            cMixerRenderSampleRate: audioGraph.cMixerRenderSampleRate,
            cMixerRenderChannelCount: audioGraph.cMixerRenderChannelCount,
            audioHardwareNominalSampleRate: audioGraph.hardwareNominalSampleRate,
            audioHardwareDeviceID: audioGraph.outputDeviceID,
            audioHardwareDeviceUIDHash: audioGraph.outputDeviceUIDHash,
            audioOutputRouteLabel: audioGraph.routeLabel,
            audioHardwareIOBufferFrameSize: audioGraph.hardwareIOBufferFrameSize,
            audioHardwareIOBufferDuration: audioGraph.hardwareIOBufferDuration,
            audioHardwareLatencyFrames: audioGraph.hardwareLatencyFrames,
            audioHardwareLatencyDuration: audioGraph.hardwareLatencyDuration,
            audioHardwareSafetyOffsetFrames: audioGraph.hardwareSafetyOffsetFrames,
            audioHardwareSafetyOffsetDuration: audioGraph.hardwareSafetyOffsetDuration,
            audioHardwareTransportType: audioGraph.hardwareTransportType,
            audioHardwareTransportTypeName: audioGraph.hardwareTransportTypeName,
            audioGraphFormatChangeCount: audioGraphFormatChangeCount,
            audioOutputRouteChangeCount: audioOutputRouteChangeCount,
            audioGraphFormatChanged: audioGraphChanges.formatChanged,
            audioOutputRouteChanged: audioGraphChanges.routeChanged,
            audioOutputDeviceChanged: audioGraphChanges.outputDeviceChanged,
            audioOutputSampleRateChanged: audioGraphChanges.outputSampleRateChanged,
            audioOutputChannelCountChanged: audioGraphChanges.outputChannelCountChanged,
            audioHardwareIOBufferDurationChanged: audioGraphChanges.hardwareIOBufferDurationChanged,
            audioFormatConversionLikely: audioGraph.formatConversionLikely,
            runtimeCaptureMatchesHardwareSampleRate: audioGraph.captureMatchesHardwareSampleRate,
            cMixerRenderedFrames: sampleTimePosition.cMixerRenderedFrames,
            cMixerPlaybackSeconds: sampleTimePosition.cMixerPlaybackSeconds,
            cMixerRenderedFramesBeforeClear: action == "c_mixer_clear_all" ? snapshotBefore?.currentFrame : nil,
            cMixerPlaybackSecondsBeforeClear: action == "c_mixer_clear_all"
                ? seconds(frame: snapshotBefore?.currentFrame, sampleRate: snapshotBefore?.sampleRate ?? snapshot.sampleRate)
                : nil,
            plannedSongEndFrame: plannedSongEndFrame,
            plannedSongEndSeconds: seconds(frame: plannedSongEndFrame, sampleRate: snapshot.sampleRate),
            plannedSongEndRuntimeFrame: plannedSongEndRuntimeFrame,
            plannedSongEndRuntimeSeconds: seconds(frame: plannedSongEndRuntimeFrame, sampleRate: snapshot.sampleRate),
            runtimeFrameAtPlannedSongEnd: runtimeFrameAtPlannedSongEnd,
            runtimeSecondsAtPlannedSongEnd: seconds(frame: runtimeFrameAtPlannedSongEnd, sampleRate: snapshot.sampleRate),
            runtimeTailSeconds: lifecycleSnapshot.runtimeTailSeconds,
            runtimeTailFrames: lifecycleSnapshot.runtimeTailFrames,
            runtimeTailPolicy: lifecycleSnapshot.runtimeTailPolicy,
            runtimeTailConfigurationWarning: lifecycleSnapshot.runtimeTailConfigurationWarning,
            songEndStopFrame: songEndStopFrame,
            songEndStopSeconds: seconds(frame: songEndStopFrame, sampleRate: snapshot.sampleRate),
            songEndStopRuntimeFrame: songEndStopRuntimeFrame,
            songEndStopRuntimeSeconds: seconds(frame: songEndStopRuntimeFrame, sampleRate: snapshot.sampleRate),
            runtimeFrameAtSongEndTailStop: runtimeFrameAtSongEndTailStop,
            runtimeSecondsAtSongEndTailStop: seconds(frame: runtimeFrameAtSongEndTailStop, sampleRate: snapshot.sampleRate),
            eventQueueExhausted: snapshot.eventQueueExhausted,
            eventQueueExhaustedFrame: snapshot.eventQueueExhaustedFrame,
            eventQueueExhaustedSeconds: seconds(frame: snapshot.eventQueueExhaustedFrame, sampleRate: snapshot.sampleRate),
            activeVoiceCountAtPlannedSongEnd: lifecycleSnapshot.activeVoiceCountAtPlannedSongEnd ?? snapshot.activeVoiceCountAtPlannedSongEnd,
            loadedVoiceCountAtPlannedSongEnd: lifecycleSnapshot.loadedVoiceCountAtPlannedSongEnd ?? snapshot.loadedVoiceCountAtPlannedSongEnd,
            activeVoiceCountAtTailStop: lifecycleSnapshot.activeVoiceCountAtTailStop ?? snapshot.activeVoiceCountAtTailStop,
            loadedVoiceCountAtTailStop: lifecycleSnapshot.loadedVoiceCountAtTailStop ?? snapshot.loadedVoiceCountAtTailStop,
            activeVoiceCountAfterPlannedSongEnd: snapshot.activeVoiceCountAfterPlannedSongEnd,
            loadedVoiceCountAfterPlannedSongEnd: snapshot.loadedVoiceCountAfterPlannedSongEnd,
            outputContinuesAfterPlannedSongEnd: snapshot.outputContinuesAfterPlannedSongEnd,
            finalSustainedVoicesContinueAfterPlannedSongEnd: snapshot.finalSustainedVoicesContinueAfterPlannedSongEnd,
            captureSeconds: snapshot.capture.seconds,
            captureEndFrame: snapshot.capture.frameLimit,
            captureTruncated: snapshot.capture.truncated,
            captureCapTriggeredPlaybackStop: lifecycleSnapshot.captureCapTriggeredPlaybackStop,
            stopReason: stopReason,
            cMixerSampleTimeFrame: sampleTimePosition.cMixerSampleTimeFrame,
            cMixerSampleTimePositionStatus: sampleTimePosition.cMixerSampleTimePositionStatus,
            cMixerSampleTimeOrderIndex: sampleTimePosition.cMixerSampleTimeOrderIndex,
            cMixerSampleTimePatternIndex: sampleTimePosition.cMixerSampleTimePatternIndex,
            cMixerSampleTimeRowIndex: sampleTimePosition.cMixerSampleTimeRowIndex,
            cMixerSampleTimeTickInRow: sampleTimePosition.cMixerSampleTimeTickInRow,
            playbackEngineOrderIndex: sampleTimePosition.playbackEngineOrderIndex,
            playbackEnginePatternIndex: sampleTimePosition.playbackEnginePatternIndex,
            playbackEngineRowIndex: sampleTimePosition.playbackEngineRowIndex,
            playbackEngineTickInRow: sampleTimePosition.playbackEngineTickInRow,
            playbackEngineToCMixerFrameDelta: sampleTimePosition.playbackEngineToCMixerFrameDelta,
            playbackEngineToCMixerPositionMismatch: sampleTimePosition.playbackEngineToCMixerPositionMismatch,
            rowTransitionDeltaCategory: sampleTimePosition.rowTransitionDeltaCategory,
            publishedPlaybackFollowPositionSource: publishedPlaybackFollowPosition?.source.rawValue,
            publishedPlaybackFollowOrderIndex: publishedPlaybackFollowPosition?.position.orderIndex,
            publishedPlaybackFollowPatternIndex: publishedPlaybackFollowPosition?.position.patternIndex,
            publishedPlaybackFollowRowIndex: publishedPlaybackFollowPosition?.position.rowIndex,
            publishedPlaybackFollowTickInRow: publishedPlaybackFollowPosition?.tickInRow,
            publishedPlaybackFollowSampleTimeFrame: publishedPlannedFrame,
            publishedPlaybackFollowPositionStatus: publishedPlaybackFollowPosition?.sampleTimeStatus ?? publishedPlannedPosition?.status,
            publishedPlaybackFollowSyntheticRow: publishedPlannedPosition?.syntheticRow ?? publishedPlaybackFollowPosition?.syntheticRow,
            publishedPlaybackFollowToCMixerFrameDelta: publishedToCMixerFrameDelta,
            publishedPlaybackFollowToCMixerRowDelta: publishedToCMixerRowDelta,
            playbackEngineToPublishedPlaybackFollowFrameDelta: playbackEngineToPublishedFrameDelta,
            playbackEngineToPublishedPlaybackFollowRowDelta: playbackEngineToPublishedRowDelta,
            playbackFollowPublicationDisabled: playbackFollowPublicationDisabled,
            playbackFollowPublicationCount: playbackFollowPublicationCount,
            playbackFollowPublicationSuppressedCount: playbackFollowPublicationSuppressedCount,
            followPublishedCount: playbackFollowPublicationCount,
            followConsumedCount: playbackFollowConsumedCount,
            followDroppedCount: playbackFollowDroppedCount,
            followSuppressedCount: playbackFollowPublicationSuppressedCount,
            followUnresolvedPositionCount: playbackFollowUnresolvedPositionCount,
            followLastPublishedOrder: playbackFollowLastPublishedPosition?.position.orderIndex,
            followLastPublishedRow: playbackFollowLastPublishedPosition?.position.rowIndex,
            followLastPublishedTick: playbackFollowLastPublishedPosition?.tickInRow,
            followLastConsumedOrder: playbackFollowLastConsumedPosition?.position.orderIndex,
            followLastConsumedRow: playbackFollowLastConsumedPosition?.position.rowIndex,
            followLastConsumedTick: playbackFollowLastConsumedPosition?.tickInRow,
            followSampleFrame: publishedPlaybackFollowPosition?.sampleTimeFrame ?? sampleTimePosition.cMixerSampleTimeFrame,
            followResolverFailureReason: effectiveFollowResolverFailureReason,
            followFreezeDetected: followFreezeDetected(sampleTimePosition: sampleTimePosition),
            directStartOffsetFrame: plannedRuntimeFrameOffset,
            resolverTimelineStartOrder: adapterEventPlan.plan?.diagnostics.requestedStartOrderIndex,
            resolverTimelineBaseFrame: plannedRuntimeFrameOffset,
            resolverMaxFrame: adapterEventPlan.plannedSongEndFrame,
            resolverEndReached: resolverEnded,
            channelCount: snapshot.channelCount,
            context: context,
            targetScope: targetScope,
            targetedAllVoices: targetedAllVoices,
            activeVoiceCount: snapshot.activeVoiceCount,
            loadedVoiceCount: snapshot.loadedVoiceCount,
            activeVoiceCountBefore: snapshotBefore?.activeVoiceCount,
            activeVoiceCountAfter: snapshot.activeVoiceCount,
            loadedVoiceCountBefore: snapshotBefore?.loadedVoiceCount,
            loadedVoiceCountAfter: snapshot.loadedVoiceCount,
            stoppedVoiceCount: stoppedVoiceCount,
            rampedVoiceCount: rampedVoiceCount,
            replacementRampFrames: replacementRampFrames,
            replacementVoicesOverlap: replacementVoicesOverlap,
            replacementOldVoiceState: replacementOldVoiceState,
            replacementRampStartState: replacementRampStartState,
            replacementRampTargetGain: replacementRampTargetGain,
            replacementNewVoiceIndex: replacementNewVoiceIndex,
            replacementNewVoiceChannelTag: replacementNewVoiceChannelTag,
            replacementGainPanAppliedBeforeRamp: replacementGainPanAppliedBeforeRamp,
            replacementStepAppliedBeforeRamp: replacementStepAppliedBeforeRamp,
            replacementKeyOffAppliedBeforeRamp: replacementKeyOffAppliedBeforeRamp,
            replacementFadeoutAppliedBeforeRamp: replacementFadeoutAppliedBeforeRamp,
            targetVoiceIndex: targetVoiceIndex,
            gainBefore: gainBefore,
            gainAfter: gainAfter,
            panBefore: panBefore,
            panAfter: panAfter,
            sampleStepBefore: sampleStepBefore,
            sampleStepAfter: sampleStepAfter,
            updateDisposition: updateDisposition,
            updateType: updateType,
            updateEpsilon: updateEpsilon,
            gainRequested: gainRequested,
            panRequested: panRequested,
            sampleStepRequested: sampleStepRequested,
            gainDelta: gainDelta,
            panDelta: panDelta,
            sampleStepDelta: sampleStepDelta,
            gainUpdateStatus: gainUpdateStatus,
            panUpdateStatus: panUpdateStatus,
            sampleStepUpdateStatus: sampleStepUpdateStatus,
            currentFrame: snapshot.currentFrame,
            runtimeRenderedFrameCount: snapshot.renderedFrameCount,
            scheduledVoiceCount: snapshot.scheduledVoiceCount,
            eventQueueBacklogCount: snapshot.eventQueueBacklogCount,
            callbackIndex: eventTiming?.callbackIndex ?? snapshot.callbackIndex,
            callbackRequestedFrameCount: eventTiming?.callbackRequestedFrameCount ?? snapshot.callbackRequestedFrameCount,
            callbackStartFrame: eventTiming?.callbackStartFrame ?? snapshot.callbackStartFrame,
            callbackEndFrame: eventTiming?.callbackEndFrame ?? snapshot.callbackEndFrame,
            callbackDurationWarningThresholdMS: snapshot.callbackDurationWarningThresholdMS,
            callbackDurationMinMS: snapshot.callbackDurationMinMS,
            callbackDurationMaxMS: snapshot.callbackDurationMaxMS,
            callbackDurationAverageMS: snapshot.callbackDurationAverageMS,
            callbackMaxDurationMS: snapshot.callbackMaxDurationMS,
            callbackAvgDurationMS: snapshot.callbackAvgDurationMS,
            callbackDurationWarningCount: snapshot.callbackDurationWarningCount,
            callbackRenderQuantumDurationMS: snapshot.callbackRenderQuantumDurationMS,
            callbackRenderQuantumMinMS: snapshot.callbackRenderQuantumMinMS,
            callbackRenderQuantumMaxMS: snapshot.callbackRenderQuantumMaxMS,
            callbackOverRenderQuantumBudgetCount: snapshot.callbackOverRenderQuantumBudgetCount,
            callbackNearBudgetWarningCount: snapshot.callbackNearBudgetWarningCount,
            callbackIntervalMinMS: snapshot.callbackIntervalMinMS,
            callbackIntervalMaxMS: snapshot.callbackIntervalMaxMS,
            callbackIntervalLastMS: snapshot.callbackIntervalLastMS,
            callbackThreadIsMain: snapshot.callbackThreadIsMain,
            callbackThreadID: snapshot.callbackThreadID,
            callbackMainThreadDependencyDetected: snapshot.callbackMainThreadDependencyDetected,
            callbackAllocationWarning: snapshot.callbackAllocationWarning,
            callbackRealtimeSafeDiagnostics: snapshot.callbackRealtimeSafeDiagnostics,
            callbackDiagnosticDropCount: snapshot.callbackDiagnosticDropCount,
            callbackRingBufferCapacity: snapshot.callbackRingBufferCapacity,
            callbackLockWaitCount: snapshot.callbackLockWaitCount,
            callbackLockWaitDurationMS: snapshot.callbackLockWaitDurationMS,
            callbackLockFailureCount: snapshot.callbackLockFailureCount,
            callbackLockAttemptCount: snapshot.callbackLockAttemptCount,
            callbackTryLockFailureCount: snapshot.callbackTryLockFailureCount,
            callbackLockFailureAudioImpact: snapshot.callbackLockFailureAudioImpact,
            callbackRenderedFromStaleSnapshotCount: snapshot.callbackRenderedFromStaleSnapshotCount,
            callbackRenderedSilenceDueToUnavailableStateCount: snapshot.callbackRenderedSilenceDueToUnavailableStateCount,
            callbackSkippedDiagnosticsDueToLockCount: snapshot.callbackSkippedDiagnosticsDueToLockCount,
            callbackSkippedAudioDueToLockCount: snapshot.callbackSkippedAudioDueToLockCount,
            lifecycleChangeWhileRenderingCount: snapshot.lifecycleChangeWhileRenderingCount,
            audioUnitLifecycleCallWhileCallbackActiveCount: snapshot.audioUnitLifecycleCallWhileCallbackActiveCount,
            eventQueueProducerThreadID: snapshot.eventQueueProducerThreadID,
            eventQueueProducerThreadIsMain: snapshot.eventQueueProducerThreadIsMain,
            eventQueueConsumerThreadID: snapshot.eventQueueConsumerThreadID,
            eventQueueConsumerThreadIsMain: snapshot.eventQueueConsumerThreadIsMain,
            runtimeMinimalCallbackMode: snapshot.runtimeMinimalCallbackMode,
            outputBufferCopyAttemptCount: snapshot.outputBufferCopyAttemptCount,
            outputBufferCopyFailureCount: snapshot.outputBufferCopyFailureCount,
            outputBufferCopyLastSucceeded: snapshot.outputBufferCopyLastSucceeded,
            outputBufferCopyLayout: snapshot.outputBufferCopyLayout,
            outputBufferCopyRequestedFrameCount: snapshot.outputBufferCopyRequestedFrameCount,
            outputBufferCopySourceChannelCount: snapshot.outputBufferCopySourceChannelCount,
            outputBufferCopyOutputBufferCount: snapshot.outputBufferCopyOutputBufferCount,
            outputBufferCopyOutputChannelCount: snapshot.outputBufferCopyOutputChannelCount,
            outputBufferCopyCopiedFrameCount: snapshot.outputBufferCopyCopiedFrameCount,
            outputBufferCopyCopiedSampleCount: snapshot.outputBufferCopyCopiedSampleCount,
            outputBufferCopyExpectedSampleCount: snapshot.outputBufferCopyExpectedSampleCount,
            outputBufferCopyFilledRequestedFrames: snapshot.outputBufferCopyFilledRequestedFrames,
            outputBufferCopyChannelCountMatches: snapshot.outputBufferCopyChannelCountMatches,
            outputBufferCopyPartialCopy: snapshot.outputBufferCopyPartialCopy,
            outputBufferCopyScratchHash: snapshot.outputBufferCopyScratchHash,
            outputBufferCopyCaptureHash: snapshot.outputBufferCopyCaptureHash,
            outputBufferCopyOutputHash: snapshot.outputBufferCopyOutputHash,
            outputBufferCopyScratchCaptureHashMatches: snapshot.outputBufferCopyScratchCaptureHashMatches,
            outputBufferCopyScratchOutputHashMatches: snapshot.outputBufferCopyScratchOutputHashMatches,
            renderCallbackCount: snapshot.renderCallbackCount,
            renderCallCount: snapshot.renderCallCount,
            successfulRenderCount: snapshot.successfulRenderCount,
            failedRenderCount: snapshot.failedRenderCount,
            requestedFrameCount: snapshot.requestedFrameCount,
            cumulativeRequestedFrameCount: snapshot.cumulativeRequestedFrameCount,
            renderedFrameCount: snapshot.renderedFrameCount,
            renderFrameCount: snapshot.lastRequestedFrameCount,
            minRequestedFrameCount: snapshot.minRequestedFrameCount,
            maxRequestedFrameCount: snapshot.maxRequestedFrameCount,
            lastRequestedFrameCount: snapshot.lastRequestedFrameCount,
            lastRenderedFrameCount: snapshot.lastRenderedFrameCount,
            lastRenderSucceeded: snapshot.lastRenderSucceeded,
            zeroFillCount: snapshot.zeroFillCount,
            underrunCount: snapshot.underrunCount,
            silentOutputCallbackCount: snapshot.silentOutputCallbackCount,
            unexpectedSilentOutputCount: snapshot.unexpectedSilentOutputCount,
            outputPeak: snapshot.outputPeak,
            outputRMS: snapshot.outputRMS,
            lastOutputPeak: snapshot.lastOutputPeak,
            lastOutputRMS: snapshot.lastOutputRMS,
            outputDiscontinuityThreshold: snapshot.outputDiscontinuityThreshold,
            outputDiscontinuityCount: snapshot.outputDiscontinuityCount,
            outputDiscontinuityThresholdCounts: snapshot.outputDiscontinuityThresholdCounts,
            maxOutputAdjacentSampleJump: snapshot.maxOutputAdjacentSampleJump,
            topOutputAdjacentSampleJumps: snapshot.topOutputAdjacentSampleJumps,
            lastOutputDiscontinuitySampleJump: snapshot.lastOutputDiscontinuitySampleJump,
            lastOutputDiscontinuityCallbackIndex: snapshot.lastOutputDiscontinuityCallbackIndex,
            lastOutputDiscontinuityRuntimeFrame: snapshot.lastOutputDiscontinuityRuntimeFrame,
            lastOutputDiscontinuityFrameOffset: snapshot.lastOutputDiscontinuityFrameOffset,
            lastOutputDiscontinuityChannelIndex: snapshot.lastOutputDiscontinuityChannelIndex,
            outputPeakWarningThreshold: snapshot.outputPeakWarningThreshold,
            outputPeakWarningSampleCount: snapshot.outputPeakWarningSampleCount,
            topOutputPeaks: snapshot.topOutputPeaks,
            overrangeSampleCount: snapshot.overrangeSampleCount,
            clippingSampleCount: snapshot.clippingSampleCount,
            clippingDetected: snapshot.clippingDetected,
            runtimeOutputGain: snapshot.runtimeOutputGain,
            runtimeHeadroomPolicy: snapshot.runtimeHeadroomPolicy,
            runtimeGainPolicyLabel: snapshot.runtimeHeadroomPolicy,
            runtimeDefaultHeadroomDB: snapshot.runtimeDefaultHeadroomDB,
            runtimeGainPolicySource: snapshot.runtimeGainPolicySource,
            runtimeGainPolicyIsEnvironmentOverride: snapshot.runtimeGainPolicyIsEnvironmentOverride,
            runtimeAutoHeadroomEnabled: snapshot.runtimeAutoHeadroomEnabled,
            runtimeFixedHeadroomDB: snapshot.runtimeFixedHeadroomDB,
            runtimeGainConfigurationWarning: snapshot.runtimeGainConfigurationWarning,
            runtimeClippingRecommendation: snapshot.runtimeClippingRecommendation,
            runtimeUpdateEpsilon: snapshot.runtimeUpdateEpsilon,
            runtimeUpdateEpsilonPolicy: snapshot.runtimeUpdateEpsilonPolicy,
            runtimeUpdateEpsilonConfigurationWarning: snapshot.runtimeUpdateEpsilonConfigurationWarning,
            runtimeCaptureEnabled: snapshot.capture.enabled,
            runtimeCapturePathName: snapshot.capture.pathName,
            runtimeCaptureSampleRate: snapshot.capture.sampleRate,
            runtimeCaptureChannelCount: snapshot.capture.channelCount,
            runtimeCaptureSeconds: snapshot.capture.seconds,
            runtimeCaptureFrameLimit: snapshot.capture.frameLimit,
            runtimeCapturedFrameCount: snapshot.capture.capturedFrameCount,
            runtimeCaptureDurationSeconds: snapshot.capture.durationSeconds,
            runtimeCaptureTruncated: snapshot.capture.truncated,
            runtimeCaptureOutputPeak: snapshot.capture.outputPeak,
            runtimeCaptureOutputRMS: snapshot.capture.outputRMS,
            runtimeCaptureOverrangeSampleCount: snapshot.capture.overrangeSampleCount,
            runtimeCaptureClippingSampleCount: snapshot.capture.clippingSampleCount,
            runtimeCaptureWriteSucceeded: captureWriteSucceeded,
            runtimeCaptureWriteError: captureWriteError,
            runtimeCaptureConfigurationWarning: snapshot.capture.configurationWarning,
            cMixerAddVoiceCount: eventCounters.cMixerAddVoiceCount,
            gainPanUpdateCount: eventCounters.gainPanUpdateCount,
            stepUpdateCount: eventCounters.stepUpdateCount,
            updateSuppressedEpsilonGainCount: eventCounters.updateSuppressedEpsilonGainCount,
            updateSuppressedEpsilonPanCount: eventCounters.updateSuppressedEpsilonPanCount,
            updateSuppressedEpsilonStepCount: eventCounters.updateSuppressedEpsilonStepCount,
            updateSuppressedNoChangeCount: eventCounters.updateSuppressedNoChangeCount,
            updateAppliedAfterEpsilonFilterCount: eventCounters.updateAppliedAfterEpsilonFilterCount,
            stopChannelCount: eventCounters.stopChannelCount,
            replacementRampCount: eventCounters.replacementRampCount,
            clearAllCount: eventCounters.clearAllCount,
            rampingOutVoiceCount: snapshot.rampingOutVoiceCount,
            rampDownStartCount: snapshot.rampDownStartCount,
            rampDownCompletionCount: snapshot.rampDownCompletionCount,
            abruptRampDownStopCount: snapshot.abruptRampDownStopCount,
            previousOrderIndex: transition?.previousContext?.orderIndex,
            previousPatternIndex: transition?.previousContext?.patternIndex,
            previousRowIndex: transition?.previousContext?.rowIndex,
            nextOrderIndex: transition?.nextContext?.orderIndex,
            nextPatternIndex: transition?.nextContext?.patternIndex,
            nextRowIndex: transition?.nextContext?.rowIndex,
            transitionPhase: transition?.phase,
            transitionRuntimeFrame: transition?.runtimeFrame,
            transitionReplacementRampCount: transition?.replacementRampCount,
            transitionUpdateCount: transition?.updateCount,
            cMixerCallSucceeded: succeeded,
            reason: reason
        )
        traceWriter.record(event)
        recordAudioGraphChangeEvents(
            graph: audioGraph,
            changes: audioGraphChanges,
            snapshot: snapshot,
            baseReason: reason
        )
    }

    private func recordAudioGraphChangeEvents(
        graph: RuntimeCMixerAudioGraphDiagnostics,
        changes: RuntimeCMixerAudioGraphChanges,
        snapshot: RuntimeCMixerRenderSnapshot,
        baseReason: String?
    ) {
        if changes.routeChanged {
            traceWriter.record(audioGraphChangeEvent(
                action: "audio_output_route_changed",
                graph: graph,
                changes: changes,
                snapshot: snapshot,
                reason: baseReason ?? "audio_output_route_changed"
            ))
        }
    }

    private func normalizedStopReason(
        action: String,
        reason: String?,
        snapshot: RuntimeCMixerRenderSnapshot,
        snapshotBefore: RuntimeCMixerRenderSnapshot?
    ) -> String? {
        if action == "capture_truncated" {
            return "capture_cap_only"
        }
        let lifecycleSnapshot = snapshotBefore ?? snapshot
        if lifecycleSnapshot.songEndTailStopReached {
            return "song_end_tail"
        }
        switch reason {
        case "debug_stop_after_seconds":
            return "debug_stop"
        case "runtime_song_end_tail", "planned_song_end":
            return "song_end_tail"
        case "transport_stop":
            return "user_stop"
        case "transport_pause", "transport_stop_all", "runtime_c_mixer_backend_reset", "runtime_c_mixer_engine_start_failed":
            return "transport_stop"
        case "runtime_capture_cap_stop":
            return "capture_cap_only"
        default:
            return nil
        }
    }

    private func audioGraphChangeEvent(
        action: String,
        graph: RuntimeCMixerAudioGraphDiagnostics,
        changes: RuntimeCMixerAudioGraphChanges,
        snapshot: RuntimeCMixerRenderSnapshot,
        reason: String
    ) -> RuntimeCMixerTraceEvent {
        RuntimeCMixerTraceEvent(
            runtimeAction: action,
            runtimeAudioBackend: runtimeAudioBackend.diagnosticName,
            runtimeEventCategory: "audio_graph_change",
            runtimeOutputHostType: runtimeAudioBackend.runtimeOutputHostType,
            runtimeOutputHostRunning: coreAudioOutputHost.isRunning,
            runtimeOutputHostStartCount: runtimeOutputHostStartCount,
            runtimeOutputHostPrepareStatus: coreAudioOutputHost.lastPrepareStatus.map(Int.init),
            runtimeOutputHostInitializeStatus: coreAudioOutputHost.lastInitializeStatus.map(Int.init),
            runtimeOutputHostStartStatus: coreAudioOutputHost.lastStartStatus.map(Int.init),
            runtimeOutputHostStopStatus: coreAudioOutputHost.lastStopStatus.map(Int.init),
            runtimeOutputHostLastErrorStatus: coreAudioOutputHost.lastErrorStatus.map(Int.init),
            sampleRate: snapshot.sampleRate,
            selectedRuntimeSampleRate: runtimeSampleRateSelection?.sampleRate ?? snapshot.sampleRate,
            cMixerRuntimeSampleRate: snapshot.sampleRate,
            runtimeSampleRatePolicy: runtimeSampleRateSelection?.policy,
            runtimeSampleRateSource: runtimeSampleRateSelection?.source,
            runtimeSampleRateConfigurationWarning: runtimeSampleRateSelection?.configurationWarning,
            cMixerRenderSampleRate: graph.cMixerRenderSampleRate,
            cMixerRenderChannelCount: graph.cMixerRenderChannelCount,
            audioHardwareNominalSampleRate: graph.hardwareNominalSampleRate,
            audioHardwareDeviceID: graph.outputDeviceID,
            audioHardwareDeviceUIDHash: graph.outputDeviceUIDHash,
            audioOutputRouteLabel: graph.routeLabel,
            audioHardwareIOBufferFrameSize: graph.hardwareIOBufferFrameSize,
            audioHardwareIOBufferDuration: graph.hardwareIOBufferDuration,
            audioHardwareLatencyFrames: graph.hardwareLatencyFrames,
            audioHardwareLatencyDuration: graph.hardwareLatencyDuration,
            audioHardwareSafetyOffsetFrames: graph.hardwareSafetyOffsetFrames,
            audioHardwareSafetyOffsetDuration: graph.hardwareSafetyOffsetDuration,
            audioHardwareTransportType: graph.hardwareTransportType,
            audioHardwareTransportTypeName: graph.hardwareTransportTypeName,
            audioGraphFormatChangeCount: audioGraphFormatChangeCount,
            audioOutputRouteChangeCount: audioOutputRouteChangeCount,
            audioGraphFormatChanged: changes.formatChanged,
            audioOutputRouteChanged: changes.routeChanged,
            audioOutputDeviceChanged: changes.outputDeviceChanged,
            audioOutputSampleRateChanged: changes.outputSampleRateChanged,
            audioOutputChannelCountChanged: changes.outputChannelCountChanged,
            audioHardwareIOBufferDurationChanged: changes.hardwareIOBufferDurationChanged,
            audioFormatConversionLikely: graph.formatConversionLikely,
            runtimeCaptureMatchesHardwareSampleRate: graph.captureMatchesHardwareSampleRate,
            cMixerRenderedFrames: snapshot.currentFrame,
            cMixerPlaybackSeconds: snapshot.sampleRate > 0 ? Double(snapshot.currentFrame) / snapshot.sampleRate : nil,
            channelCount: snapshot.channelCount,
            targetScope: "none",
            currentFrame: snapshot.currentFrame,
            runtimeRenderedFrameCount: snapshot.renderedFrameCount,
            callbackIndex: snapshot.callbackIndex,
            callbackRequestedFrameCount: snapshot.callbackRequestedFrameCount,
            callbackStartFrame: snapshot.callbackStartFrame,
            callbackEndFrame: snapshot.callbackEndFrame,
            renderCallbackCount: snapshot.renderCallbackCount,
            reason: reason
        )
    }

    private func contextWithFallbackChannel(
        _ context: AudioRuntimeTraceContext?,
        channel: Int
    ) -> AudioRuntimeTraceContext? {
        guard let context else {
            return AudioRuntimeTraceContext(channelIndex: channel)
        }
        guard context.channelIndex == nil else {
            return context
        }
        return AudioRuntimeTraceContext(
            orderIndex: context.orderIndex,
            patternIndex: context.patternIndex,
            rowIndex: context.rowIndex,
            tickInRow: context.tickInRow,
            channelIndex: channel,
            noteValue: context.noteValue,
            instrumentIndex: context.instrumentIndex,
            effectType: context.effectType,
            effectParam: context.effectParam,
            volumeColumn: context.volumeColumn,
            speed: context.speed,
            bpm: context.bpm,
            tickIndex: context.tickIndex
        )
    }

    private func traceContext(position: PlaybackPosition, tickInRow: Int) -> AudioRuntimeTraceContext {
        AudioRuntimeTraceContext(
            orderIndex: position.orderIndex,
            patternIndex: position.patternIndex,
            rowIndex: position.rowIndex,
            tickInRow: tickInRow
        )
    }

    private func runtimeRowOrderMapping(for context: AudioRuntimeTraceContext?) -> String? {
        guard let context,
              let orderIndex = context.orderIndex,
              let rowIndex = context.rowIndex else {
            return nil
        }
        let patternIndex = context.patternIndex.map(String.init) ?? "unknown"
        let tickInRow = context.tickInRow ?? 0
        return "order:\(orderIndex) pattern:\(patternIndex) row:\(rowIndex) tick:\(tickInRow)"
    }
}
