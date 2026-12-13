// Swift bridge over the C mixer core used by offline renders and the
// CoreAudio-hosted runtime C mixer path.
import Foundation
#if canImport(MixerCore)
import MixerCore
#endif

/// Immutable native birth inputs. Pointer lifetimes belong to the off-audio batch/generation owners.
struct CSoftwareMixerPreparedLoopBirth: @unchecked Sendable {
    let payload: OpaquePointer
    let loopMode: VTXCMixerLoopMode
    let loopStartFrame: UInt32
    let loopEndFrame: UInt32
    let initialSourceFrame: UInt32
    let gain: Float
    let pan: Float
    let playbackStep: Double
    let volumeEnvelope: UnsafePointer<VTXCMixerEnvelope>?
    let panEnvelope: UnsafePointer<VTXCMixerEnvelope>?
    var absoluteKeyOffFrame: UInt64?
    let fadeoutFrameDecrement: Float
    let sourceOnsetElapsedFrames: UInt32
}

/// Holds copied envelope points until their batch is acknowledged; C copies them at real birth.
private final class CSoftwareMixerPreparedLoopEnvelope {
    let pointer: UnsafePointer<VTXCMixerEnvelope>?
    private let native: UnsafeMutablePointer<VTXCMixerEnvelope>?
    private let points: UnsafeMutablePointer<VTXCMixerEnvelopePoint>?
    private let count: Int

    init(_ envelope: MixerEnvelope?) {
        guard let envelope, envelope.points.count <= Int(VTX_C_MIXER_MAX_ENVELOPE_POINTS) else {
            pointer = nil; native = nil; points = nil; count = 0
            return // Preserve existing nil/oversize-envelope disabling behavior.
        }
        count = envelope.points.count
        let allocated = count == 0 ? nil : UnsafeMutablePointer<VTXCMixerEnvelopePoint>.allocate(capacity: count)
        for (index, point) in envelope.points.enumerated() {
            allocated!.advanced(by: index).initialize(to: .init(
                position_frame: UInt32(clamping: point.positionFrame), value: point.value))
        }
        points = allocated
        let value = UnsafeMutablePointer<VTXCMixerEnvelope>.allocate(capacity: 1)
        value.initialize(to: .init(points: allocated.map { UnsafePointer($0) }, point_count: UInt32(count),
            sustain_enabled: envelope.sustainFrame == nil ? 0 : 1,
            sustain_frame: UInt32(clamping: envelope.sustainFrame ?? 0),
            loop_enabled: envelope.loopStartFrame == nil || envelope.loopEndFrame == nil ? 0 : 1,
            loop_start_frame: UInt32(clamping: envelope.loopStartFrame ?? 0),
            loop_end_frame: UInt32(clamping: envelope.loopEndFrame ?? 0)))
        native = value
        pointer = UnsafePointer(value)
    }

    deinit { // Only an off-audio owner may destroy this storage.
        if let native { native.deinitialize(count: 1); native.deallocate() }
        if let points { points.deinitialize(count: count); points.deallocate() }
    }
}

/// Prepares shared PCM and native envelope storage off audio using the existing C payload API.
/// The caller also retains cache for the entire Loop generation, through host quiescence and
/// native voice-pool reset. Batch acknowledgment alone does not end PCM voice/tail ownership.
final class CSoftwareMixerPreparedLoopBirthStorage: @unchecked Sendable {
    let birth: CSoftwareMixerPreparedLoopBirth
    private let cache: CSoftwareMixerSharedSamplePayloadCache
    private let volumeEnvelope: CSoftwareMixerPreparedLoopEnvelope?
    private let panEnvelope: CSoftwareMixerPreparedLoopEnvelope?

    init?(cache: CSoftwareMixerSharedSamplePayloadCache, sample: MixerSampleBuffer,
          gain: Float = 1, pan: Float = 0, playbackStep: Double = 1,
          loop: MixerSampleLoop = .none, initialSourceFrame: Int = 0,
          volumeEnvelope: MixerEnvelope? = nil, panEnvelope: MixerEnvelope? = nil,
          absoluteKeyOffFrame: Int? = nil, fadeoutFrameDecrement: Float = 0) {
        guard sample.frameCount > 0, sample.frameCount <= Int(UInt32.max),
              initialSourceFrame >= 0, initialSourceFrame < sample.frameCount,
              absoluteKeyOffFrame.map({ $0 >= 0 }) ?? true,
              let acquired = cache.acquirePayload(for: sample) else { return nil }
        let selectedLoop = loop.sanitized(sampleFrameCount: sample.frameCount)
        let preparedVolume = volumeEnvelope.map { CSoftwareMixerPreparedLoopEnvelope($0) }
        let preparedPan = panEnvelope.map { CSoftwareMixerPreparedLoopEnvelope($0) }
        self.cache = cache
        self.volumeEnvelope = preparedVolume
        self.panEnvelope = preparedPan
        birth = .init(payload: acquired.payload,
            loopMode: selectedLoop.mode == .forward ? VTX_C_MIXER_LOOP_FORWARD :
                (selectedLoop.mode == .pingPong ? VTX_C_MIXER_LOOP_PING_PONG : VTX_C_MIXER_LOOP_NONE),
            loopStartFrame: UInt32(selectedLoop.startFrame), loopEndFrame: UInt32(selectedLoop.endFrame),
            initialSourceFrame: UInt32(initialSourceFrame), gain: gain, pan: pan, playbackStep: playbackStep,
            volumeEnvelope: preparedVolume?.pointer, panEnvelope: preparedPan?.pointer,
            absoluteKeyOffFrame: absoluteKeyOffFrame.map { UInt64($0) },
            fadeoutFrameDecrement: fadeoutFrameDecrement.isFinite ? fadeoutFrameDecrement : 0,
            sourceOnsetElapsedFrames: 0)
    }
}

/// One synthetic frame-based envelope point for the C-backed offline mixer.
struct MixerEnvelopePoint: Equatable {
    let positionFrame: Int
    let value: Float

    init(positionFrame: Int, value: Float) {
        self.positionFrame = positionFrame
        self.value = value
    }
}

/// Synthetic offline envelope data copied into C-owned fixed voice storage.
///
/// Volume envelopes use values in `0.0...1.0`. Panning envelopes use the C mixer's
/// `-1.0...1.0` pan convention and act as a neutral-centered offset added to the
/// voice pan. Parsed volume envelopes are converted to this frame-based shape in
/// Swift before they reach the C-backed offline mixer.
struct MixerEnvelope: Equatable {
    let points: [MixerEnvelopePoint]
    let sustainFrame: Int?
    let loopStartFrame: Int?
    let loopEndFrame: Int?

    init(
        points: [MixerEnvelopePoint],
        sustainFrame: Int? = nil,
        loopStartFrame: Int? = nil,
        loopEndFrame: Int? = nil
    ) {
        self.points = points
        self.sustainFrame = sustainFrame.map { max(0, $0) }
        self.loopStartFrame = loopStartFrame.map { max(0, $0) }
        self.loopEndFrame = loopEndFrame.map { max(0, $0) }
    }
}

enum CSoftwareMixerScheduledVoiceRejectionReason: String, Equatable {
    case scheduledVoiceCapacity = "scheduled_voice_capacity"
    case invalidScheduledVoice = "invalid_scheduled_voice"
}

/// Native admission failures retain the C status values used by runtime diagnostics.
enum CSoftwareMixerVoiceAdmissionFailure: UInt32, Equatable {
    case invalidArgument = 1
    case voiceCapacity = 2
}

/// A failed admission never publishes the native output-slot value.
struct CSoftwareMixerVoiceAdmissionResult: Equatable {
    let voiceIndex: Int?
    let failure: CSoftwareMixerVoiceAdmissionFailure?

    init(nativeStatus: VTXCMixerStatus, voiceIndex: UInt32) {
        self.voiceIndex = nativeStatus == VTX_C_MIXER_STATUS_OK ? Int(voiceIndex) : nil
        failure = nativeStatus == VTX_C_MIXER_STATUS_OK ? nil
            : (nativeStatus == VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED ? .voiceCapacity : .invalidArgument)
    }
}

/// Independent, explicitly present carried-state resets; no sample or volume ownership changes.
struct MixerPlaybackReset: Equatable {
    var volumeEnvelope = false
    var panEnvelope = false
    var keyOn = false
    var fadeout = false

    var dimensions: UInt32 {
        (volumeEnvelope ? VTX_C_MIXER_RESET_VOLUME_ENVELOPE : 0) |
            (panEnvelope ? VTX_C_MIXER_RESET_PAN_ENVELOPE : 0) |
            (keyOn ? VTX_C_MIXER_RESET_KEY_ON : 0) |
            (fadeout ? VTX_C_MIXER_RESET_FADEOUT : 0)
    }
}

/// Preplanned state transitions on an existing voice, distinct from trigger and cut.
enum MixerPlaybackStateChange: Equatable {
    case reset(MixerPlaybackReset)
    case keyOff(fadeoutDecrement: Float)
}

enum CSoftwareMixerVoiceStateUpdateRejectionReason: String, Equatable {
    case voiceStateEventCapacity = "voice_state_event_capacity"
    case invalidVoiceStateUpdate = "invalid_voice_state_update"
}

struct CSoftwareMixerScheduledVoiceResult: Equatable {
    let voiceIndex: Int?
    let rejectionReason: CSoftwareMixerScheduledVoiceRejectionReason?

    var wasAccepted: Bool {
        voiceIndex != nil
    }
}

struct CSoftwareMixerVoiceStateUpdateResult: Equatable {
    let wasAccepted: Bool
    let rejectionReason: CSoftwareMixerVoiceStateUpdateRejectionReason?
}

enum CSoftwareMixerSamplePayloadUploadMode: Equatable {
    case defensiveSanitizingCopy
    case preSanitizedBulkCopy
    case sharedPreSanitizedCache
}

struct CSoftwareMixerSamplePayloadIdentity: Hashable {
    let storageAddress: UInt
    let frameCount: Int
}

struct CSoftwareMixerSamplePayloadUploadDiagnostics: Equatable {
    static let zero = CSoftwareMixerSamplePayloadUploadDiagnostics()

    private(set) var cMixerVoiceAddCount = 0
    private(set) var uploadCount = 0
    private(set) var approximateBytesCopied = 0
    private(set) var defensiveSanitizingUploadCount = 0
    private(set) var preSanitizedBulkCopyUploadCount = 0
    private(set) var sharedPayloadCreateCount = 0
    private(set) var sharedPayloadBytesAllocated = 0
    private(set) var sharedPayloadVoiceReferenceCount = 0
    private(set) var avoidedPerVoiceUploadCount = 0
    private(set) var avoidedPerVoiceUploadBytes = 0
    private(set) var uploadedSampleIdentities = Set<CSoftwareMixerSamplePayloadIdentity>()

    var uniqueSampleIdentityCount: Int {
        uploadedSampleIdentities.count
    }

    var duplicateUploadCount: Int {
        max(0, uploadCount - uniqueSampleIdentityCount)
    }

    mutating func recordAcceptedVoiceAdd(
        sampleFrameCount: Int,
        sampleIdentity: CSoftwareMixerSamplePayloadIdentity?,
        uploadMode: CSoftwareMixerSamplePayloadUploadMode,
        sharedPayloadWasCreated: Bool = false
    ) {
        cMixerVoiceAddCount = Self.incrementing(cMixerVoiceAddCount)
        let frameCount = max(0, sampleFrameCount)
        guard frameCount > 0 else {
            return
        }
        let (bytes, byteOverflow) = frameCount.multipliedReportingOverflow(by: MemoryLayout<Float>.size)
        let safeBytes = byteOverflow ? Int.max : bytes
        if let sampleIdentity {
            uploadedSampleIdentities.insert(sampleIdentity)
        }
        if uploadMode == .sharedPreSanitizedCache {
            sharedPayloadVoiceReferenceCount = Self.incrementing(sharedPayloadVoiceReferenceCount)
            if sharedPayloadWasCreated {
                uploadCount = Self.incrementing(uploadCount)
                approximateBytesCopied = Self.adding(approximateBytesCopied, safeBytes)
                preSanitizedBulkCopyUploadCount = Self.incrementing(preSanitizedBulkCopyUploadCount)
                sharedPayloadCreateCount = Self.incrementing(sharedPayloadCreateCount)
                sharedPayloadBytesAllocated = Self.adding(sharedPayloadBytesAllocated, safeBytes)
            } else {
                avoidedPerVoiceUploadCount = Self.incrementing(avoidedPerVoiceUploadCount)
                avoidedPerVoiceUploadBytes = Self.adding(avoidedPerVoiceUploadBytes, safeBytes)
            }
            return
        }
        uploadCount = Self.incrementing(uploadCount)
        approximateBytesCopied = Self.adding(approximateBytesCopied, safeBytes)
        if uploadMode == .defensiveSanitizingCopy {
            defensiveSanitizingUploadCount = Self.incrementing(defensiveSanitizingUploadCount)
        } else {
            preSanitizedBulkCopyUploadCount = Self.incrementing(preSanitizedBulkCopyUploadCount)
        }
    }

    private static func incrementing(_ count: Int) -> Int {
        let (next, overflow) = count.addingReportingOverflow(1)
        return overflow ? Int.max : next
    }

    private static func adding(_ count: Int, _ amount: Int) -> Int {
        let (next, overflow) = count.addingReportingOverflow(amount)
        return overflow ? Int.max : next
    }
}

/// Owns immutable C payload copies for one render session or runtime generation.
final class CSoftwareMixerSharedSamplePayloadCache {
    // PCM values retain only the Swift storage identity used as the key; C owns separate copies.
    private var entries = [CSoftwareMixerSamplePayloadIdentity: (pcm: [Float], payload: OpaquePointer)]()

    deinit {
        for entry in entries.values {
            precondition(
                vtx_c_mixer_shared_sample_payload_destroy(entry.payload, nil) == VTX_C_MIXER_STATUS_OK,
                "C shared sample cache outlived one of its voice references"
            )
        }
    }

    /// Attempts an immutable payload copy; native failure never creates a cache entry.
    func acquirePayload(for sample: MixerSampleBuffer) -> (payload: OpaquePointer, wasCreated: Bool)? {
        precondition(sample.frameCount > 0, "Shared C sample payloads must not be empty")
        let identity = sample.monoPCM.withUnsafeBufferPointer { buffer in
            CSoftwareMixerSamplePayloadIdentity(
                storageAddress: UInt(bitPattern: buffer.baseAddress),
                frameCount: buffer.count
            )
        }
        if let entry = entries[identity] {
            return (entry.payload, false)
        }
        var payload: OpaquePointer?
        let status = sample.monoPCM.withUnsafeBufferPointer { buffer in
            vtx_c_mixer_shared_sample_payload_create_pre_sanitized(
                buffer.baseAddress,
                UInt32(buffer.count),
                &payload
            )
        }
        guard status == VTX_C_MIXER_STATUS_OK, let payload else { return nil }
        entries[identity] = (sample.monoPCM, payload)
        return (payload, true)
    }

    /// Rolls back a new cache allocation when no voice acquired its ownership.
    func discardUnreferencedPayload(for sample: MixerSampleBuffer) {
        let identity = sample.monoPCM.withUnsafeBufferPointer { buffer in
            CSoftwareMixerSamplePayloadIdentity(storageAddress: UInt(bitPattern: buffer.baseAddress), frameCount: buffer.count)
        }
        guard let entry = entries[identity] else { return }
        precondition(vtx_c_mixer_shared_sample_payload_destroy(entry.payload, nil) == VTX_C_MIXER_STATUS_OK)
        entries.removeValue(forKey: identity)
    }

    /// Quiescent control only. A replaced schedule may still have sounding or retiring voices.
    func discardUnusedPayloads() {
        var live = [CSoftwareMixerSamplePayloadIdentity: (pcm: [Float], payload: OpaquePointer)]()
        for (key, entry) in entries {
            var counters = VTXCMixerSharedSamplePayloadDiagnostics()
            precondition(vtx_c_mixer_shared_sample_payload_get_diagnostics(entry.payload, &counters) == VTX_C_MIXER_STATUS_OK)
            if counters.active_voice_reference_count != 0 {
                live[key] = entry
            } else {
                precondition(vtx_c_mixer_shared_sample_payload_destroy(entry.payload, nil) == VTX_C_MIXER_STATUS_OK)
            }
        }
        entries = live
    }

    var payloadCount: Int { entries.count }
}

struct CSoftwareMixerVoiceDiagnostic: Equatable {
    let loaded: Bool
    let active: Bool
    let channelTag: Int?
    let gain: Float
    let pan: Float
    let samplePosition: Double
    let sampleStep: Double
    let effectiveGain: Float
    let effectivePan: Float
    let keyOn: Bool
    let fadeoutValue: Float
    let volumeEnvelopePositionFrame: Int
    let panEnvelopePositionFrame: Int
    let pingPongDirection: Int
    let gainRamp: CSoftwareMixerValueRampRuntimeState?
    let deactivateAfterGainRamp: Bool
    let panRamp: CSoftwareMixerValueRampRuntimeState?

    let envelopeSemanticState: MixerEnvelopeSemanticState?
    let audibleOutputState: MixerAudibleOutputState?
    let sourceOnsetDurationFrames: Int
    let sourceOnsetElapsedFrames: Int

    init(_ diagnostic: VTXCMixerVoiceDiagnostic) {
        loaded = diagnostic.loaded != 0
        active = diagnostic.active != 0
        channelTag = diagnostic.has_channel_tag == 0 ? nil : Int(diagnostic.channel_tag)
        gain = diagnostic.gain
        pan = diagnostic.pan
        samplePosition = diagnostic.sample_position
        sampleStep = diagnostic.sample_step
        effectiveGain = diagnostic.effective_gain
        effectivePan = diagnostic.effective_pan
        keyOn = diagnostic.key_on != 0
        fadeoutValue = diagnostic.fadeout_value
        let semantic = diagnostic.external_envelope_state
        audibleOutputState = diagnostic.output.enabled == 0 ? nil : MixerAudibleOutputState(raw: diagnostic.output)
        sourceOnsetDurationFrames = Int(diagnostic.onset_duration_frames)
        sourceOnsetElapsedFrames = Int(diagnostic.onset_age_frames)
        envelopeSemanticState = diagnostic.has_external_envelope_state == 0 ? nil : MixerEnvelopeSemanticState(
            volumeTick: Int(semantic.volume_tick), panTick: Int(semantic.pan_tick), keyOn: semantic.key_on != 0,
            fadeoutAccumulator: Int(semantic.fadeout_accumulator), volumeValue: semantic.volume_value,
            panValue: semantic.pan_value)
        volumeEnvelopePositionFrame = Int(diagnostic.volume_envelope_position_frame)
        panEnvelopePositionFrame = Int(diagnostic.pan_envelope_position_frame)
        pingPongDirection = Int(diagnostic.ping_pong_direction)
        gainRamp = diagnostic.gain_ramp_active == 0 ? nil : CSoftwareMixerValueRampRuntimeState(
            start: diagnostic.gain_ramp_start,
            target: diagnostic.gain_ramp_target,
            totalFrames: Int(diagnostic.gain_ramp_total_frames),
            positionFrame: Int(diagnostic.gain_ramp_position_frame),
            deactivateAfterRamp: diagnostic.deactivate_after_gain_ramp != 0,
            songRetirement: diagnostic.deactivate_after_gain_ramp == VTX_C_MIXER_RETIRE_SONG
        )
        deactivateAfterGainRamp = diagnostic.deactivate_after_gain_ramp != 0
        panRamp = diagnostic.pan_ramp_active == 0 ? nil : CSoftwareMixerValueRampRuntimeState(
            start: diagnostic.pan_ramp_start,
            target: diagnostic.pan_ramp_target,
            totalFrames: Int(diagnostic.pan_ramp_total_frames),
            positionFrame: Int(diagnostic.pan_ramp_position_frame)
        )
    }
}

struct CSoftwareMixerValueRampRuntimeState: Equatable {
    let start: Float
    let target: Float
    let totalFrames: Int
    let positionFrame: Int
    let deactivateAfterRamp: Bool
    let songRetirement: Bool

    init(
        start: Float,
        target: Float,
        totalFrames: Int,
        positionFrame: Int,
        deactivateAfterRamp: Bool = false,
        songRetirement: Bool = false
    ) {
        self.start = start.isFinite ? start : 0
        self.target = target.isFinite ? target : 0
        self.totalFrames = max(1, totalFrames)
        self.positionFrame = min(max(0, positionFrame), max(0, totalFrames - 1))
        self.deactivateAfterRamp = deactivateAfterRamp
        self.songRetirement = songRetirement && deactivateAfterRamp
    }
}

struct CSoftwareMixerVoiceRuntimeState: Equatable {
    let samplePosition: Double
    let pingPongDirection: Int
    let volumeEnvelopePositionFrame: Int
    let panEnvelopePositionFrame: Int
    let keyOn: Bool
    let fadeoutValue: Float
    let gainRamp: CSoftwareMixerValueRampRuntimeState?
    let panRamp: CSoftwareMixerValueRampRuntimeState?
    let sourceOnsetElapsedFrames: Int?

    init(
        samplePosition: Double,
        pingPongDirection: Int = 1,
        volumeEnvelopePositionFrame: Int = 0,
        panEnvelopePositionFrame: Int = 0,
        keyOn: Bool = true,
        fadeoutValue: Float = 1,
        gainRamp: CSoftwareMixerValueRampRuntimeState? = nil,
        panRamp: CSoftwareMixerValueRampRuntimeState? = nil,
        sourceOnsetElapsedFrames: Int? = nil
    ) {
        self.samplePosition = samplePosition.isFinite && samplePosition >= 0 ? samplePosition : 0
        self.pingPongDirection = pingPongDirection < 0 ? -1 : 1
        self.volumeEnvelopePositionFrame = max(0, volumeEnvelopePositionFrame)
        self.panEnvelopePositionFrame = max(0, panEnvelopePositionFrame)
        self.keyOn = keyOn
        self.fadeoutValue = fadeoutValue.isFinite ? min(1, max(0, fadeoutValue)) : 1
        self.gainRamp = gainRamp
        self.panRamp = panRamp
        self.sourceOnsetElapsedFrames = sourceOnsetElapsedFrames.map { max(0, $0) }
    }
}

/// Thin Swift wrapper around the C-backed mixer core.
///
/// This wrapper exists for deterministic offline tests and the narrow runtime C mixer hot path. It does not
/// replace `SoftwareMixer`; callers decide whether the wrapper is used for offline export or runtime rendering.
/// Samples use C-owned storage so Swift buffer pointers never escape their call scope. The default paths
/// retain per-voice copies; the explicit offline prototype cache copies each immutable payload once.
/// Synthetic envelope points are also copied into C-owned voice storage when attached.
final class CSoftwareMixer {
    static let maximumVoiceCount = Int(VTX_C_MIXER_MAX_VOICES)
    static let maximumScheduledVoiceCount = Int(VTX_C_MIXER_MAX_SCHEDULED_VOICES)
    static let maximumActiveVoiceCount = Int(VTX_C_MIXER_MAX_ACTIVE_VOICES)
    static let maximumVoiceStateEventCount = Int(VTX_C_MIXER_MAX_VOICE_STATE_EVENTS)
    static let gainPanUpdateRampFrameCount = Int(vtx_c_mixer_gain_pan_update_ramp_frame_count())
    static let replacementStopRampFrameCount = Int(vtx_c_mixer_replacement_stop_ramp_frame_count())
    /// Song tails share C's output-frame policy; generic clients keep their separate 32-frame default.
    static func songReplacementRampFrameCount(sampleRate: Double) -> Int {
        Int(vtx_c_mixer_song_retirement_frame_count(sampleRate))
    }
    static let interpolationMode = "linear"
    static let interpolationEnabled = true
    static let interpolationKernel = "floor_index_linear_fractional_blend"
    static let interpolationSourceIndexPolicy = "floor(sample_position)"
    static let interpolationFractionPolicy = "sample_position - floor(sample_position)"
    static let interpolationBlendFormula = "current_sample * (1 - fraction) + next_sample * fraction"
    static let interpolationSampleValuePolicy = "signed_float32_values_blended_without_sign_specific_branch"
    static let interpolationEndPolicy = "no_loop_next_index_clamps_to_final_sample_before_voice_deactivation_on_advance"
    static let interpolationForwardLoopPolicy = "next_index_wraps_from_exclusive_loop_end_minus_one_to_loop_start"
    static let interpolationPingPongPolicy = "position_reflects_after_turnaround_and_linear_blend_uses_reflected_absolute_position"
    static let interpolationPointSamplingFallback = false
    static let sampleStepPrecisionMode = "double_sample_position_and_step"

    private let state: UnsafeMutablePointer<VTXCMixerState>
    private let samplePayloadUploadMode: CSoftwareMixerSamplePayloadUploadMode
    private let sharedSamplePayloadCache: CSoftwareMixerSharedSamplePayloadCache?
    // Drop C voice references in deinit before either cache is destroyed. Immediate control
    // must never reclaim a prepared payload whose scheduled birth is still in the future.
    private(set) lazy var adapterPayloads = CSoftwareMixerSharedSamplePayloadCache()
    private lazy var immediatePayloads = CSoftwareMixerSharedSamplePayloadCache()
    private let recordsSamplePayloadUploads: Bool
    private var storedSamplePayloadUploadDiagnostics = CSoftwareMixerSamplePayloadUploadDiagnostics.zero
    private(set) var config: MixerRenderConfig
    private var envelopeUpdates: [(frame: Int, voice: Int, state: MixerEnvelopeSemanticState)] = []
    private var nextEnvelopeUpdate = 0
    private var audibleUpdates: [(frame: Int, voice: Int, target: PlaybackXMAudibleUpdate)] = []
    private var nextAudibleUpdate = 0
    private var sourceStops: [(frame: Int, voice: Int)] = []
    private var nextSourceStop = 0

    /// Installs exact source retirement frames for unavailable routes, independently of ECx.
    func setSourceStopSchedule(_ stops: [(frame: Int, voice: Int)]) {
        sourceStops = stops.sorted { $0.frame < $1.frame }
        nextSourceStop = 0
    }

    /// Releases one known source slot. Callers validate logical generation ownership.
    @discardableResult
    func stopVoice(at voice: Int) -> Bool {
        guard voice >= 0 else { return false }
        return vtx_c_mixer_stop_voice(state, UInt32(clamping: voice)) == VTX_C_MIXER_STATUS_OK
    }

    /// Installs offline publications; runtime uses the same C transition at the same event frame.
    func setAudibleOutputSchedule(_ updates: [(frame: Int, voice: Int, target: PlaybackXMAudibleUpdate)]) {
        audibleUpdates = updates
        nextAudibleUpdate = 0
    }

    /// Applies a prepared final-output target to a currently active C voice.
    @discardableResult
    func publishAudibleOutput(_ target: PlaybackXMAudibleUpdate, forVoiceAt voice: Int) -> Bool {
        guard voice >= 0 else { return false }
        if let seed = target.activation, voiceDiagnostic(forVoiceAt: voice)?.audibleOutputState == nil {
            guard vtx_c_mixer_publish_voice_output(state, UInt32(clamping: voice), seed.amplitude,
                seed.pan, 0, 0) == VTX_C_MIXER_STATUS_OK else { return false }
        }
        return vtx_c_mixer_publish_voice_output(state, UInt32(clamping: voice), target.amplitude,
            target.pan, UInt32(clamping: target.durationFrames), target.rebaseFromCurrent ? 1 : 0) == VTX_C_MIXER_STATUS_OK
    }

    /// Restores an in-flight final-output transition without creating or reviving a voice.
    @discardableResult
    func setAudibleOutputState(_ output: MixerAudibleOutputState, forVoiceAt voice: Int) -> Bool {
        guard voice >= 0 else { return false }
        return vtx_c_mixer_set_voice_output_state(state, UInt32(clamping: voice), output.raw) == VTX_C_MIXER_STATUS_OK
    }

    /// Starts the C-owned new-source fade, or imports its output-frame age on a fresh continuation.
    @discardableResult
    func setSourceOnset(elapsedFrames: Int, forVoiceAt voice: Int) -> Bool {
        guard voice >= 0, voice <= Int(UInt32.max), elapsedFrames >= 0 else { return false }
        return vtx_c_mixer_set_voice_source_onset(state, UInt32(voice), UInt32(clamping: elapsedFrames)) == VTX_C_MIXER_STATUS_OK
    }

    /// Installs a prepared offline stream; runtime applies these same targets at its planned event frames.
    func setEnvelopeSemanticSchedule(_ updates: [(frame: Int, voice: Int, state: MixerEnvelopeSemanticState)]) {
        envelopeUpdates = updates
        nextEnvelopeUpdate = 0
    }

    /// Imports semantic state only. The C boundary rejects completed or retiring voices.
    @discardableResult
    func setEnvelopeSemanticState(_ semantic: MixerEnvelopeSemanticState, forVoiceAt voice: Int) -> Bool {
        guard voice >= 0 else { return false }
        let value = VTXCMixerEnvelopeSemanticState(volume_tick: UInt32(clamping: semantic.volumeTick),
            pan_tick: UInt32(clamping: semantic.panTick), fadeout_accumulator: UInt32(clamping: semantic.fadeoutAccumulator),
            key_on: semantic.keyOn ? 1 : 0, volume_value: semantic.volumeValue, fadeout_value: semantic.fadeoutValue,
            pan_value: semantic.panValue)
        return vtx_c_mixer_set_voice_envelope_semantic_state(state, UInt32(clamping: voice), value) == VTX_C_MIXER_STATUS_OK
    }

    var loadedVoiceCount: Int {
        Int(vtx_c_mixer_loaded_voice_count(state))
    }

    var activeVoiceCount: Int {
        Int(vtx_c_mixer_active_voice_count(state))
    }

    var rampingOutVoiceCount: Int {
        Int(vtx_c_mixer_ramping_out_voice_count(state))
    }

    var rampDownStartCount: UInt64 {
        vtx_c_mixer_ramp_down_start_count(state)
    }

    var rampDownCompletionCount: UInt64 {
        vtx_c_mixer_ramp_down_completion_count(state)
    }

    var abruptRampDownStopCount: UInt64 {
        vtx_c_mixer_abrupt_ramp_down_stop_count(state)
    }

    var currentFrame: UInt64 {
        vtx_c_mixer_current_frame(state)
    }

    var samplePayloadUploadDiagnostics: CSoftwareMixerSamplePayloadUploadDiagnostics {
        storedSamplePayloadUploadDiagnostics
    }

    /// Transfers one offline delivery interval's counters without retaining its identity set during later imports.
    func takeSamplePayloadUploadDiagnostics() -> CSoftwareMixerSamplePayloadUploadDiagnostics {
        let result = storedSamplePayloadUploadDiagnostics
        storedSamplePayloadUploadDiagnostics = .zero
        return result
    }

    init(
        config: MixerRenderConfig = MixerRenderConfig(),
        samplePayloadUploadMode: CSoftwareMixerSamplePayloadUploadMode = .defensiveSanitizingCopy,
        sharedSamplePayloadCache: CSoftwareMixerSharedSamplePayloadCache? = nil,
        recordsSamplePayloadUploads: Bool = false
    ) {
        let resolvedSharedCache = samplePayloadUploadMode == .sharedPreSanitizedCache
            ? sharedSamplePayloadCache ?? CSoftwareMixerSharedSamplePayloadCache()
            : nil
        self.samplePayloadUploadMode = samplePayloadUploadMode
        self.sharedSamplePayloadCache = resolvedSharedCache
        self.recordsSamplePayloadUploads = recordsSamplePayloadUploads
        self.config = config
        state = UnsafeMutablePointer<VTXCMixerState>.allocate(capacity: 1)
        Self.requireOK(vtx_c_mixer_init(state, Self.cConfig(from: config)))
        self.config = Self.swiftConfig(from: state.pointee.config)
    }

    deinit {
        _ = vtx_c_mixer_clear_voices(state)
        state.deallocate()
    }

    /// Applies a complete render configuration and resets transient C mixer state.
    func configure(_ config: MixerRenderConfig) {
        Self.requireOK(vtx_c_mixer_configure(state, Self.cConfig(from: config)))
        self.config = Self.swiftConfig(from: state.pointee.config)
        reset()
    }

    /// Applies a new render configuration using safe deterministic defaults for invalid values.
    func configure(sampleRate: Double, channelCount: Int) {
        configure(MixerRenderConfig(sampleRate: sampleRate, channelCount: channelCount))
    }

    /// Adds one synthetic sample voice and copies its PCM data into C-owned storage.
    ///
    /// The C-backed path supports the same synthetic no-loop, forward-loop, and ping-pong-loop modes used by
    /// the Swift reference mixer tests. Callers may provide an explicit source-sample playback step and initial
    /// source frame; fractional source positions are rendered with deterministic linear interpolation. This
    /// wrapper intentionally does not implement FT2/OpenMPT resampler parity, timing effects, or XM instrument
    /// ownership.
    @discardableResult
    func addVoice(
        sample: MixerSampleBuffer,
        gain: Float = 1,
        pan: Float = 0,
        playbackStep: Double = 1,
        loop: MixerSampleLoop = .none,
        initialSourceFrame: Int = 0,
        volumeEnvelope: MixerEnvelope? = nil,
        panEnvelope: MixerEnvelope? = nil,
        keyOffFrame: Int? = nil,
        fadeoutFrameDecrement: Float = 0,
        sourceOnsetElapsedFrames: Int? = nil
    ) -> Int {
        let result = addVoiceWithResult(
            sample: sample, gain: gain, pan: pan, playbackStep: playbackStep, loop: loop,
            initialSourceFrame: initialSourceFrame, volumeEnvelope: volumeEnvelope, panEnvelope: panEnvelope,
            keyOffFrame: keyOffFrame, fadeoutFrameDecrement: fadeoutFrameDecrement,
            sourceOnsetElapsedFrames: sourceOnsetElapsedFrames
        )
        precondition(result.failure == nil, "C mixer returned invalid argument")
        return result.voiceIndex!
    }

    /// Attempts one immediate voice admission without trapping on native capacity or argument failure.
    @discardableResult
    func addVoiceWithResult(
        sample: MixerSampleBuffer,
        gain: Float = 1,
        pan: Float = 0,
        playbackStep: Double = 1,
        loop: MixerSampleLoop = .none,
        initialSourceFrame: Int = 0,
        volumeEnvelope: MixerEnvelope? = nil,
        panEnvelope: MixerEnvelope? = nil,
        keyOffFrame: Int? = nil,
        fadeoutFrameDecrement: Float = 0,
        sourceOnsetElapsedFrames: Int? = nil
    ) -> CSoftwareMixerVoiceAdmissionResult {
        precondition(sample.frameCount <= Int(UInt32.max), "C mixer sample is too large")
        let sanitizedLoop = loop.sanitized(sampleFrameCount: sample.frameCount)
        let sanitizedInitialSourceFrame = Self.sanitizedInitialSourceFrame(initialSourceFrame)
        var voiceIndex = UInt32(0)
        var sampleIdentity: CSoftwareMixerSamplePayloadIdentity?
        let effectiveUploadMode = samplePayloadUploadMode == .sharedPreSanitizedCache
            ? .preSanitizedBulkCopy
            : samplePayloadUploadMode
        let status = sample.monoPCM.withUnsafeBufferPointer { buffer in
            sampleIdentity = recordsSamplePayloadUploads ? Self.samplePayloadIdentity(for: buffer) : nil
            if effectiveUploadMode == .preSanitizedBulkCopy {
                return vtx_c_mixer_add_sample_voice_with_step_at_source_frame_pre_sanitized(
                    state, buffer.baseAddress, UInt32(sample.frameCount), playbackStep,
                    sanitizedInitialSourceFrame, gain, pan, Self.cLoopMode(from: sanitizedLoop.mode),
                    UInt32(sanitizedLoop.startFrame), UInt32(sanitizedLoop.endFrame), &voiceIndex
                )
            }
            return vtx_c_mixer_add_sample_voice_with_step_at_source_frame(
                state, buffer.baseAddress, UInt32(sample.frameCount), playbackStep,
                sanitizedInitialSourceFrame, gain, pan, Self.cLoopMode(from: sanitizedLoop.mode),
                UInt32(sanitizedLoop.startFrame), UInt32(sanitizedLoop.endFrame), &voiceIndex
            )
        }
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceAdmissionResult(nativeStatus: status, voiceIndex: voiceIndex)
        }
        if let age = sourceOnsetElapsedFrames { setSourceOnset(elapsedFrames: age, forVoiceAt: Int(voiceIndex)) }
        recordAcceptedVoiceAdd(
            frameCount: sample.frameCount,
            sampleIdentity: sampleIdentity,
            uploadMode: effectiveUploadMode,
            sharedPayloadWasCreated: false
        )
        if let volumeEnvelope {
            setVolumeEnvelope(volumeEnvelope, forVoiceAt: Int(voiceIndex))
        }
        if let panEnvelope {
            setPanEnvelope(panEnvelope, forVoiceAt: Int(voiceIndex))
        }
        if let keyOffFrame {
            setKeyOffFrame(keyOffFrame, fadeoutFrameDecrement: fadeoutFrameDecrement, forVoiceAt: Int(voiceIndex))
        }
        return CSoftwareMixerVoiceAdmissionResult(nativeStatus: status, voiceIndex: voiceIndex)
    }

    /// Immediate controls prepare off audio. A later callback can retire these voices without freeing PCM.
    func prepareImmediateRuntimeBirth(sample: MixerSampleBuffer, gain: Float, pan: Float,
        playbackStep: Double, loop: MixerSampleLoop, initialSourceFrame: Int,
        volumeEnvelope: MixerEnvelope? = nil, panEnvelope: MixerEnvelope? = nil,
        fadeoutFrameDecrement: Float = 0) -> CSoftwareMixerPreparedLoopBirthStorage? {
        immediatePayloads.discardUnusedPayloads()
        return .init(cache: immediatePayloads, sample: sample, gain: gain, pan: pan, playbackStep: playbackStep,
            loop: loop, initialSourceFrame: max(0, initialSourceFrame), volumeEnvelope: volumeEnvelope,
            panEnvelope: panEnvelope, fadeoutFrameDecrement: fadeoutFrameDecrement)
    }

    /// Admits a control-thread voice with the same shared lifetime as prepared song voices.
    func addImmediateRuntimeVoice(sample: MixerSampleBuffer, gain: Float, pan: Float,
        playbackStep: Double, loop: MixerSampleLoop, initialSourceFrame: Int) -> CSoftwareMixerVoiceAdmissionResult {
        guard let owner = prepareImmediateRuntimeBirth(sample: sample, gain: gain, pan: pan,
            playbackStep: playbackStep, loop: loop, initialSourceFrame: initialSourceFrame)
        else { return .init(nativeStatus: VTX_C_MIXER_STATUS_INVALID_ARGUMENT, voiceIndex: 0) }
        return addPreparedLoopVoice(owner.birth)
    }

    /// Quiescent control only, after invalidating scheduled descriptors or clearing native voices.
    func retireRuntimePayloads() {
        adapterPayloads.discardUnusedPayloads()
        immediatePayloads.discardUnusedPayloads()
    }

    /// Adds one prevalidated birth without PCM copy, cache lookup or envelope preparation.
    /// All pointer owners stay pinned; old native sources/cursors are unaffected by this call.
    @discardableResult
    func addPreparedLoopVoice(_ birth: CSoftwareMixerPreparedLoopBirth) -> CSoftwareMixerVoiceAdmissionResult {
        var voiceIndex = UInt32(0)
        let status = vtx_c_mixer_add_scheduled_shared_sample_voice_with_step_at_source_frame(
            state, birth.payload, birth.playbackStep, birth.initialSourceFrame, birth.gain, birth.pan,
            birth.loopMode, birth.loopStartFrame, birth.loopEndFrame, currentFrame, &voiceIndex)
        guard status == VTX_C_MIXER_STATUS_OK else {
            return .init(nativeStatus: status, voiceIndex: voiceIndex)
        }
        Self.requireOK(vtx_c_mixer_set_voice_source_onset(state, voiceIndex, birth.sourceOnsetElapsedFrames))
        Self.requireOK(vtx_c_mixer_set_voice_volume_envelope(state, voiceIndex, birth.volumeEnvelope))
        Self.requireOK(vtx_c_mixer_set_voice_pan_envelope(state, voiceIndex, birth.panEnvelope))
        if let keyOff = birth.absoluteKeyOffFrame {
            Self.requireOK(vtx_c_mixer_set_voice_key_off_frame(state, voiceIndex, keyOff, birth.fadeoutFrameDecrement))
        }
        // Existing normal/offline upload modes and their diagnostics remain unchanged.
        return .init(nativeStatus: status, voiceIndex: voiceIndex)
    }

    /// Adds one synthetic sample voice scheduled at an absolute output frame in the C mixer timeline.
    ///
    /// This is frame-based offline scheduling only. It does not parse tracker rows, handle XM effects, own
    /// parsed instruments, or route runtime playback through the C mixer. Returns nil for invalid scheduled
    /// event definitions such as negative or already-past start frames.
    @discardableResult
    func addScheduledVoice(
        sample: MixerSampleBuffer,
        scheduledStartFrame: Int,
        gain: Float = 1,
        pan: Float = 0,
        playbackStep: Double = 1,
        loop: MixerSampleLoop = .none,
        initialSourceFrame: Int = 0,
        volumeEnvelope: MixerEnvelope? = nil,
        panEnvelope: MixerEnvelope? = nil,
        keyOffFrame: Int? = nil,
        fadeoutFrameDecrement: Float = 0,
        sourceOnsetElapsedFrames: Int? = nil
    ) -> Int? {
        addScheduledVoiceWithResult(
            sample: sample,
            scheduledStartFrame: scheduledStartFrame,
            gain: gain,
            pan: pan,
            playbackStep: playbackStep,
            loop: loop,
            initialSourceFrame: initialSourceFrame,
            volumeEnvelope: volumeEnvelope,
            panEnvelope: panEnvelope,
            keyOffFrame: keyOffFrame,
            fadeoutFrameDecrement: fadeoutFrameDecrement,
            sourceOnsetElapsedFrames: sourceOnsetElapsedFrames
        ).voiceIndex
    }

    /// Adds one scheduled synthetic sample voice and reports whether fixed C mixer storage rejected it.
    @discardableResult
    func addScheduledVoiceWithResult(
        sample: MixerSampleBuffer,
        scheduledStartFrame: Int,
        gain: Float = 1,
        pan: Float = 0,
        playbackStep: Double = 1,
        loop: MixerSampleLoop = .none,
        initialSourceFrame: Int = 0,
        volumeEnvelope: MixerEnvelope? = nil,
        panEnvelope: MixerEnvelope? = nil,
        keyOffFrame: Int? = nil,
        fadeoutFrameDecrement: Float = 0,
        sourceOnsetElapsedFrames: Int? = nil
    ) -> CSoftwareMixerScheduledVoiceResult {
        guard scheduledStartFrame >= 0 else {
            return CSoftwareMixerScheduledVoiceResult(voiceIndex: nil, rejectionReason: .invalidScheduledVoice)
        }
        if samplePayloadUploadMode == .sharedPreSanitizedCache {
            guard UInt64(scheduledStartFrame) >= currentFrame else {
                return CSoftwareMixerScheduledVoiceResult(voiceIndex: nil, rejectionReason: .invalidScheduledVoice)
            }
            guard loadedVoiceCount < Self.maximumScheduledVoiceCount else {
                return CSoftwareMixerScheduledVoiceResult(voiceIndex: nil, rejectionReason: .scheduledVoiceCapacity)
            }
        }
        precondition(sample.frameCount <= Int(UInt32.max), "C mixer sample is too large")
        let sanitizedLoop = loop.sanitized(sampleFrameCount: sample.frameCount)
        let sanitizedInitialSourceFrame = Self.sanitizedInitialSourceFrame(initialSourceFrame)
        var voiceIndex = UInt32(0)
        var sampleIdentity: CSoftwareMixerSamplePayloadIdentity?
        var sharedPayloadWasCreated = false
        var effectiveUploadMode = samplePayloadUploadMode
        let status: VTXCMixerStatus
        if samplePayloadUploadMode == .sharedPreSanitizedCache, sample.frameCount > 0 {
            guard let acquisition = sharedSamplePayloadCache!.acquirePayload(for: sample) else {
                return CSoftwareMixerScheduledVoiceResult(voiceIndex: nil, rejectionReason: .invalidScheduledVoice)
            }
            sharedPayloadWasCreated = acquisition.wasCreated
            sampleIdentity = recordsSamplePayloadUploads ? Self.samplePayloadIdentity(for: sample) : nil
            status = vtx_c_mixer_add_scheduled_shared_sample_voice_with_step_at_source_frame(
                state, acquisition.payload, playbackStep, sanitizedInitialSourceFrame, gain, pan,
                Self.cLoopMode(from: sanitizedLoop.mode), UInt32(sanitizedLoop.startFrame),
                UInt32(sanitizedLoop.endFrame), UInt64(scheduledStartFrame), &voiceIndex
            )
        } else {
            if samplePayloadUploadMode == .sharedPreSanitizedCache {
                effectiveUploadMode = .preSanitizedBulkCopy
            }
            status = sample.monoPCM.withUnsafeBufferPointer { buffer in
                sampleIdentity = recordsSamplePayloadUploads ? Self.samplePayloadIdentity(for: buffer) : nil
                if effectiveUploadMode == .preSanitizedBulkCopy {
                    return vtx_c_mixer_add_scheduled_sample_voice_with_step_at_source_frame_pre_sanitized(
                        state, buffer.baseAddress, UInt32(sample.frameCount), playbackStep,
                        sanitizedInitialSourceFrame, gain, pan, Self.cLoopMode(from: sanitizedLoop.mode),
                        UInt32(sanitizedLoop.startFrame), UInt32(sanitizedLoop.endFrame),
                        UInt64(scheduledStartFrame), &voiceIndex
                    )
                }
                return vtx_c_mixer_add_scheduled_sample_voice_with_step_at_source_frame(
                    state, buffer.baseAddress, UInt32(sample.frameCount), playbackStep,
                    sanitizedInitialSourceFrame, gain, pan, Self.cLoopMode(from: sanitizedLoop.mode),
                    UInt32(sanitizedLoop.startFrame), UInt32(sanitizedLoop.endFrame),
                    UInt64(scheduledStartFrame), &voiceIndex
                )
            }
        }
        guard status == VTX_C_MIXER_STATUS_OK else {
            if sharedPayloadWasCreated {
                sharedSamplePayloadCache!.discardUnreferencedPayload(for: sample)
            }
            return CSoftwareMixerScheduledVoiceResult(
                voiceIndex: nil,
                rejectionReason: Self.rejectionReason(for: status)
            )
        }
        if let age = sourceOnsetElapsedFrames { setSourceOnset(elapsedFrames: age, forVoiceAt: Int(voiceIndex)) }
        recordAcceptedVoiceAdd(
            frameCount: sample.frameCount,
            sampleIdentity: sampleIdentity,
            uploadMode: effectiveUploadMode,
            sharedPayloadWasCreated: sharedPayloadWasCreated
        )
        if let volumeEnvelope {
            setVolumeEnvelope(volumeEnvelope, forVoiceAt: Int(voiceIndex))
        }
        if let panEnvelope {
            setPanEnvelope(panEnvelope, forVoiceAt: Int(voiceIndex))
        }
        if let keyOffFrame {
            setKeyOffFrame(keyOffFrame, fadeoutFrameDecrement: fadeoutFrameDecrement, forVoiceAt: Int(voiceIndex))
        }
        return CSoftwareMixerScheduledVoiceResult(voiceIndex: Int(voiceIndex), rejectionReason: nil)
    }

    /// Schedules an allocation-free transition in the shared fixed-capacity C queue.
    @discardableResult
    func schedulePlaybackStateChange(
        _ change: MixerPlaybackStateChange, voiceIndex: Int, scheduledFrame: Int
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0, voiceIndex <= Int(UInt32.max), scheduledFrame >= 0 else {
            return .init(wasAccepted: false, rejectionReason: .invalidVoiceStateUpdate)
        }
        let status: VTXCMixerStatus
        switch change {
        case let .reset(reset):
            status = vtx_c_mixer_schedule_voice_playback_reset(
                state, UInt32(voiceIndex), UInt64(scheduledFrame), reset.dimensions)
        case let .keyOff(decrement):
            status = vtx_c_mixer_schedule_voice_release(
                state, UInt32(voiceIndex), UInt64(scheduledFrame), decrement)
        }
        return .init(wasAccepted: status == VTX_C_MIXER_STATUS_OK,
                     rejectionReason: status == VTX_C_MIXER_STATUS_OK ? nil : Self.voiceStateUpdateRejectionReason(for: status))
    }

    /// Copies a synthetic volume envelope into an existing C-backed voice.
    func setVolumeEnvelope(_ envelope: MixerEnvelope?, forVoiceAt voiceIndex: Int) {
        precondition(voiceIndex >= 0 && voiceIndex <= Int(UInt32.max), "C mixer voice index is out of range")
        let status = Self.withCEnvelope(envelope) { cEnvelope in
            vtx_c_mixer_set_voice_volume_envelope(state, UInt32(voiceIndex), cEnvelope)
        }
        Self.requireOK(status)
    }

    /// Copies a synthetic panning envelope into an existing C-backed voice.
    func setPanEnvelope(_ envelope: MixerEnvelope?, forVoiceAt voiceIndex: Int) {
        precondition(voiceIndex >= 0 && voiceIndex <= Int(UInt32.max), "C mixer voice index is out of range")
        let status = Self.withCEnvelope(envelope) { cEnvelope in
            vtx_c_mixer_set_voice_pan_envelope(state, UInt32(voiceIndex), cEnvelope)
        }
        Self.requireOK(status)
    }

    /// Schedules an absolute-frame key-off/release for an existing C-backed voice.
    func setKeyOffFrame(_ keyOffFrame: Int, fadeoutFrameDecrement: Float = 0, forVoiceAt voiceIndex: Int) {
        precondition(voiceIndex >= 0 && voiceIndex <= Int(UInt32.max), "C mixer voice index is out of range")
        precondition(keyOffFrame >= 0, "C mixer key-off frame is out of range")
        let status = vtx_c_mixer_set_voice_key_off_frame(
            state,
            UInt32(voiceIndex),
            UInt64(keyOffFrame),
            fadeoutFrameDecrement.isFinite ? fadeoutFrameDecrement : 0
        )
        Self.requireOK(status)
    }

    /// Restores the carried fadeout rate without fabricating a historical key-off.
    func setFadeoutDecrement(_ decrement: Float, forVoiceAt voiceIndex: Int) {
        precondition(voiceIndex >= 0 && voiceIndex <= Int(UInt32.max))
        Self.requireOK(vtx_c_mixer_set_voice_fadeout_decrement(state, UInt32(voiceIndex), decrement))
    }

    /// Imports caller-computed runtime state into an existing C-backed offline voice.
    ///
    /// This is used only by row-windowed developer/offline renders to continue voices across fresh mixer
    /// instances. It does not expose a generic runtime mixer state system or change render-loop DSP behavior.
    func setRuntimeState(_ runtimeState: CSoftwareMixerVoiceRuntimeState, forVoiceAt voiceIndex: Int) {
        precondition(voiceIndex >= 0 && voiceIndex <= Int(UInt32.max), "C mixer voice index is out of range")
        let status = vtx_c_mixer_set_voice_runtime_state(
            state,
            UInt32(voiceIndex),
            runtimeState.samplePosition,
            Int32(runtimeState.pingPongDirection),
            UInt32(clamping: runtimeState.volumeEnvelopePositionFrame),
            UInt32(clamping: runtimeState.panEnvelopePositionFrame),
            runtimeState.keyOn ? 1 : 0,
            runtimeState.fadeoutValue
        )
        Self.requireOK(status)
        if let age = runtimeState.sourceOnsetElapsedFrames { setSourceOnset(elapsedFrames: age, forVoiceAt: voiceIndex) }
        let rampStatus = vtx_c_mixer_set_voice_gain_pan_ramp_state(
            state,
            UInt32(voiceIndex),
            Self.cRampState(from: runtimeState.gainRamp),
            Self.cRampState(from: runtimeState.panRamp)
        )
        Self.requireOK(rampStatus)
    }

    /// Restores a continuation's held pitch before its carried retirement can reject queued writes.
    @discardableResult
    func setContinuationPlaybackStep(_ step: Double, forVoiceAt voiceIndex: Int) -> Bool {
        guard voiceIndex >= 0, voiceIndex <= Int(UInt32.max) else { return false }
        return vtx_c_mixer_set_continuation_sample_step(state, UInt32(voiceIndex), step) == VTX_C_MIXER_STATUS_OK
    }

    /// Tags an existing C-backed voice with an opaque caller-owned channel identifier.
    ///
    /// The C mixer does not interpret the tag. Runtime playback uses it to stop/release voices for one
    /// tracker channel without clearing voices owned by other channels.
    func setChannelTag(_ channel: Int, forVoiceAt voiceIndex: Int) {
        precondition(channel >= 0 && channel <= Int(UInt32.max), "C mixer channel tag is out of range")
        precondition(voiceIndex >= 0 && voiceIndex <= Int(UInt32.max), "C mixer voice index is out of range")
        let status = vtx_c_mixer_set_voice_channel_tag(
            state,
            UInt32(voiceIndex),
            UInt32(channel)
        )
        Self.requireOK(status)
    }

    /// Returns the current C-side voice state used by runtime/offline diagnostics.
    func voiceDiagnostic(forVoiceAt voiceIndex: Int) -> CSoftwareMixerVoiceDiagnostic? {
        guard voiceIndex >= 0 && voiceIndex <= Int(UInt32.max) else {
            return nil
        }
        var diagnostic = VTXCMixerVoiceDiagnostic()
        let status = vtx_c_mixer_get_voice_diagnostic(
            state,
            UInt32(voiceIndex),
            &diagnostic
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return nil
        }
        return CSoftwareMixerVoiceDiagnostic(diagnostic)
    }

    /// Stops and releases C-backed voices tagged with one caller-owned channel identifier.
    @discardableResult
    func stopVoices(channel: Int) -> Int {
        precondition(channel >= 0 && channel <= Int(UInt32.max), "C mixer channel tag is out of range")
        var stoppedCount = UInt32(0)
        let status = vtx_c_mixer_stop_voices_for_channel_tag(
            state,
            UInt32(channel),
            &stoppedCount
        )
        Self.requireOK(status)
        return Int(stoppedCount)
    }

    /// Fades C-backed voices tagged with one caller-owned channel identifier down to silence.
    @discardableResult
    func rampDownVoices(channel: Int, rampFrames: Int = CSoftwareMixer.replacementStopRampFrameCount) -> Int {
        precondition(channel >= 0 && channel <= Int(UInt32.max), "C mixer channel tag is out of range")
        precondition(rampFrames > 0 && rampFrames <= Int(UInt32.max), "C mixer replacement ramp length is out of range")
        var rampedCount = UInt32(0)
        let status = vtx_c_mixer_ramp_down_voices_for_channel_tag(
            state,
            UInt32(channel),
            UInt32(rampFrames),
            &rampedCount
        )
        Self.requireOK(status)
        return Int(rampedCount)
    }

    /// Retires each displaced song generation once, without extending an already retiring tail.
    @discardableResult
    func retireSongVoices(channel: Int) -> Int {
        precondition(channel >= 0 && channel <= Int(UInt32.max), "C mixer channel tag is out of range")
        var count = UInt32(0)
        Self.requireOK(vtx_c_mixer_retire_song_voices_for_channel_tag(state, UInt32(channel), &count))
        return Int(count)
    }

    /// Schedules the same C-owned song tail used by runtime replacement.
    @discardableResult
    func scheduleSongVoiceRetirement(voiceIndex: Int, scheduledFrame: Int) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0, scheduledFrame >= 0 else {
            return .init(wasAccepted: false, rejectionReason: .invalidVoiceStateUpdate)
        }
        let status = vtx_c_mixer_schedule_song_voice_retirement(state, UInt32(clamping: voiceIndex), UInt64(scheduledFrame))
        return .init(wasAccepted: status == VTX_C_MIXER_STATUS_OK,
            rejectionReason: status == VTX_C_MIXER_STATUS_OK ? nil : Self.voiceStateUpdateRejectionReason(for: status))
    }

    /// Schedules a generic gain and/or pan update for an existing offline voice.
    ///
    /// The bounded adapter owns XM command interpretation; the C mixer receives only frame-stamped gain/pan
    /// values for deterministic offline rendering.
    @discardableResult
    func scheduleVoiceGainPanUpdate(
        voiceIndex: Int,
        scheduledFrame: Int,
        gain: Float? = nil,
        pan: Float? = nil
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0,
              scheduledFrame >= 0,
              gain != nil || pan != nil else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: .invalidVoiceStateUpdate
            )
        }
        let status = vtx_c_mixer_schedule_voice_gain_pan_update(
            state,
            UInt32(clamping: voiceIndex),
            UInt64(clamping: scheduledFrame),
            gain == nil ? 0 : 1,
            gain ?? 0,
            pan == nil ? 0 : 1,
            pan ?? 0
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: Self.voiceStateUpdateRejectionReason(for: status)
            )
        }
        return CSoftwareMixerVoiceStateUpdateResult(wasAccepted: true, rejectionReason: nil)
    }

    /// Schedules an immediate gain and/or pan set for hard-cut offline semantics such as ECx note cut.
    @discardableResult
    func scheduleVoiceGainPanImmediateUpdate(
        voiceIndex: Int,
        scheduledFrame: Int,
        gain: Float? = nil,
        pan: Float? = nil
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0,
              scheduledFrame >= 0,
              gain != nil || pan != nil else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: .invalidVoiceStateUpdate
            )
        }
        let status = vtx_c_mixer_schedule_voice_gain_pan_update_immediate(
            state,
            UInt32(clamping: voiceIndex),
            UInt64(clamping: scheduledFrame),
            gain == nil ? 0 : 1,
            gain ?? 0,
            pan == nil ? 0 : 1,
            pan ?? 0
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: Self.voiceStateUpdateRejectionReason(for: status)
            )
        }
        return CSoftwareMixerVoiceStateUpdateResult(wasAccepted: true, rejectionReason: nil)
    }

    /// Schedules a deterministic replacement ramp for an existing offline voice and
    /// retires that voice when the ramp reaches silence.
    @discardableResult
    func scheduleVoiceRampDownAndDeactivate(
        voiceIndex: Int,
        scheduledFrame: Int,
        rampFrames: Int = CSoftwareMixer.replacementStopRampFrameCount
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0,
              scheduledFrame >= 0,
              rampFrames > 0 else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: .invalidVoiceStateUpdate
            )
        }
        let status = vtx_c_mixer_schedule_voice_ramp_down_and_deactivate(
            state,
            UInt32(clamping: voiceIndex),
            UInt64(clamping: scheduledFrame),
            UInt32(clamping: rampFrames)
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: Self.voiceStateUpdateRejectionReason(for: status)
            )
        }
        return CSoftwareMixerVoiceStateUpdateResult(wasAccepted: true, rejectionReason: nil)
    }

    /// Schedules an immediate sample-step update for an existing offline voice.
    ///
    /// Higher-level adapters own musical pitch semantics; the C mixer receives only frame-stamped source-step
    /// changes for deterministic offline rendering.
    /// Explicit finite zero holds the source cursor; a later positive update resumes it.
    @discardableResult
    func scheduleVoicePlaybackStepUpdate(
        voiceIndex: Int,
        scheduledFrame: Int,
        playbackStep: Double
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0,
              scheduledFrame >= 0,
              playbackStep.isFinite,
              playbackStep >= 0 else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: .invalidVoiceStateUpdate
            )
        }
        let status = vtx_c_mixer_schedule_voice_sample_step_update(
            state,
            UInt32(clamping: voiceIndex),
            UInt64(clamping: scheduledFrame),
            playbackStep
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: Self.voiceStateUpdateRejectionReason(for: status)
            )
        }
        return CSoftwareMixerVoiceStateUpdateResult(wasAccepted: true, rejectionReason: nil)
    }

    /// Schedules an immediate volume-envelope position update for an existing offline voice.
    ///
    /// Higher-level adapters own XM envelope-position semantics; the C mixer receives only a
    /// frame-stamped envelope cursor position.
    @discardableResult
    func scheduleVoiceVolumeEnvelopePositionUpdate(
        voiceIndex: Int,
        scheduledFrame: Int,
        positionFrame: Int
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0,
              scheduledFrame >= 0,
              positionFrame >= 0 else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: .invalidVoiceStateUpdate
            )
        }
        let status = vtx_c_mixer_schedule_voice_volume_envelope_position_update(
            state,
            UInt32(clamping: voiceIndex),
            UInt64(clamping: scheduledFrame),
            UInt32(clamping: positionFrame)
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: Self.voiceStateUpdateRejectionReason(for: status)
            )
        }
        return CSoftwareMixerVoiceStateUpdateResult(wasAccepted: true, rejectionReason: nil)
    }

    /// Schedules a generic combined gain/pan/sample-step update for an existing voice.
    ///
    /// Gain and pan use the same fixed C mixer micro-ramp as offline gain/pan updates. The sample-step
    /// value applies at the scheduled frame.
    @discardableResult
    func scheduleVoiceGainPanStepUpdate(
        voiceIndex: Int,
        scheduledFrame: Int,
        gain: Float? = nil,
        pan: Float? = nil,
        playbackStep: Double
    ) -> CSoftwareMixerVoiceStateUpdateResult {
        guard voiceIndex >= 0,
              scheduledFrame >= 0,
              gain != nil || pan != nil,
              playbackStep.isFinite,
              playbackStep >= 0 else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: .invalidVoiceStateUpdate
            )
        }
        let status = vtx_c_mixer_schedule_voice_gain_pan_sample_step_update(
            state,
            UInt32(clamping: voiceIndex),
            UInt64(clamping: scheduledFrame),
            gain == nil ? 0 : 1,
            gain ?? 0,
            pan == nil ? 0 : 1,
            pan ?? 0,
            playbackStep
        )
        guard status == VTX_C_MIXER_STATUS_OK else {
            return CSoftwareMixerVoiceStateUpdateResult(
                wasAccepted: false,
                rejectionReason: Self.voiceStateUpdateRejectionReason(for: status)
            )
        }
        return CSoftwareMixerVoiceStateUpdateResult(wasAccepted: true, rejectionReason: nil)
    }

    /// Runtime has already applied every command at its C frame. No offline
    /// timelines or reconfigurable Swift mixer properties enter the callback.
    func renderRuntime(into output: UnsafeMutableBufferPointer<Float>, frames: Int) {
        precondition(frames > 0 && output.count >= frames * Int(state.pointee.config.channel_count))
        Self.requireOK(vtx_c_mixer_render(state, output.baseAddress, UInt32(frames)))
    }

    /// Retires shared voice references. The control owner still pins every payload.
    func clearRuntimeVoices() {
        Self.requireOK(vtx_c_mixer_clear_voices(state))
    }

    /// Removes all loaded C-backed voices so subsequent renders produce silence.
    func clearVoices() {
        Self.requireOK(vtx_c_mixer_clear_voices(state))
        envelopeUpdates.removeAll(keepingCapacity: true)
        nextEnvelopeUpdate = 0
        audibleUpdates.removeAll(keepingCapacity: true)
        nextAudibleUpdate = 0
    }

    /// Removes all loaded and scheduled C-backed voices.
    func clearScheduledVoices() {
        clearVoices()
    }

    /// Returns an interleaved Float32 PCM block rendered by the C core.
    ///
    /// The C core currently renders deterministic silence plus synthetic one-shot, forward-loop, and
    /// ping-pong-loop sample voices with explicit playback steps, simple linear interpolation, plus synthetic
    /// volume and pan envelopes. Volume envelopes can use first-pass sustain/loop frames and scheduled
    /// voice key-off/fadeout when the bounded offline adapter supplies them.
    /// Scheduled synthetic voices can start at absolute output frames in the offline mixer timeline.
    /// Swift-side synthetic row/tick helpers can map simple tracker coordinates to those absolute frames, but
    /// the C core does not implement broad XM effects, full XM playback, FT2/OpenMPT envelope parity,
    /// FT2/OpenMPT pitch parity, or runtime audio backend switching.
    func render(frames: Int) -> MixerRenderBlock {
        let frameCount = max(0, frames)
        let sampleCount = frameCount * config.channelCount
        var interleavedPCM = Array(repeating: Float(0), count: sampleCount)
        guard frameCount > 0 else {
            return MixerRenderBlock(config: config, frameCount: 0, interleavedPCM: [])
        }

        interleavedPCM.withUnsafeMutableBufferPointer { buffer in
            _ = render(into: buffer, frames: frameCount)
        }

        return MixerRenderBlock(
            config: config,
            frameCount: frameCount,
            interleavedPCM: interleavedPCM
        )
    }

    /// Renders into caller-owned interleaved Float32 storage.
    ///
    /// Runtime hosts use this to avoid allocating a fresh Swift array from an audio pull callback. The caller
    /// must provide at least `frames * config.channelCount` samples of writable storage.
    @discardableResult
    func render(into interleavedPCM: UnsafeMutableBufferPointer<Float>, frames: Int) -> Int {
        let frameCount = max(0, frames)
        guard frameCount > 0 else {
            return 0
        }
        precondition(
            interleavedPCM.count >= frameCount * config.channelCount,
            "C mixer output buffer is smaller than the requested frame count"
        )
        var rendered = 0
        while rendered < frameCount {
            let frame = Int(currentFrame)
            while nextSourceStop < sourceStops.count && sourceStops[nextSourceStop].frame <= frame {
                stopVoice(at: sourceStops[nextSourceStop].voice)
                nextSourceStop += 1
            }
            while nextEnvelopeUpdate < envelopeUpdates.count && envelopeUpdates[nextEnvelopeUpdate].frame <= frame {
                let update = envelopeUpdates[nextEnvelopeUpdate]
                setEnvelopeSemanticState(update.state, forVoiceAt: update.voice)
                nextEnvelopeUpdate += 1
            }
            while nextAudibleUpdate < audibleUpdates.count && audibleUpdates[nextAudibleUpdate].frame <= frame {
                let update = audibleUpdates[nextAudibleUpdate]
                publishAudibleOutput(update.target, forVoiceAt: update.voice)
                nextAudibleUpdate += 1
            }
            let nextFrame = min(nextEnvelopeUpdate < envelopeUpdates.count ? envelopeUpdates[nextEnvelopeUpdate].frame : Int.max,
                nextAudibleUpdate < audibleUpdates.count ? audibleUpdates[nextAudibleUpdate].frame : Int.max)
            let nextStop = nextSourceStop < sourceStops.count ? sourceStops[nextSourceStop].frame : Int.max
            let count = min(frameCount - rendered, min(nextFrame, nextStop) - frame)
            Self.requireOK(vtx_c_mixer_render(state,
                interleavedPCM.baseAddress?.advanced(by: rendered * config.channelCount), UInt32(count)))
            rendered += count
        }
        return frameCount
    }

    /// Resets the C mixer state so repeated renders from the same inputs are deterministic.
    func reset() {
        Self.requireOK(vtx_c_mixer_reset(state))
        nextEnvelopeUpdate = 0
        nextAudibleUpdate = 0
        nextSourceStop = 0
    }

    private static func cConfig(from config: MixerRenderConfig) -> VTXCMixerConfig {
        let channelCount = config.channelCount <= Int(UInt32.max)
            ? UInt32(config.channelCount)
            : UInt32(MixerRenderConfig.defaultChannelCount)
        return VTXCMixerConfig(
            sample_rate: config.sampleRate,
            channel_count: channelCount,
            pan_law: cPanLaw(from: config.panLaw),
            output_scale: config.outputScale
        )
    }

    private static func swiftConfig(from config: VTXCMixerConfig) -> MixerRenderConfig {
        let panLaw = swiftPanLaw(from: config.pan_law)
        let mixProfile = MixerMixProfile.matching(
            panLaw: panLaw,
            outputScale: config.output_scale
        ) ?? .vtx
        return MixerRenderConfig(
            sampleRate: config.sample_rate,
            channelCount: Int(config.channel_count),
            isInterleaved: true,
            mixProfile: mixProfile
        )
    }

    private static func cPanLaw(from panLaw: MixerPanLaw) -> VTXCMixerPanLaw {
        switch panLaw {
        case .linear:
            return VTX_C_MIXER_PAN_LAW_LINEAR
        case .ft2EqualPower:
            return VTX_C_MIXER_PAN_LAW_FT2_EQUAL_POWER
        }
    }

    private static func swiftPanLaw(from panLaw: VTXCMixerPanLaw) -> MixerPanLaw {
        switch panLaw {
        case VTX_C_MIXER_PAN_LAW_FT2_EQUAL_POWER:
            return .ft2EqualPower
        case VTX_C_MIXER_PAN_LAW_LINEAR:
            fallthrough
        default:
            return .linear
        }
    }

    private static func cLoopMode(from mode: MixerSampleLoopMode) -> VTXCMixerLoopMode {
        switch mode {
        case .none:
            return VTX_C_MIXER_LOOP_NONE
        case .forward:
            return VTX_C_MIXER_LOOP_FORWARD
        case .pingPong:
            return VTX_C_MIXER_LOOP_PING_PONG
        }
    }

    private static func sanitizedInitialSourceFrame(_ sourceFrame: Int) -> UInt32 {
        guard sourceFrame > 0 else {
            return 0
        }
        return UInt32(clamping: sourceFrame)
    }

    private static func withCEnvelope(
        _ envelope: MixerEnvelope?,
        _ body: (UnsafePointer<VTXCMixerEnvelope>?) -> VTXCMixerStatus
    ) -> VTXCMixerStatus {
        guard let envelope else {
            return body(nil)
        }
        precondition(envelope.points.count <= Int(UInt32.max), "C mixer envelope has too many points")
        guard envelope.points.count <= Int(VTX_C_MIXER_MAX_ENVELOPE_POINTS) else { return body(nil) }
        // Fixed C storage keeps attaching an output-inert clock allocation-free in the callback.
        var storage = VTXCMixerEnvelopeState()
        return withUnsafeMutableBytes(of: &storage.points) { bytes in
            let buffer = bytes.bindMemory(to: VTXCMixerEnvelopePoint.self)
            for (index, point) in envelope.points.enumerated() {
                buffer[index] = VTXCMixerEnvelopePoint(
                    position_frame: UInt32(clamping: point.positionFrame), value: point.value)
            }
            var cEnvelope = VTXCMixerEnvelope(
                points: buffer.baseAddress,
                point_count: UInt32(envelope.points.count),
                sustain_enabled: envelope.sustainFrame == nil ? 0 : 1,
                sustain_frame: UInt32(clamping: envelope.sustainFrame ?? 0),
                loop_enabled: envelope.loopStartFrame == nil || envelope.loopEndFrame == nil ? 0 : 1,
                loop_start_frame: UInt32(clamping: envelope.loopStartFrame ?? 0),
                loop_end_frame: UInt32(clamping: envelope.loopEndFrame ?? 0)
            )
            return withUnsafePointer(to: &cEnvelope) { cEnvelopePointer in
                body(cEnvelopePointer)
            }
        }
    }

    private static func cRampState(
        from state: CSoftwareMixerValueRampRuntimeState?
    ) -> VTXCMixerValueRampRuntimeState {
        guard let state else {
            return VTXCMixerValueRampRuntimeState(
                active: 0,
                start: 0,
                target: 0,
                total_frames: 0,
                position_frame: 0,
                deactivate_after_ramp: 0
            )
        }
        return VTXCMixerValueRampRuntimeState(
            active: 1,
            start: state.start,
            target: state.target,
            total_frames: UInt32(clamping: state.totalFrames),
            position_frame: UInt32(clamping: state.positionFrame),
            deactivate_after_ramp: state.songRetirement ? VTX_C_MIXER_RETIRE_SONG : (state.deactivateAfterRamp ? 1 : 0)
        )
    }

    private static func samplePayloadIdentity(
        for buffer: UnsafeBufferPointer<Float>
    ) -> CSoftwareMixerSamplePayloadIdentity? {
        guard buffer.count > 0, buffer.baseAddress != nil else {
            return nil
        }
        return CSoftwareMixerSamplePayloadIdentity(
            storageAddress: UInt(bitPattern: buffer.baseAddress),
            frameCount: buffer.count
        )
    }

    private static func samplePayloadIdentity(
        for sample: MixerSampleBuffer
    ) -> CSoftwareMixerSamplePayloadIdentity? {
        sample.monoPCM.withUnsafeBufferPointer { samplePayloadIdentity(for: $0) }
    }

    private func recordAcceptedVoiceAdd(
        frameCount: Int,
        sampleIdentity: CSoftwareMixerSamplePayloadIdentity?,
        uploadMode: CSoftwareMixerSamplePayloadUploadMode,
        sharedPayloadWasCreated: Bool
    ) {
        guard recordsSamplePayloadUploads else {
            return
        }
        storedSamplePayloadUploadDiagnostics.recordAcceptedVoiceAdd(
            sampleFrameCount: frameCount,
            sampleIdentity: sampleIdentity,
            uploadMode: uploadMode,
            sharedPayloadWasCreated: sharedPayloadWasCreated
        )
    }

    private static func requireOK(_ status: VTXCMixerStatus) {
        precondition(status == VTX_C_MIXER_STATUS_OK, "C mixer returned invalid argument")
    }

    private static func rejectionReason(for status: VTXCMixerStatus) -> CSoftwareMixerScheduledVoiceRejectionReason {
        status == VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED
            ? .scheduledVoiceCapacity
            : .invalidScheduledVoice
    }

    private static func voiceStateUpdateRejectionReason(
        for status: VTXCMixerStatus
    ) -> CSoftwareMixerVoiceStateUpdateRejectionReason {
        status == VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED
            ? .voiceStateEventCapacity
            : .invalidVoiceStateUpdate
    }
}
