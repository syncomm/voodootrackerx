#include "vtx_c_mixer.h"

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct VTXCMixerSharedSamplePayload {
    float *sample_pcm;
    uint32_t sample_frame_count;
    VTXCMixerSharedSamplePayloadDiagnostics diagnostics;
};

static double vtx_c_mixer_sanitized_sample_rate(double sample_rate) {
    return isfinite(sample_rate) && sample_rate > 0.0
        ? sample_rate
        : VTX_C_MIXER_DEFAULT_SAMPLE_RATE;
}

uint32_t vtx_c_mixer_source_onset_frame_count(double sample_rate) {
    double frames = vtx_c_mixer_sanitized_sample_rate(sample_rate) * 0.005;
    return frames >= (double)UINT32_MAX ? UINT32_MAX : (frames < 1.0 ? 1u : (uint32_t)frames);
}

uint32_t vtx_c_mixer_song_retirement_frame_count(double sample_rate) {
    return vtx_c_mixer_source_onset_frame_count(sample_rate);
}

VTXCMixerStatus vtx_c_mixer_set_voice_source_onset(VTXCMixerState *state,
    uint32_t voice_index, uint32_t elapsed_frames) {
    if (state == NULL || voice_index >= state->voice_count) { return VTX_C_MIXER_STATUS_INVALID_ARGUMENT; }
    VTXCMixerVoice *voice = &state->voices[voice_index];
    if (!voice->active || voice->deactivate_after_gain_ramp || voice->onset_duration_frames > 0u) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    voice->onset_duration_frames = vtx_c_mixer_source_onset_frame_count(state->config.sample_rate);
    voice->onset_initial_age_frames = elapsed_frames < voice->onset_duration_frames ?
        elapsed_frames : voice->onset_duration_frames;
    voice->onset_age_frames = voice->onset_initial_age_frames;
    return VTX_C_MIXER_STATUS_OK;
}

static uint32_t vtx_c_mixer_sanitized_channel_count(uint32_t channel_count) {
    return channel_count > 0
        ? channel_count
        : VTX_C_MIXER_DEFAULT_CHANNEL_COUNT;
}

static VTXCMixerPanLaw vtx_c_mixer_sanitized_pan_law(VTXCMixerPanLaw pan_law) {
    switch (pan_law) {
    case VTX_C_MIXER_PAN_LAW_FT2_EQUAL_POWER:
        return VTX_C_MIXER_PAN_LAW_FT2_EQUAL_POWER;
    case VTX_C_MIXER_PAN_LAW_LINEAR:
    default:
        return VTX_C_MIXER_PAN_LAW_LINEAR;
    }
}

static float vtx_c_mixer_sanitized_output_scale(float output_scale) {
    return isfinite(output_scale) && output_scale > 0.0f
        ? output_scale
        : 1.0f;
}

static VTXCMixerConfig vtx_c_mixer_sanitized_config(VTXCMixerConfig config) {
    VTXCMixerConfig sanitized;
    sanitized.sample_rate = vtx_c_mixer_sanitized_sample_rate(config.sample_rate);
    sanitized.channel_count = vtx_c_mixer_sanitized_channel_count(config.channel_count);
    sanitized.pan_law = vtx_c_mixer_sanitized_pan_law(config.pan_law);
    sanitized.output_scale = vtx_c_mixer_sanitized_output_scale(config.output_scale);
    return sanitized;
}

static float vtx_c_mixer_sanitized_sample(float sample) {
    return isfinite(sample) ? sample : 0.0f;
}

static float vtx_c_mixer_sanitized_gain(float gain) {
    return isfinite(gain) ? gain : 0.0f;
}

static double vtx_c_mixer_sanitized_sample_step(double sample_step) {
    return isfinite(sample_step) && sample_step > 0.0 && sample_step <= (double)UINT32_MAX
        ? sample_step
        : 1.0;
}

static float vtx_c_mixer_clamp(float value, float minimum, float maximum) {
    if (value < minimum) {
        return minimum;
    }
    if (value > maximum) {
        return maximum;
    }
    return value;
}

static float vtx_c_mixer_sanitized_fadeout_decrement(float decrement) {
    if (!isfinite(decrement) || decrement <= 0.0f) {
        return 0.0f;
    }
    return vtx_c_mixer_clamp(decrement, 0.0f, 1.0f);
}

static float vtx_c_mixer_sanitized_pan(float pan) {
    if (!isfinite(pan)) {
        return 0.0f;
    }
    return vtx_c_mixer_clamp(pan, -1.0f, 1.0f);
}

static int vtx_c_mixer_voice_state_event_is_valid(
    int update_gain,
    float gain,
    int update_pan,
    float pan,
    int update_sample_step,
    double sample_step,
    int update_volume_envelope_position
) {
    if (!update_gain && !update_pan && !update_sample_step && !update_volume_envelope_position) {
        return 0;
    }
    if (update_gain && !isfinite(gain)) {
        return 0;
    }
    if (update_pan && !isfinite(pan)) {
        return 0;
    }
    if (update_sample_step && (!isfinite(sample_step) || sample_step < 0.0 || sample_step > (double)UINT32_MAX)) {
        return 0;
    }
    return 1;
}

static float vtx_c_mixer_effective_ramped_value(
    int ramp_active,
    float start,
    float target,
    uint32_t total_frames,
    uint32_t position_frame,
    float fallback
) {
    float progress;

    if (!ramp_active || total_frames == 0u) {
        return fallback;
    }
    if (position_frame + 1u >= total_frames) {
        return target;
    }
    progress = (float)(position_frame + 1u) / (float)total_frames;
    return start + ((target - start) * progress);
}

static float vtx_c_mixer_effective_gain(const VTXCMixerVoice *voice) {
    if (voice == NULL) {
        return 0.0f;
    }
    if (voice->gain_ramp_active && voice->deactivate_after_gain_ramp == VTX_C_MIXER_RETIRE_SONG) {
        float progress = (float)voice->gain_ramp_position_frame / (float)voice->gain_ramp_total_frames;
        return voice->gain_ramp_start + (voice->gain_ramp_target - voice->gain_ramp_start) * progress;
    }
    return vtx_c_mixer_effective_ramped_value(
        voice->gain_ramp_active,
        voice->gain_ramp_start,
        voice->gain_ramp_target,
        voice->gain_ramp_total_frames,
        voice->gain_ramp_position_frame,
        voice->gain
    );
}

static float vtx_c_mixer_effective_pan(const VTXCMixerVoice *voice) {
    if (voice == NULL) {
        return 0.0f;
    }
    return vtx_c_mixer_effective_ramped_value(
        voice->pan_ramp_active,
        voice->pan_ramp_start,
        voice->pan_ramp_target,
        voice->pan_ramp_total_frames,
        voice->pan_ramp_position_frame,
        voice->pan
    );
}

static void vtx_c_mixer_clear_gain_ramp(VTXCMixerVoice *voice) {
    if (voice == NULL) {
        return;
    }
    voice->gain_ramp_active = 0;
    voice->gain_ramp_start = 0.0f;
    voice->gain_ramp_target = 0.0f;
    voice->gain_ramp_total_frames = 0u;
    voice->gain_ramp_position_frame = 0u;
}

static void vtx_c_mixer_clear_pan_ramp(VTXCMixerVoice *voice) {
    if (voice == NULL) {
        return;
    }
    voice->pan_ramp_active = 0;
    voice->pan_ramp_start = 0.0f;
    voice->pan_ramp_target = 0.0f;
    voice->pan_ramp_total_frames = 0u;
    voice->pan_ramp_position_frame = 0u;
}

static void vtx_c_mixer_start_gain_ramp_with_frame_count(
    VTXCMixerVoice *voice,
    float target,
    uint32_t frame_count,
    int deactivate_after_ramp
) {
    if (voice == NULL) {
        return;
    }
    if (deactivate_after_ramp == VTX_C_MIXER_RETIRE_SONG &&
        (!voice->active || voice->deactivate_after_gain_ramp)) { return; }
    target = vtx_c_mixer_sanitized_gain(target);
    if (voice->output.enabled) {
        if (deactivate_after_ramp) {
            if (deactivate_after_ramp == VTX_C_MIXER_RETIRE_SONG) {
                vtx_c_mixer_output_retire_song(&voice->output, frame_count);
            } else {
                vtx_c_mixer_output_retire(&voice->output, frame_count);
            }
        } else {
            // Managed XM factors feed one final target; do not multiply two ramps.
            voice->gain = target;
            vtx_c_mixer_clear_gain_ramp(voice);
            return;
        }
    }
    voice->gain_ramp_start = vtx_c_mixer_effective_gain(voice);
    voice->gain_ramp_target = target;
    voice->gain_ramp_total_frames = frame_count;
    voice->gain_ramp_position_frame = 0u;
    voice->gain_ramp_active = voice->gain_ramp_total_frames > 0u;
    voice->deactivate_after_gain_ramp = deactivate_after_ramp;
    voice->gain = target;
}

static void vtx_c_mixer_start_gain_ramp(VTXCMixerVoice *voice, float target) {
    vtx_c_mixer_start_gain_ramp_with_frame_count(
        voice,
        target,
        VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES,
        0
    );
}

static void vtx_c_mixer_start_pan_ramp(VTXCMixerVoice *voice, float target) {
    if (voice == NULL) {
        return;
    }
    target = vtx_c_mixer_sanitized_pan(target);
    if (voice->output.enabled) {
        voice->pan = target;
        vtx_c_mixer_clear_pan_ramp(voice);
        return;
    }
    voice->pan_ramp_start = vtx_c_mixer_effective_pan(voice);
    voice->pan_ramp_target = target;
    voice->pan_ramp_total_frames = VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES;
    voice->pan_ramp_position_frame = 0u;
    voice->pan_ramp_active = voice->pan_ramp_total_frames > 0u;
    voice->pan = target;
}

static void vtx_c_mixer_set_gain_immediate(VTXCMixerVoice *voice, float gain) {
    if (voice == NULL) {
        return;
    }
    voice->gain = vtx_c_mixer_sanitized_gain(gain);
    if (voice->output.enabled && gain == 0.0f) {
        // Preserve the existing immediate hard-cut path, independently of ordinary targets.
        memset(&voice->output, 0, sizeof(voice->output));
        voice->output.enabled = 1;
    }
    vtx_c_mixer_clear_gain_ramp(voice);
    voice->deactivate_after_gain_ramp = 0;
}

static void vtx_c_mixer_set_pan_immediate(VTXCMixerVoice *voice, float pan) {
    if (voice == NULL) {
        return;
    }
    voice->pan = vtx_c_mixer_sanitized_pan(pan);
    vtx_c_mixer_clear_pan_ramp(voice);
}

static VTXCMixerLoopMode vtx_c_mixer_sanitized_loop_mode(VTXCMixerLoopMode loop_mode) {
    switch (loop_mode) {
    case VTX_C_MIXER_LOOP_FORWARD:
    case VTX_C_MIXER_LOOP_PING_PONG:
        return loop_mode;
    case VTX_C_MIXER_LOOP_NONE:
    default:
        return VTX_C_MIXER_LOOP_NONE;
    }
}

static int vtx_c_mixer_loop_is_valid(
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint32_t sample_frame_count
) {
    if (loop_mode == VTX_C_MIXER_LOOP_NONE) {
        return 0;
    }
    if (sample_frame_count == 0 ||
        loop_start_frame >= sample_frame_count ||
        loop_end_frame > sample_frame_count ||
        loop_end_frame <= loop_start_frame) {
        return 0;
    }
    return 1;
}

static void vtx_c_mixer_sanitize_loop(
    VTXCMixerLoopMode *loop_mode,
    uint32_t *loop_start_frame,
    uint32_t *loop_end_frame,
    uint32_t sample_frame_count
) {
    *loop_mode = vtx_c_mixer_sanitized_loop_mode(*loop_mode);
    if (!vtx_c_mixer_loop_is_valid(*loop_mode, *loop_start_frame, *loop_end_frame, sample_frame_count)) {
        *loop_mode = VTX_C_MIXER_LOOP_NONE;
        *loop_start_frame = 0u;
        *loop_end_frame = 0u;
    }
}

static uint32_t vtx_c_mixer_normalized_initial_sample_frame(
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint32_t initial_sample_frame
) {
    if (loop_mode == VTX_C_MIXER_LOOP_FORWARD &&
        initial_sample_frame == loop_end_frame &&
        loop_end_frame > loop_start_frame) {
        return loop_start_frame;
    }
    return initial_sample_frame;
}

static void vtx_c_mixer_disable_envelope(VTXCMixerEnvelopeState *envelope) {
    if (envelope == NULL) {
        return;
    }
    memset(envelope, 0, sizeof(*envelope));
}

static int vtx_c_mixer_envelope_is_valid(const VTXCMixerEnvelope *envelope) {
    uint32_t point_index;

    if (envelope == NULL ||
        envelope->point_count == 0 ||
        envelope->point_count > VTX_C_MIXER_MAX_ENVELOPE_POINTS ||
        envelope->points == NULL) {
        return 0;
    }

    for (point_index = 0; point_index < envelope->point_count; point_index++) {
        const VTXCMixerEnvelopePoint *point = &envelope->points[point_index];
        if (!isfinite(point->value)) {
            return 0;
        }
        if (point_index > 0 &&
            point->position_frame <= envelope->points[point_index - 1u].position_frame) {
            return 0;
        }
    }
    return 1;
}

static void vtx_c_mixer_copy_envelope(
    VTXCMixerEnvelopeState *destination,
    const VTXCMixerEnvelope *source,
    float minimum_value,
    float maximum_value
) {
    uint32_t point_index;

    if (destination == NULL) {
        return;
    }
    if (!vtx_c_mixer_envelope_is_valid(source)) {
        vtx_c_mixer_disable_envelope(destination);
        return;
    }

    memset(destination, 0, sizeof(*destination));
    destination->enabled = 1;
    destination->point_count = source->point_count;
    for (point_index = 0; point_index < source->point_count; point_index++) {
        destination->points[point_index].position_frame = source->points[point_index].position_frame;
        destination->points[point_index].value = vtx_c_mixer_clamp(
            source->points[point_index].value,
            minimum_value,
            maximum_value
        );
    }
    if (source->sustain_enabled &&
        source->sustain_frame <= destination->points[destination->point_count - 1u].position_frame) {
        destination->sustain_enabled = 1;
        destination->sustain_frame = source->sustain_frame;
    }
    if (source->loop_enabled &&
        source->loop_start_frame <= source->loop_end_frame &&
        source->loop_end_frame <= destination->points[destination->point_count - 1u].position_frame) {
        destination->loop_enabled = 1;
        destination->loop_start_frame = source->loop_start_frame;
        destination->loop_end_frame = source->loop_end_frame;
    }
}

static float vtx_c_mixer_evaluate_envelope(
    const VTXCMixerEnvelopeState *envelope,
    float default_value
) {
    uint32_t point_index;
    uint32_t position_frame;

    if (envelope == NULL || !envelope->enabled || envelope->point_count == 0) {
        return default_value;
    }

    position_frame = envelope->position_frame;
    if (position_frame <= envelope->points[0].position_frame) {
        return envelope->points[0].value;
    }

    for (point_index = 1; point_index < envelope->point_count; point_index++) {
        const VTXCMixerEnvelopePoint *previous = &envelope->points[point_index - 1u];
        const VTXCMixerEnvelopePoint *next = &envelope->points[point_index];
        if (position_frame <= next->position_frame) {
            float span = (float)(next->position_frame - previous->position_frame);
            float progress = (float)(position_frame - previous->position_frame) / span;
            return previous->value + ((next->value - previous->value) * progress);
        }
    }

    return envelope->points[envelope->point_count - 1u].value;
}

static void vtx_c_mixer_advance_envelope(VTXCMixerEnvelopeState *envelope, int key_on) {
    if (envelope == NULL || !envelope->enabled) {
        return;
    }
    if (key_on &&
        envelope->sustain_enabled &&
        envelope->position_frame >= envelope->sustain_frame) {
        envelope->position_frame = envelope->sustain_frame;
        return;
    }
    if (envelope->position_frame < UINT32_MAX) {
        envelope->position_frame++;
    }
    if (key_on && envelope->loop_enabled && envelope->position_frame > envelope->loop_end_frame) {
        uint32_t loop_length = envelope->loop_end_frame - envelope->loop_start_frame + 1u;
        if (loop_length > 0u) {
            envelope->position_frame = envelope->loop_start_frame +
                ((envelope->position_frame - envelope->loop_end_frame - 1u) % loop_length);
        }
    }
}

static void vtx_c_mixer_advance_voice_envelopes(VTXCMixerVoice *voice) {
    if (voice == NULL || voice->has_external_envelope_state) {
        return;
    }
    vtx_c_mixer_advance_envelope(&voice->volume_envelope, voice->key_on);
    vtx_c_mixer_advance_envelope(&voice->pan_envelope, voice->key_on);
}

static void vtx_c_mixer_advance_value_ramps(VTXCMixerState *state, VTXCMixerVoice *voice) {
    if (voice == NULL) {
        return;
    }
    if (voice->gain_ramp_active) {
        if (voice->gain_ramp_position_frame + 1u >= voice->gain_ramp_total_frames) {
            int deactivate_after_ramp = voice->deactivate_after_gain_ramp;
            voice->gain = voice->gain_ramp_target;
            vtx_c_mixer_clear_gain_ramp(voice);
            voice->deactivate_after_gain_ramp = 0;
            if (deactivate_after_ramp && voice->gain <= 0.0f) {
                voice->active = 0;
                if (state != NULL) {
                    state->ramp_down_completion_count++;
                }
            }
        } else {
            voice->gain_ramp_position_frame++;
        }
    }
    if (voice->pan_ramp_active) {
        if (voice->pan_ramp_position_frame + 1u >= voice->pan_ramp_total_frames) {
            voice->pan = voice->pan_ramp_target;
            vtx_c_mixer_clear_pan_ramp(voice);
        } else {
            voice->pan_ramp_position_frame++;
        }
    }
}

static void vtx_c_mixer_update_voice_key_state(VTXCMixerVoice *voice, uint64_t absolute_frame) {
    if (voice == NULL || voice->has_external_envelope_state || !voice->key_on || !voice->has_key_off_frame) {
        return;
    }
    if (absolute_frame >= voice->key_off_frame) {
        voice->key_on = 0;
    }
}

static void vtx_c_mixer_apply_voice_state_events(VTXCMixerState *state, uint64_t absolute_frame) {
    if (state == NULL) {
        return;
    }
    while (state->next_voice_state_event_index < state->voice_state_event_count) {
        VTXCMixerVoiceStateEvent *event = &state->voice_state_events[state->next_voice_state_event_index];
        VTXCMixerVoice *voice;
        if (event->scheduled_frame > absolute_frame) {
            break;
        }
        if (event->voice_index < state->voice_count) {
            voice = &state->voices[event->voice_index];
            // Runtime removes these queued writes at displacement. Offline tails must
            // likewise reject stale writes rather than reopening a retired generation.
            if (voice->deactivate_after_gain_ramp == VTX_C_MIXER_RETIRE_SONG) {
                state->next_voice_state_event_index++;
                continue;
            }
            if (voice->active && absolute_frame >= voice->scheduled_start_frame &&
                !voice->deactivate_after_gain_ramp) {
                uint32_t reset = event->playback_reset;
                if ((reset & VTX_C_MIXER_RESET_VOLUME_ENVELOPE) && voice->volume_envelope.enabled) {
                    voice->volume_envelope.position_frame = 0u;
                }
                if ((reset & VTX_C_MIXER_RESET_PAN_ENVELOPE) && voice->pan_envelope.enabled) {
                    voice->pan_envelope.position_frame = 0u;
                }
                if (reset & VTX_C_MIXER_RESET_KEY_ON) {
                    voice->key_on = 1;
                    // A future (including this frame's) release still owns its planned frame.
                    if (voice->has_key_off_frame && voice->key_off_frame < absolute_frame) {
                        voice->has_key_off_frame = 0;
                    }
                }
                if (reset & VTX_C_MIXER_RESET_FADEOUT) {
                    voice->fadeout_value = 1.0f;
                }
                if (event->release_key) {
                    voice->key_on = 0;
                    voice->fadeout_decrement_per_frame = event->release_fadeout_decrement;
                }
            }
            if (event->update_gain) {
                if (event->ramp_enabled) {
                    vtx_c_mixer_start_gain_ramp_with_frame_count(
                        voice,
                        event->gain,
                        event->ramp_frame_count,
                        event->deactivate_after_gain_ramp
                    );
                } else {
                    vtx_c_mixer_set_gain_immediate(voice, event->gain);
                }
            }
            if (event->update_pan) {
                if (event->ramp_enabled) {
                    vtx_c_mixer_start_pan_ramp(voice, event->pan);
                } else {
                    vtx_c_mixer_set_pan_immediate(voice, event->pan);
                }
            }
            if (event->update_sample_step) {
                // Scheduling validates the value; explicit zero holds the existing cursor.
                voice->sample_step = event->sample_step;
            }
            if (event->update_volume_envelope_position) {
                voice->volume_envelope.position_frame = event->volume_envelope_position_frame;
            }
        }
        state->next_voice_state_event_index++;
    }
}

static void vtx_c_mixer_advance_voice_fadeout(VTXCMixerVoice *voice) {
    if (voice == NULL || voice->has_external_envelope_state || voice->key_on || voice->fadeout_decrement_per_frame <= 0.0f) {
        return;
    }
    voice->fadeout_value = vtx_c_mixer_clamp(
        voice->fadeout_value - voice->fadeout_decrement_per_frame,
        0.0f,
        1.0f
    );
    if (voice->fadeout_value <= 0.0f) {
        voice->active = 0;
    }
}

static void vtx_c_mixer_advance_render_cursor(VTXCMixerState *state) {
    if (state == NULL || state->current_frame == UINT64_MAX) {
        return;
    }
    state->current_frame++;
}

static uint32_t vtx_c_mixer_clamped_next_source_index(
    const VTXCMixerVoice *voice,
    uint32_t source_index
) {
    if (source_index + 1u < voice->sample_frame_count) {
        return source_index + 1u;
    }
    return source_index;
}

static int vtx_c_mixer_source_index_is_inside_loop(
    const VTXCMixerVoice *voice,
    uint32_t source_index
) {
    return source_index >= voice->loop_start_frame &&
        source_index < voice->loop_end_frame;
}

static uint32_t vtx_c_mixer_forward_loop_next_source_index(
    const VTXCMixerVoice *voice,
    uint32_t source_index
) {
    if (vtx_c_mixer_source_index_is_inside_loop(voice, source_index) &&
        source_index + 1u >= voice->loop_end_frame) {
        return voice->loop_start_frame;
    }
    return vtx_c_mixer_clamped_next_source_index(voice, source_index);
}

static uint32_t vtx_c_mixer_ping_pong_loop_next_source_index(
    const VTXCMixerVoice *voice,
    uint32_t source_index
) {
    if (vtx_c_mixer_source_index_is_inside_loop(voice, source_index) &&
        source_index + 1u >= voice->loop_end_frame) {
        return source_index;
    }
    return vtx_c_mixer_clamped_next_source_index(voice, source_index);
}

static uint32_t vtx_c_mixer_interpolation_next_source_index(
    const VTXCMixerVoice *voice,
    uint32_t source_index
) {
    switch (voice->loop_mode) {
    case VTX_C_MIXER_LOOP_FORWARD:
        return vtx_c_mixer_forward_loop_next_source_index(voice, source_index);
    case VTX_C_MIXER_LOOP_PING_PONG:
        return vtx_c_mixer_ping_pong_loop_next_source_index(voice, source_index);
    case VTX_C_MIXER_LOOP_NONE:
    default:
        return vtx_c_mixer_clamped_next_source_index(voice, source_index);
    }
}

static float vtx_c_mixer_linear_interpolated_sample(
    const VTXCMixerVoice *voice,
    uint32_t source_index
) {
    double fraction;
    uint32_t next_index;
    float current_sample;
    float next_sample;

    current_sample = voice->sample_pcm[source_index];
    fraction = voice->sample_position - (double)source_index;
    if (fraction <= 0.0) {
        return current_sample;
    }
    if (fraction >= 1.0) {
        fraction = 1.0;
    }

    next_index = vtx_c_mixer_interpolation_next_source_index(voice, source_index);
    next_sample = voice->sample_pcm[next_index];
    return (float)(((double)current_sample * (1.0 - fraction)) + ((double)next_sample * fraction));
}

static void vtx_c_mixer_advance_one_shot_position(VTXCMixerVoice *voice) {
    voice->sample_position += voice->sample_step;
    if (voice->sample_position >= (double)voice->sample_frame_count) {
        voice->active = 0;
    }
}

static void vtx_c_mixer_advance_forward_loop_position(VTXCMixerVoice *voice) {
    double loop_length;
    double overflow;

    voice->sample_position += voice->sample_step;
    if (voice->sample_position < (double)voice->loop_end_frame) {
        return;
    }

    loop_length = (double)(voice->loop_end_frame - voice->loop_start_frame);
    if (loop_length <= 0.0) {
        voice->active = 0;
        return;
    }
    overflow = voice->sample_position - (double)voice->loop_end_frame;
    voice->sample_position = (double)voice->loop_start_frame + fmod(overflow, loop_length);
}

static double vtx_c_mixer_normalized_forward_loop_runtime_position(
    const VTXCMixerVoice *voice,
    double sample_position
) {
    double loop_length;
    double overflow;

    if (voice == NULL ||
        voice->loop_mode != VTX_C_MIXER_LOOP_FORWARD ||
        sample_position < (double)voice->loop_end_frame) {
        return sample_position;
    }

    loop_length = (double)(voice->loop_end_frame - voice->loop_start_frame);
    if (loop_length <= 0.0) {
        return sample_position;
    }
    overflow = sample_position - (double)voice->loop_end_frame;
    return (double)voice->loop_start_frame + fmod(overflow, loop_length);
}

VTXCMixerStatus vtx_c_mixer_project_ping_pong_cursor(
    double position, int direction, double distance,
    uint32_t loop_start, uint32_t loop_end,
    double *out_position, int *out_direction
) {
    double start = (double)loop_start, end = (double)loop_end;
    double length = end - start, period = 2.0 * length;
    double phase, next;
    int forward = direction >= 0;
    if (out_position == NULL || out_direction == NULL || loop_end <= loop_start ||
        !isfinite(position) || position < 0.0 || position > (double)UINT32_MAX ||
        !isfinite(distance) || distance < 0.0 || (!forward && position < start)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    next = forward ? position + distance : position - distance;
    if (position <= end && (distance == 0.0 ||
        (forward ? next < end : next > start))) {
        *out_position = next;
        *out_direction = forward ? 1 : -1;
        return VTX_C_MIXER_STATUS_OK;
    }
    if (position < start) {
        // Keep the intro intact; only distance beyond the first upper turn loops.
        distance -= end - position;
        phase = length;
    } else {
        phase = forward ? position - start : period - (position - start);
    }
    phase = fmod(phase, period);
    if (phase < 0.0) { phase += period; }
    // Reduce before addition so even a very large finite distance stays finite.
    phase = fmod(phase + fmod(distance, period), period);
    *out_direction = phase < length ? 1 : -1;
    *out_position = phase < length ? start + phase : end - (phase - length);
    return VTX_C_MIXER_STATUS_OK;
}

static void vtx_c_mixer_advance_ping_pong_loop_position(VTXCMixerVoice *voice) {
    if (vtx_c_mixer_project_ping_pong_cursor(voice->sample_position, voice->ping_pong_direction,
        voice->sample_step, voice->loop_start_frame, voice->loop_end_frame,
        &voice->sample_position, &voice->ping_pong_direction) != VTX_C_MIXER_STATUS_OK) {
        voice->active = 0;
    }
}

static void vtx_c_mixer_advance_sample_position(VTXCMixerVoice *voice) {
    switch (voice->loop_mode) {
    case VTX_C_MIXER_LOOP_FORWARD:
        vtx_c_mixer_advance_forward_loop_position(voice);
        break;
    case VTX_C_MIXER_LOOP_PING_PONG:
        vtx_c_mixer_advance_ping_pong_loop_position(voice);
        break;
    case VTX_C_MIXER_LOOP_NONE:
    default:
        vtx_c_mixer_advance_one_shot_position(voice);
        break;
    }
}

VTXCMixerStatus vtx_c_mixer_shared_sample_payload_create_pre_sanitized(
    const float *sample_pcm,
    uint32_t sample_frame_count,
    VTXCMixerSharedSamplePayload **out_payload
) {
    VTXCMixerSharedSamplePayload *payload;
    size_t byte_count;

    if (out_payload != NULL) {
        *out_payload = NULL;
    }
    if (sample_pcm == NULL || sample_frame_count == 0u || out_payload == NULL ||
        (size_t)sample_frame_count > SIZE_MAX / sizeof(float)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    byte_count = (size_t)sample_frame_count * sizeof(float);
    payload = (VTXCMixerSharedSamplePayload *)calloc(1u, sizeof(*payload));
    if (payload == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    payload->sample_pcm = (float *)malloc(byte_count);
    if (payload->sample_pcm == NULL) {
        free(payload);
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    memcpy(payload->sample_pcm, sample_pcm, byte_count);
    payload->sample_frame_count = sample_frame_count;
    payload->diagnostics.payload_bytes_allocated = (uint64_t)byte_count;
    *out_payload = payload;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_shared_sample_payload_get_diagnostics(
    const VTXCMixerSharedSamplePayload *payload,
    VTXCMixerSharedSamplePayloadDiagnostics *out_diagnostics
) {
    if (payload == NULL || out_diagnostics == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    *out_diagnostics = payload->diagnostics;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_shared_sample_payload_destroy(
    VTXCMixerSharedSamplePayload *payload,
    VTXCMixerSharedSamplePayloadDiagnostics *out_final_diagnostics
) {
    if (payload == NULL || payload->diagnostics.active_voice_reference_count > 0u) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    payload->diagnostics.payload_destroy_count = 1u;
    payload->diagnostics.payload_bytes_freed = payload->diagnostics.payload_bytes_allocated;
    if (out_final_diagnostics != NULL) {
        *out_final_diagnostics = payload->diagnostics;
    }
    free(payload->sample_pcm);
    free(payload);
    return VTX_C_MIXER_STATUS_OK;
}

static void vtx_c_mixer_release_voice(VTXCMixerVoice *voice) {
    if (voice == NULL) {
        return;
    }
    if (voice->shared_sample_payload != NULL) {
        if (voice->shared_sample_payload->diagnostics.active_voice_reference_count > 0u) {
            voice->shared_sample_payload->diagnostics.active_voice_reference_count--;
        }
    } else if (voice->sample_pcm != NULL) {
        free(voice->sample_pcm);
    }
    memset(voice, 0, sizeof(*voice));
}

static int vtx_c_mixer_voice_slot_is_loaded(const VTXCMixerVoice *voice) {
    return voice != NULL && (voice->sample_pcm != NULL || voice->sample_frame_count > 0u);
}

static uint32_t vtx_c_mixer_alloc_voice_slot(VTXCMixerState *state, int *reused_slot) {
    uint32_t voice_index;

    if (reused_slot != NULL) {
        *reused_slot = 0;
    }
    for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
        if (!vtx_c_mixer_voice_slot_is_loaded(&state->voices[voice_index])) {
            if (reused_slot != NULL) {
                *reused_slot = 1;
            }
            return voice_index;
        }
    }
    return state->voice_count;
}

static void vtx_c_mixer_remove_voice_state_events_for_voice(VTXCMixerState *state, uint32_t voice_index) {
    uint32_t read_index;
    uint32_t write_index = 0u;
    uint32_t next_voice_state_event_index = 0u;

    if (state == NULL) {
        return;
    }
    for (read_index = 0u; read_index < state->voice_state_event_count; read_index++) {
        if (state->voice_state_events[read_index].voice_index == voice_index) {
            continue;
        }
        if (write_index != read_index) {
            state->voice_state_events[write_index] = state->voice_state_events[read_index];
        }
        if (read_index < state->next_voice_state_event_index) {
            next_voice_state_event_index++;
        }
        write_index++;
    }
    state->voice_state_event_count = write_index;
    state->next_voice_state_event_index = next_voice_state_event_index > write_index
        ? write_index
        : next_voice_state_event_index;
}

static void vtx_c_mixer_compact_consumed_voice_state_events(VTXCMixerState *state) {
    uint32_t read_index;
    uint32_t write_index = 0u;

    if (state == NULL || state->next_voice_state_event_index == 0u) {
        return;
    }
    if (state->next_voice_state_event_index >= state->voice_state_event_count) {
        state->voice_state_event_count = 0u;
        state->next_voice_state_event_index = 0u;
        return;
    }
    for (read_index = state->next_voice_state_event_index; read_index < state->voice_state_event_count; read_index++) {
        state->voice_state_events[write_index] = state->voice_state_events[read_index];
        write_index++;
    }
    state->voice_state_event_count = write_index;
    state->next_voice_state_event_index = 0u;
}

static VTXCMixerStatus vtx_c_mixer_add_sample_voice_internal(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint64_t scheduled_start_frame,
    uint32_t initial_sample_frame,
    int reject_past_scheduled_start,
    int sample_pcm_is_pre_sanitized,
    VTXCMixerSharedSamplePayload *shared_sample_payload,
    uint32_t *out_voice_index
) {
    VTXCMixerVoice *voice;
    float *sample_copy = NULL;
    uint32_t sample_index;
    uint32_t voice_index;
    int reused_slot = 0;

    if (shared_sample_payload != NULL) {
        sample_pcm = shared_sample_payload->sample_pcm;
        sample_frame_count = shared_sample_payload->sample_frame_count;
    }
    if (state == NULL ||
        (shared_sample_payload != NULL &&
         (sample_frame_count == 0u || sample_pcm == NULL))) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (sample_frame_count > 0 && sample_pcm == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (reject_past_scheduled_start && scheduled_start_frame < state->current_frame) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    voice_index = vtx_c_mixer_alloc_voice_slot(state, &reused_slot);
    if (voice_index >= VTX_C_MIXER_MAX_VOICES) {
        return VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED;
    }
    if (shared_sample_payload != NULL) {
        sample_copy = shared_sample_payload->sample_pcm;
    } else if (sample_frame_count > 0) {
        if ((size_t)sample_frame_count > SIZE_MAX / sizeof(float)) {
            return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
        }
        sample_copy = (float *)malloc((size_t)sample_frame_count * sizeof(float));
        if (sample_copy == NULL) {
            return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
        }
        if (sample_pcm_is_pre_sanitized) {
            memcpy(sample_copy, sample_pcm, (size_t)sample_frame_count * sizeof(float));
        } else {
            for (sample_index = 0; sample_index < sample_frame_count; sample_index++) {
                sample_copy[sample_index] = vtx_c_mixer_sanitized_sample(sample_pcm[sample_index]);
            }
        }
    }

    vtx_c_mixer_sanitize_loop(&loop_mode, &loop_start_frame, &loop_end_frame, sample_frame_count);
    initial_sample_frame = vtx_c_mixer_normalized_initial_sample_frame(
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        initial_sample_frame
    );

    voice = &state->voices[voice_index];
    if (reused_slot) {
        vtx_c_mixer_remove_voice_state_events_for_voice(state, voice_index);
    }
    memset(voice, 0, sizeof(*voice));
    voice->sample_pcm = sample_copy;
    voice->shared_sample_payload = shared_sample_payload;
    voice->sample_frame_count = sample_frame_count;
    voice->initial_sample_frame = initial_sample_frame;
    voice->sample_position = (double)initial_sample_frame;
    voice->initial_sample_step = vtx_c_mixer_sanitized_sample_step(sample_step);
    voice->sample_step = voice->initial_sample_step;
    voice->scheduled_start_frame = scheduled_start_frame;
    voice->initial_gain = vtx_c_mixer_sanitized_gain(gain);
    voice->initial_pan = vtx_c_mixer_sanitized_pan(pan);
    voice->gain = voice->initial_gain;
    voice->pan = voice->initial_pan;
    voice->loop_mode = loop_mode;
    voice->loop_start_frame = loop_start_frame;
    voice->loop_end_frame = loop_end_frame;
    voice->ping_pong_direction = 1;
    voice->key_on = 1;
    voice->fadeout_value = 1.0f;
    voice->fadeout_decrement_per_frame = 0.0f;
    voice->active = sample_frame_count > 0 && sample_copy != NULL && initial_sample_frame < sample_frame_count;
    if (shared_sample_payload != NULL) {
        shared_sample_payload->diagnostics.voice_reference_count++;
        shared_sample_payload->diagnostics.active_voice_reference_count++;
    }
    if (out_voice_index != NULL) {
        *out_voice_index = voice_index;
    }
    if (!reused_slot) {
        state->voice_count++;
    }
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerConfig vtx_c_mixer_default_config(void) {
    VTXCMixerConfig config;
    config.sample_rate = VTX_C_MIXER_DEFAULT_SAMPLE_RATE;
    config.channel_count = VTX_C_MIXER_DEFAULT_CHANNEL_COUNT;
    config.pan_law = VTX_C_MIXER_PAN_LAW_LINEAR;
    config.output_scale = 1.0f;
    return config;
}

// Independently derived from round(sqrt(i * 2^24)); immutable Q16 coefficients.
// Both established XM pan conversions round back to the same byte here. Byte 255
// retains T(1) on the left: it is not the conceptual table endpoint 256.
static const uint32_t vtx_c_mixer_ft2_pan_q16[257] = {
    0u, 4096u, 5793u, 7094u, 8192u, 9159u, 10033u, 10837u,
    11585u, 12288u, 12953u, 13585u, 14189u, 14768u, 15326u, 15864u,
    16384u, 16888u, 17378u, 17854u, 18318u, 18770u, 19212u, 19644u,
    20066u, 20480u, 20886u, 21283u, 21674u, 22058u, 22435u, 22806u,
    23170u, 23530u, 23884u, 24232u, 24576u, 24915u, 25249u, 25580u,
    25905u, 26227u, 26545u, 26859u, 27170u, 27477u, 27780u, 28081u,
    28378u, 28672u, 28963u, 29251u, 29537u, 29819u, 30099u, 30377u,
    30652u, 30924u, 31194u, 31462u, 31727u, 31991u, 32252u, 32511u,
    32768u, 33023u, 33276u, 33527u, 33776u, 34024u, 34270u, 34514u,
    34756u, 34996u, 35235u, 35472u, 35708u, 35942u, 36175u, 36406u,
    36636u, 36864u, 37091u, 37316u, 37540u, 37763u, 37985u, 38205u,
    38424u, 38642u, 38858u, 39073u, 39287u, 39500u, 39712u, 39923u,
    40132u, 40341u, 40548u, 40755u, 40960u, 41164u, 41368u, 41570u,
    41771u, 41972u, 42171u, 42369u, 42567u, 42763u, 42959u, 43154u,
    43348u, 43541u, 43733u, 43925u, 44115u, 44305u, 44494u, 44682u,
    44869u, 45056u, 45242u, 45427u, 45611u, 45795u, 45977u, 46160u,
    46341u, 46522u, 46702u, 46881u, 47059u, 47237u, 47415u, 47591u,
    47767u, 47942u, 48117u, 48291u, 48465u, 48637u, 48809u, 48981u,
    49152u, 49322u, 49492u, 49661u, 49830u, 49998u, 50166u, 50332u,
    50499u, 50665u, 50830u, 50995u, 51159u, 51323u, 51486u, 51649u,
    51811u, 51972u, 52134u, 52294u, 52454u, 52614u, 52773u, 52932u,
    53090u, 53248u, 53405u, 53562u, 53719u, 53874u, 54030u, 54185u,
    54340u, 54494u, 54647u, 54801u, 54954u, 55106u, 55258u, 55410u,
    55561u, 55712u, 55862u, 56012u, 56162u, 56311u, 56459u, 56608u,
    56756u, 56903u, 57051u, 57198u, 57344u, 57490u, 57636u, 57781u,
    57926u, 58071u, 58215u, 58359u, 58503u, 58646u, 58789u, 58931u,
    59073u, 59215u, 59357u, 59498u, 59639u, 59779u, 59919u, 60059u,
    60199u, 60338u, 60477u, 60615u, 60753u, 60891u, 61029u, 61166u,
    61303u, 61440u, 61576u, 61712u, 61848u, 61984u, 62119u, 62254u,
    62388u, 62523u, 62657u, 62790u, 62924u, 63057u, 63190u, 63323u,
    63455u, 63587u, 63719u, 63850u, 63982u, 64113u, 64243u, 64374u,
    64504u, 64634u, 64763u, 64893u, 65022u, 65151u, 65279u, 65408u,
    65536u,
};

// Nearest-byte addressing is confined to FT2 coefficients; canonical pan and
// envelope values remain untouched. The exact center tie selects byte 128.
static uint32_t vtx_c_mixer_ft2_pan_index(float sanitized_pan) {
    return (uint32_t)floorf((sanitized_pan + 1.0f) * 127.5f + 0.5f);
}

float vtx_c_mixer_pan_left_gain(VTXCMixerPanLaw pan_law, float pan) {
    const float sanitized_pan = vtx_c_mixer_sanitized_pan(pan);
    if (vtx_c_mixer_sanitized_pan_law(pan_law) == VTX_C_MIXER_PAN_LAW_FT2_EQUAL_POWER) {
        return (float)vtx_c_mixer_ft2_pan_q16[256u - vtx_c_mixer_ft2_pan_index(sanitized_pan)] / 65536.0f;
    }
    return sanitized_pan <= 0.0f ? 1.0f : 1.0f - sanitized_pan;
}

float vtx_c_mixer_pan_right_gain(VTXCMixerPanLaw pan_law, float pan) {
    const float sanitized_pan = vtx_c_mixer_sanitized_pan(pan);
    if (vtx_c_mixer_sanitized_pan_law(pan_law) == VTX_C_MIXER_PAN_LAW_FT2_EQUAL_POWER) {
        return (float)vtx_c_mixer_ft2_pan_q16[vtx_c_mixer_ft2_pan_index(sanitized_pan)] / 65536.0f;
    }
    return sanitized_pan >= 0.0f ? 1.0f : 1.0f + sanitized_pan;
}

uint32_t vtx_c_mixer_gain_pan_update_ramp_frame_count(void) {
    return VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES;
}

uint32_t vtx_c_mixer_replacement_stop_ramp_frame_count(void) {
    return VTX_C_MIXER_REPLACEMENT_STOP_RAMP_FRAMES;
}

uint32_t vtx_c_mixer_loaded_voice_count(const VTXCMixerState *state) {
    uint32_t voice_index;
    uint32_t loaded_count = 0u;

    if (state == NULL) {
        return 0u;
    }
    for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
        if (vtx_c_mixer_voice_slot_is_loaded(&state->voices[voice_index])) {
            loaded_count++;
        }
    }
    return loaded_count;
}

uint32_t vtx_c_mixer_active_voice_count(const VTXCMixerState *state) {
    uint32_t voice_index;
    uint32_t active_count = 0u;

    if (state == NULL) {
        return 0u;
    }
    for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
        if (state->voices[voice_index].active) {
            active_count++;
        }
    }
    return active_count;
}

uint32_t vtx_c_mixer_ramping_out_voice_count(const VTXCMixerState *state) {
    uint32_t voice_index;
    uint32_t ramping_count = 0u;

    if (state == NULL) {
        return 0u;
    }
    for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
        const VTXCMixerVoice *voice = &state->voices[voice_index];
        if (vtx_c_mixer_voice_slot_is_loaded(voice) &&
            voice->active &&
            voice->gain_ramp_active &&
            voice->deactivate_after_gain_ramp) {
            ramping_count++;
        }
    }
    return ramping_count;
}

uint64_t vtx_c_mixer_ramp_down_start_count(const VTXCMixerState *state) {
    return state == NULL ? 0u : state->ramp_down_start_count;
}

uint64_t vtx_c_mixer_ramp_down_completion_count(const VTXCMixerState *state) {
    return state == NULL ? 0u : state->ramp_down_completion_count;
}

uint64_t vtx_c_mixer_abrupt_ramp_down_stop_count(const VTXCMixerState *state) {
    return state == NULL ? 0u : state->abrupt_ramp_down_stop_count;
}

uint64_t vtx_c_mixer_current_frame(const VTXCMixerState *state) {
    return state == NULL ? 0u : state->current_frame;
}

VTXCMixerStatus vtx_c_mixer_init(VTXCMixerState *state, VTXCMixerConfig config) {
    if (state == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    memset(state, 0, sizeof(*state));
    state->config = vtx_c_mixer_sanitized_config(config);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_reset(VTXCMixerState *state) {
    uint32_t voice_index;

    if (state == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    state->current_frame = 0u;
    state->ramp_down_start_count = 0u;
    state->ramp_down_completion_count = 0u;
    state->abrupt_ramp_down_stop_count = 0u;
    for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
        VTXCMixerVoice *voice = &state->voices[voice_index];
        voice->sample_position = (double)voice->initial_sample_frame;
        voice->onset_age_frames = voice->onset_initial_age_frames;
        voice->sample_step = voice->initial_sample_step;
        voice->ping_pong_direction = 1;
        voice->gain = voice->initial_gain;
        voice->pan = voice->initial_pan;
        vtx_c_mixer_clear_gain_ramp(voice);
        vtx_c_mixer_clear_pan_ramp(voice);
        voice->deactivate_after_gain_ramp = 0;
        voice->volume_envelope.position_frame = 0u;
        voice->pan_envelope.position_frame = 0u;
        voice->key_on = 1;
        voice->fadeout_value = 1.0f;
        memset(&voice->output, 0, sizeof(voice->output));
        voice->active = voice->sample_frame_count > 0 &&
            voice->sample_pcm != NULL &&
            voice->initial_sample_frame < voice->sample_frame_count;
    }
    state->next_voice_state_event_index = 0u;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_configure(VTXCMixerState *state, VTXCMixerConfig config) {
    if (state == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    state->config = vtx_c_mixer_sanitized_config(config);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_clear_voices(VTXCMixerState *state) {
    uint32_t voice_index;

    if (state == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
        vtx_c_mixer_release_voice(&state->voices[voice_index]);
    }
    state->voice_count = 0;
    state->voice_state_event_count = 0u;
    state->next_voice_state_event_index = 0u;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_channel_tag(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint32_t channel_tag
) {
    if (state == NULL ||
        voice_index >= state->voice_count ||
        !vtx_c_mixer_voice_slot_is_loaded(&state->voices[voice_index])) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    state->voices[voice_index].has_channel_tag = 1;
    state->voices[voice_index].channel_tag = channel_tag;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_get_voice_diagnostic(
    const VTXCMixerState *state,
    uint32_t voice_index,
    VTXCMixerVoiceDiagnostic *out_diagnostic
) {
    const VTXCMixerVoice *voice;

    if (state == NULL || out_diagnostic == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }

    voice = &state->voices[voice_index];
    out_diagnostic->loaded = vtx_c_mixer_voice_slot_is_loaded(voice) ? 1 : 0;
    out_diagnostic->active = voice->active ? 1 : 0;
    out_diagnostic->has_channel_tag = voice->has_channel_tag ? 1 : 0;
    out_diagnostic->channel_tag = voice->channel_tag;
    out_diagnostic->gain = voice->gain;
    out_diagnostic->pan = voice->pan;
    out_diagnostic->sample_position = voice->sample_position;
    out_diagnostic->onset_duration_frames = voice->onset_duration_frames;
    out_diagnostic->onset_age_frames = voice->onset_age_frames;
    out_diagnostic->sample_step = voice->sample_step;
    out_diagnostic->effective_gain = vtx_c_mixer_effective_gain(voice);
    out_diagnostic->effective_pan = vtx_c_mixer_effective_pan(voice);
    out_diagnostic->volume_envelope_position_frame = voice->volume_envelope.position_frame;
    out_diagnostic->pan_envelope_position_frame = voice->pan_envelope.position_frame;
    out_diagnostic->ping_pong_direction = voice->ping_pong_direction;
    out_diagnostic->key_on = voice->key_on ? 1 : 0;
    out_diagnostic->fadeout_value = voice->fadeout_value;
    out_diagnostic->has_external_envelope_state = voice->has_external_envelope_state;
    out_diagnostic->external_envelope_state = voice->external_envelope_state;
    out_diagnostic->output = voice->output;
    out_diagnostic->gain_ramp_active = voice->gain_ramp_active ? 1 : 0;
    out_diagnostic->gain_ramp_start = voice->gain_ramp_start;
    out_diagnostic->gain_ramp_target = voice->gain_ramp_target;
    out_diagnostic->gain_ramp_total_frames = voice->gain_ramp_total_frames;
    out_diagnostic->gain_ramp_position_frame = voice->gain_ramp_position_frame;
    out_diagnostic->deactivate_after_gain_ramp = voice->deactivate_after_gain_ramp;
    out_diagnostic->pan_ramp_active = voice->pan_ramp_active ? 1 : 0;
    out_diagnostic->pan_ramp_start = voice->pan_ramp_start;
    out_diagnostic->pan_ramp_target = voice->pan_ramp_target;
    out_diagnostic->pan_ramp_total_frames = voice->pan_ramp_total_frames;
    out_diagnostic->pan_ramp_position_frame = voice->pan_ramp_position_frame;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerOutputGains vtx_c_mixer_output_gains(VTXCMixerPanLaw pan_law, float amplitude, float pan) {
    VTXCMixerOutputGains gains = {amplitude,
        amplitude * vtx_c_mixer_pan_left_gain(pan_law, pan),
        amplitude * vtx_c_mixer_pan_right_gain(pan_law, pan)};
    return gains;
}

VTXCMixerOutputGains vtx_c_mixer_output_value(VTXCMixerOutputState output) {
    uint64_t position = (uint64_t)output.position_frame + (output.retiring == VTX_C_MIXER_RETIRE_GENERIC ? 1u : 0u);
    if (output.duration_frames == 0u || position >= output.duration_frames) { return output.target; }
    float fraction = (float)position / (float)output.duration_frames;
    VTXCMixerOutputGains value = {
        output.start.mono + (output.target.mono - output.start.mono) * fraction,
        output.start.left + (output.target.left - output.start.left) * fraction,
        output.start.right + (output.target.right - output.start.right) * fraction};
    return value;
}

static int vtx_c_mixer_output_gains_valid(VTXCMixerOutputGains gains) {
    return isfinite(gains.mono) && gains.mono >= 0.0f && gains.mono <= 1.0f &&
        isfinite(gains.left) && gains.left >= 0.0f && gains.left <= 1.0f &&
        isfinite(gains.right) && gains.right >= 0.0f && gains.right <= 1.0f;
}

VTXCMixerStatus vtx_c_mixer_output_publish(VTXCMixerOutputState *output, VTXCMixerOutputGains target,
    uint32_t duration, int rebase_from_current) {
    if (output == NULL || !vtx_c_mixer_output_gains_valid(target) || output->retiring) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (output->enabled && output->target.mono == target.mono &&
        output->target.left == target.left && output->target.right == target.right) {
        return VTX_C_MIXER_STATUS_OK;
    }
    // Independent interrupted-tick observations establish previous-target rebasing.
    // A non-retriggering reset instead preserves the currently audible value.
    // First publication initializes the factor target immediately; source onset is independent.
    output->start = output->enabled ?
        (rebase_from_current ? vtx_c_mixer_output_value(*output) : output->target) : target;
    output->target = target;
    output->duration_frames = output->enabled ? duration : 0u;
    output->position_frame = 0u;
    output->enabled = 1;
    return VTX_C_MIXER_STATUS_OK;
}

void vtx_c_mixer_output_advance(VTXCMixerOutputState *output, uint32_t frames) {
    if (output == NULL || !output->enabled) { return; }
    uint64_t position = (uint64_t)output->position_frame + frames;
    output->position_frame = position >= output->duration_frames ? output->duration_frames : (uint32_t)position;
}

void vtx_c_mixer_output_retire(VTXCMixerOutputState *output, uint32_t duration) {
    if (output == NULL || !output->enabled || output->retiring) { return; }
    output->start = vtx_c_mixer_output_value(*output);
    output->target = (VTXCMixerOutputGains){0.0f, 0.0f, 0.0f};
    output->duration_frames = duration;
    output->position_frame = 0u;
    // Generic clients retain their next-frame endpoint and lifetime convention.
    output->retiring = 1;
}

void vtx_c_mixer_output_retire_song(VTXCMixerOutputState *output, uint32_t duration) {
    if (output == NULL || !output->enabled || output->retiring) { return; }
    vtx_c_mixer_output_retire(output, duration);
    output->retiring = VTX_C_MIXER_RETIRE_SONG;
}

VTXCMixerStatus vtx_c_mixer_publish_voice_output(VTXCMixerState *state, uint32_t voice_index,
    float amplitude, float pan, uint32_t duration, int rebase_from_current) {
    if (state == NULL || voice_index >= state->voice_count || !isfinite(amplitude) || !isfinite(pan)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    VTXCMixerVoice *voice = &state->voices[voice_index];
    if (!voice->active || voice->deactivate_after_gain_ramp || state->current_frame < voice->scheduled_start_frame) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    VTXCMixerStatus status = vtx_c_mixer_output_publish(&voice->output,
        vtx_c_mixer_output_gains(state->config.pan_law, amplitude, pan), duration, rebase_from_current);
    if (status == VTX_C_MIXER_STATUS_OK) {
        vtx_c_mixer_clear_gain_ramp(voice);
        vtx_c_mixer_clear_pan_ramp(voice);
    }
    return status;
}

VTXCMixerStatus vtx_c_mixer_set_voice_output_state(VTXCMixerState *state, uint32_t voice_index,
    VTXCMixerOutputState output) {
    if (state == NULL || voice_index >= state->voice_count || !state->voices[voice_index].active ||
        state->voices[voice_index].deactivate_after_gain_ramp ||
        !vtx_c_mixer_output_gains_valid(output.start) || !vtx_c_mixer_output_gains_valid(output.target) ||
        output.position_frame > output.duration_frames) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    state->voices[voice_index].output = output;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_envelope_semantic_state(
    VTXCMixerState *state, uint32_t voice_index, VTXCMixerEnvelopeSemanticState semantic
) {
    VTXCMixerVoice *voice;
    if (state == NULL || voice_index >= state->voice_count ||
        !isfinite(semantic.volume_value) || semantic.volume_value < 0.0f || semantic.volume_value > 1.0f ||
        !isfinite(semantic.fadeout_value) || semantic.fadeout_value < 0.0f || semantic.fadeout_value > 1.0f ||
        !isfinite(semantic.pan_value) || semantic.pan_value < 0.0f || semantic.pan_value > 1.0f ||
        semantic.fadeout_accumulator > 32768u) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    voice = &state->voices[voice_index];
    if (!voice->active || voice->deactivate_after_gain_ramp || state->current_frame < voice->scheduled_start_frame) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    voice->has_external_envelope_state = 1;
    voice->external_envelope_state = semantic;
    voice->key_on = semantic.key_on != 0;
    voice->fadeout_value = semantic.fadeout_value;
    // A constant envelope uses the existing output multiplication unchanged.
    // Its semantic position is stored separately from this generic frame envelope.
    voice->volume_envelope.enabled = 1;
    voice->volume_envelope.point_count = 1u;
    voice->volume_envelope.points[0].position_frame = 0u;
    voice->volume_envelope.points[0].value = semantic.volume_value;
    voice->pan_envelope.enabled = 0;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_stop_voice(VTXCMixerState *state, uint32_t voice_index) {
    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    vtx_c_mixer_remove_voice_state_events_for_voice(state, voice_index);
    vtx_c_mixer_release_voice(&state->voices[voice_index]);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_stop_voices_for_channel_tag(
    VTXCMixerState *state,
    uint32_t channel_tag,
    uint32_t *out_stopped_count
) {
    uint32_t voice_index;
    uint32_t stopped_count = 0u;

    if (state == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    for (voice_index = 0u; voice_index < state->voice_count; voice_index++) {
        VTXCMixerVoice *voice = &state->voices[voice_index];
        if (!vtx_c_mixer_voice_slot_is_loaded(voice) ||
            !voice->has_channel_tag ||
            voice->channel_tag != channel_tag) {
            continue;
        }
        if (voice->gain_ramp_active && voice->deactivate_after_gain_ramp) {
            state->abrupt_ramp_down_stop_count++;
        }
        vtx_c_mixer_remove_voice_state_events_for_voice(state, voice_index);
        vtx_c_mixer_release_voice(voice);
        stopped_count++;
    }
    if (out_stopped_count != NULL) {
        *out_stopped_count = stopped_count;
    }
    return VTX_C_MIXER_STATUS_OK;
}

static VTXCMixerStatus vtx_c_mixer_ramp_down_voices_for_channel_tag_internal(
    VTXCMixerState *state,
    uint32_t channel_tag,
    uint32_t ramp_frame_count,
    int retirement_mode,
    uint32_t *out_ramped_count
) {
    uint32_t voice_index;
    uint32_t ramped_count = 0u;

    if (state == NULL || ramp_frame_count == 0u) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    for (voice_index = 0u; voice_index < state->voice_count; voice_index++) {
        VTXCMixerVoice *voice = &state->voices[voice_index];
        if (!vtx_c_mixer_voice_slot_is_loaded(voice) ||
            !voice->has_channel_tag ||
            voice->channel_tag != channel_tag) {
            continue;
        }
        // A finite source can end before its retirement timer; inactive slots still need release.
        if (retirement_mode == VTX_C_MIXER_RETIRE_SONG &&
            ((voice->active && voice->deactivate_after_gain_ramp) || state->current_frame < voice->scheduled_start_frame)) {
            continue;
        }
        vtx_c_mixer_remove_voice_state_events_for_voice(state, voice_index);
        if (!voice->active) {
            vtx_c_mixer_release_voice(voice);
            continue;
        }
        vtx_c_mixer_start_gain_ramp_with_frame_count(
            voice,
            0.0f,
            ramp_frame_count,
            retirement_mode
        );
        state->ramp_down_start_count++;
        ramped_count++;
    }
    if (out_ramped_count != NULL) {
        *out_ramped_count = ramped_count;
    }
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_ramp_down_voices_for_channel_tag(
    VTXCMixerState *state, uint32_t channel_tag, uint32_t ramp_frame_count, uint32_t *out_ramped_count) {
    return vtx_c_mixer_ramp_down_voices_for_channel_tag_internal(
        state, channel_tag, ramp_frame_count, VTX_C_MIXER_RETIRE_GENERIC, out_ramped_count);
}

VTXCMixerStatus vtx_c_mixer_retire_song_voices_for_channel_tag(
    VTXCMixerState *state, uint32_t channel_tag, uint32_t *out_ramped_count) {
    if (state == NULL) { return VTX_C_MIXER_STATUS_INVALID_ARGUMENT; }
    return vtx_c_mixer_ramp_down_voices_for_channel_tag_internal(state, channel_tag,
        vtx_c_mixer_song_retirement_frame_count(state->config.sample_rate), VTX_C_MIXER_RETIRE_SONG, out_ramped_count);
}

VTXCMixerStatus vtx_c_mixer_add_one_shot_sample(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    float gain,
    float pan,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice(
        state,
        sample_pcm,
        sample_frame_count,
        gain,
        pan,
        VTX_C_MIXER_LOOP_NONE,
        0u,
        0u,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_sample_voice(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_with_step(
        state,
        sample_pcm,
        sample_frame_count,
        1.0,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_sample_voice_with_step(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_with_step_at_source_frame(
        state,
        sample_pcm,
        sample_frame_count,
        sample_step,
        0u,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_sample_voice_with_step_at_source_frame(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    uint32_t initial_sample_frame,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_internal(
        state,
        sample_pcm,
        sample_frame_count,
        sample_step,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        0u,
        initial_sample_frame,
        0,
        0,
        NULL,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_sample_voice_with_step_at_source_frame_pre_sanitized(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    uint32_t initial_sample_frame,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_internal(
        state,
        sample_pcm,
        sample_frame_count,
        sample_step,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        0u,
        initial_sample_frame,
        0,
        1,
        NULL,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_scheduled_sample_voice(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint64_t scheduled_start_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_scheduled_sample_voice_with_step(
        state,
        sample_pcm,
        sample_frame_count,
        1.0,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        scheduled_start_frame,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_scheduled_sample_voice_with_step(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint64_t scheduled_start_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_scheduled_sample_voice_with_step_at_source_frame(
        state,
        sample_pcm,
        sample_frame_count,
        sample_step,
        0u,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        scheduled_start_frame,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_scheduled_sample_voice_with_step_at_source_frame(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    uint32_t initial_sample_frame,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint64_t scheduled_start_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_internal(
        state,
        sample_pcm,
        sample_frame_count,
        sample_step,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        scheduled_start_frame,
        initial_sample_frame,
        1,
        0,
        NULL,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_scheduled_sample_voice_with_step_at_source_frame_pre_sanitized(
    VTXCMixerState *state,
    const float *sample_pcm,
    uint32_t sample_frame_count,
    double sample_step,
    uint32_t initial_sample_frame,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint64_t scheduled_start_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_internal(
        state,
        sample_pcm,
        sample_frame_count,
        sample_step,
        gain,
        pan,
        loop_mode,
        loop_start_frame,
        loop_end_frame,
        scheduled_start_frame,
        initial_sample_frame,
        1,
        1,
        NULL,
        out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_add_scheduled_shared_sample_voice_with_step_at_source_frame(
    VTXCMixerState *state,
    VTXCMixerSharedSamplePayload *payload,
    double sample_step,
    uint32_t initial_sample_frame,
    float gain,
    float pan,
    VTXCMixerLoopMode loop_mode,
    uint32_t loop_start_frame,
    uint32_t loop_end_frame,
    uint64_t scheduled_start_frame,
    uint32_t *out_voice_index
) {
    return vtx_c_mixer_add_sample_voice_internal(
        state, NULL, 0u, sample_step, gain, pan, loop_mode, loop_start_frame,
        loop_end_frame, scheduled_start_frame, initial_sample_frame, 1, 1,
        payload, out_voice_index
    );
}

VTXCMixerStatus vtx_c_mixer_set_voice_volume_envelope(
    VTXCMixerState *state,
    uint32_t voice_index,
    const VTXCMixerEnvelope *envelope
) {
    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    vtx_c_mixer_copy_envelope(&state->voices[voice_index].volume_envelope, envelope, 0.0f, 1.0f);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_pan_envelope(
    VTXCMixerState *state,
    uint32_t voice_index,
    const VTXCMixerEnvelope *envelope
) {
    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    vtx_c_mixer_copy_envelope(&state->voices[voice_index].pan_envelope, envelope, -1.0f, 1.0f);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_key_off_frame(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t key_off_frame,
    float fadeout_decrement_per_frame
) {
    VTXCMixerVoice *voice;

    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    voice = &state->voices[voice_index];
    if (key_off_frame < voice->scheduled_start_frame) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    voice->has_key_off_frame = 1;
    voice->key_off_frame = key_off_frame;
    voice->fadeout_decrement_per_frame = vtx_c_mixer_sanitized_fadeout_decrement(fadeout_decrement_per_frame);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_fadeout_decrement(
    VTXCMixerState *state, uint32_t voice_index, float fadeout_decrement
) {
    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    state->voices[voice_index].fadeout_decrement_per_frame = vtx_c_mixer_sanitized_fadeout_decrement(fadeout_decrement);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_runtime_state(
    VTXCMixerState *state,
    uint32_t voice_index,
    double sample_position,
    int ping_pong_direction,
    uint32_t volume_envelope_position_frame,
    uint32_t pan_envelope_position_frame,
    int key_on,
    float fadeout_value
) {
    VTXCMixerVoice *voice;

    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (!isfinite(sample_position) || sample_position < 0.0 || sample_position > (double)UINT32_MAX) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (!isfinite(fadeout_value)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }

    voice = &state->voices[voice_index];
    // Import continues a freshly installed live voice. It cannot revive a completed one.
    if (!voice->active) {
        return VTX_C_MIXER_STATUS_OK;
    }
    voice->sample_position = vtx_c_mixer_normalized_forward_loop_runtime_position(voice, sample_position);
    voice->ping_pong_direction = ping_pong_direction < 0 ? -1 : 1;
    voice->volume_envelope.position_frame = volume_envelope_position_frame;
    voice->pan_envelope.position_frame = pan_envelope_position_frame;
    voice->key_on = key_on ? 1 : 0;
    if (voice->key_on && voice->has_key_off_frame && voice->key_off_frame < state->current_frame) {
        voice->has_key_off_frame = 0;
    }
    voice->fadeout_value = vtx_c_mixer_clamp(fadeout_value, 0.0f, 1.0f);
    voice->active = voice->sample_frame_count > 0 &&
        voice->sample_pcm != NULL &&
        (voice->sample_position < (double)voice->sample_frame_count ||
         (voice->loop_mode == VTX_C_MIXER_LOOP_PING_PONG &&
          voice->sample_position == (double)voice->loop_end_frame)) &&
        (voice->has_external_envelope_state || voice->fadeout_value > 0.0f);
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_continuation_sample_step(
    VTXCMixerState *state, uint32_t voice_index, double sample_step) {
    if (state == NULL || voice_index >= state->voice_count ||
        !isfinite(sample_step) || sample_step < 0.0 || sample_step > (double)UINT32_MAX) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    VTXCMixerVoice *voice = &state->voices[voice_index];
    if (!voice->active || voice->deactivate_after_gain_ramp ||
        state->current_frame != voice->scheduled_start_frame) { return VTX_C_MIXER_STATUS_INVALID_ARGUMENT; }
    voice->sample_step = sample_step;
    voice->initial_sample_step = sample_step;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_set_voice_gain_pan_ramp_state(
    VTXCMixerState *state,
    uint32_t voice_index,
    VTXCMixerValueRampRuntimeState gain_ramp,
    VTXCMixerValueRampRuntimeState pan_ramp
) {
    VTXCMixerVoice *voice;

    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (gain_ramp.active &&
        (!isfinite(gain_ramp.start) ||
         !isfinite(gain_ramp.target) ||
         gain_ramp.total_frames == 0u ||
         gain_ramp.position_frame >= gain_ramp.total_frames)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (pan_ramp.active &&
        (!isfinite(pan_ramp.start) ||
         !isfinite(pan_ramp.target) ||
         pan_ramp.total_frames == 0u ||
         pan_ramp.position_frame >= pan_ramp.total_frames)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }

    voice = &state->voices[voice_index];
    if (gain_ramp.active) {
        voice->gain_ramp_active = 1;
        voice->gain_ramp_start = vtx_c_mixer_sanitized_gain(gain_ramp.start);
        voice->gain_ramp_target = vtx_c_mixer_sanitized_gain(gain_ramp.target);
        voice->gain_ramp_total_frames = gain_ramp.total_frames;
        voice->gain_ramp_position_frame = gain_ramp.position_frame;
        voice->gain = voice->gain_ramp_target;
        voice->deactivate_after_gain_ramp = gain_ramp.deactivate_after_ramp;
    } else {
        vtx_c_mixer_clear_gain_ramp(voice);
        voice->deactivate_after_gain_ramp = 0;
    }
    if (pan_ramp.active) {
        voice->pan_ramp_active = 1;
        voice->pan_ramp_start = vtx_c_mixer_sanitized_pan(pan_ramp.start);
        voice->pan_ramp_target = vtx_c_mixer_sanitized_pan(pan_ramp.target);
        voice->pan_ramp_total_frames = pan_ramp.total_frames;
        voice->pan_ramp_position_frame = pan_ramp.position_frame;
        voice->pan = voice->pan_ramp_target;
    } else {
        vtx_c_mixer_clear_pan_ramp(voice);
    }
    return VTX_C_MIXER_STATUS_OK;
}

// Stable same-frame order; storage and compaction stay bounded and allocation-free.
static VTXCMixerStatus vtx_c_mixer_insert_voice_state_event(VTXCMixerState *state, VTXCMixerVoiceStateEvent event) {
    uint32_t insert_index, move_index;
    uint64_t scheduled_frame = event.scheduled_frame;
    insert_index = state->voice_state_event_count;
    while (insert_index > state->next_voice_state_event_index &&
           state->voice_state_events[insert_index - 1u].scheduled_frame > scheduled_frame) {
        insert_index--;
    }
    for (move_index = state->voice_state_event_count; move_index > insert_index; move_index--) {
        state->voice_state_events[move_index] = state->voice_state_events[move_index - 1u];
    }
    state->voice_state_events[insert_index] = event;
    state->voice_state_event_count++;
    return VTX_C_MIXER_STATUS_OK;
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_playback_reset(
    VTXCMixerState *state, uint32_t voice_index, uint64_t frame, uint32_t dimensions
) {
    if (state == NULL || voice_index >= state->voice_count || dimensions == 0u ||
        (dimensions & ~15u) != 0u || frame < state->current_frame ||
        frame < state->voices[voice_index].scheduled_start_frame) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    vtx_c_mixer_compact_consumed_voice_state_events(state);
    if (state->voice_state_event_count >= VTX_C_MIXER_MAX_VOICE_STATE_EVENTS) {
        return VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED;
    }
    VTXCMixerVoiceStateEvent event = {0};
    event.voice_index = voice_index;
    event.scheduled_frame = frame;
    event.playback_reset = dimensions;
    return vtx_c_mixer_insert_voice_state_event(state, event);
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_release(
    VTXCMixerState *state, uint32_t voice_index, uint64_t frame, float fadeout_decrement
) {
    if (state == NULL || voice_index >= state->voice_count || frame < state->current_frame ||
        frame < state->voices[voice_index].scheduled_start_frame ||
        !isfinite(fadeout_decrement) || fadeout_decrement < 0.0f) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    vtx_c_mixer_compact_consumed_voice_state_events(state);
    if (state->voice_state_event_count >= VTX_C_MIXER_MAX_VOICE_STATE_EVENTS) {
        return VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED;
    }
    VTXCMixerVoiceStateEvent event = {0};
    event.voice_index = voice_index;
    event.scheduled_frame = frame;
    event.release_key = 1;
    event.release_fadeout_decrement = vtx_c_mixer_sanitized_fadeout_decrement(fadeout_decrement);
    return vtx_c_mixer_insert_voice_state_event(state, event);
}

static VTXCMixerStatus vtx_c_mixer_schedule_voice_gain_pan_update_internal(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    int update_gain,
    float gain,
    int update_pan,
    float pan,
    int update_sample_step,
    double sample_step,
    int update_volume_envelope_position,
    uint32_t volume_envelope_position_frame,
    int ramp_enabled,
    uint32_t ramp_frame_count,
    int deactivate_after_gain_ramp
) {
    VTXCMixerVoiceStateEvent event = {0};

    if (state == NULL || voice_index >= state->voice_count) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (scheduled_frame < state->current_frame) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (!vtx_c_mixer_voice_state_event_is_valid(
            update_gain,
            gain,
            update_pan,
            pan,
            update_sample_step,
            sample_step,
            update_volume_envelope_position
        )) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    vtx_c_mixer_compact_consumed_voice_state_events(state);
    if (state->voice_state_event_count >= VTX_C_MIXER_MAX_VOICE_STATE_EVENTS) {
        return VTX_C_MIXER_STATUS_VOICE_CAPACITY_EXCEEDED;
    }

    event.voice_index = voice_index;
    event.scheduled_frame = scheduled_frame;
    event.update_gain = update_gain ? 1 : 0;
    event.gain = vtx_c_mixer_sanitized_gain(gain);
    event.update_pan = update_pan ? 1 : 0;
    event.pan = vtx_c_mixer_sanitized_pan(pan);
    event.update_sample_step = update_sample_step ? 1 : 0;
    event.sample_step = sample_step; // Presence is carried by update_sample_step, not the value.
    event.update_volume_envelope_position = update_volume_envelope_position ? 1 : 0;
    event.volume_envelope_position_frame = volume_envelope_position_frame;
    event.ramp_enabled = ramp_enabled ? 1 : 0;
    event.ramp_frame_count = event.ramp_enabled && ramp_frame_count > 0u
        ? ramp_frame_count
        : VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES;
    event.deactivate_after_gain_ramp = deactivate_after_gain_ramp;

    return vtx_c_mixer_insert_voice_state_event(state, event);
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_gain_pan_update(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    int update_gain,
    float gain,
    int update_pan,
    float pan
) {
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(
        state,
        voice_index,
        scheduled_frame,
        update_gain,
        gain,
        update_pan,
        pan,
        0,
        1.0,
        0,
        0u,
        1,
        VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES,
        0
    );
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_sample_step_update(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    double sample_step
) {
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(
        state,
        voice_index,
        scheduled_frame,
        0,
        0.0f,
        0,
        0.0f,
        1,
        sample_step,
        0,
        0u,
        0,
        VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES,
        0
    );
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_volume_envelope_position_update(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    uint32_t volume_envelope_position_frame
) {
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(
        state,
        voice_index,
        scheduled_frame,
        0,
        0.0f,
        0,
        0.0f,
        0,
        1.0,
        1,
        volume_envelope_position_frame,
        0,
        VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES,
        0
    );
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_gain_pan_sample_step_update(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    int update_gain,
    float gain,
    int update_pan,
    float pan,
    double sample_step
) {
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(
        state,
        voice_index,
        scheduled_frame,
        update_gain,
        gain,
        update_pan,
        pan,
        1,
        sample_step,
        0,
        0u,
        1,
        VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES,
        0
    );
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_gain_pan_update_immediate(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    int update_gain,
    float gain,
    int update_pan,
    float pan
) {
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(
        state,
        voice_index,
        scheduled_frame,
        update_gain,
        gain,
        update_pan,
        pan,
        0,
        1.0,
        0,
        0u,
        0,
        VTX_C_MIXER_GAIN_PAN_UPDATE_RAMP_FRAMES,
        0
    );
}

VTXCMixerStatus vtx_c_mixer_schedule_voice_ramp_down_and_deactivate(
    VTXCMixerState *state,
    uint32_t voice_index,
    uint64_t scheduled_frame,
    uint32_t ramp_frame_count
) {
    if (ramp_frame_count == 0u) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(
        state,
        voice_index,
        scheduled_frame,
        1,
        0.0f,
        0,
        0.0f,
        0,
        1.0,
        0,
        0u,
        1,
        ramp_frame_count,
        1
    );
}

VTXCMixerStatus vtx_c_mixer_schedule_song_voice_retirement(
    VTXCMixerState *state, uint32_t voice_index, uint64_t scheduled_frame) {
    if (state == NULL) { return VTX_C_MIXER_STATUS_INVALID_ARGUMENT; }
    return vtx_c_mixer_schedule_voice_gain_pan_update_internal(state, voice_index, scheduled_frame,
        1, 0.0f, 0, 0.0f, 0, 1.0, 0, 0u, 1,
        vtx_c_mixer_song_retirement_frame_count(state->config.sample_rate), VTX_C_MIXER_RETIRE_SONG);
}

VTXCMixerStatus vtx_c_mixer_render(
    VTXCMixerState *state,
    float *output_interleaved_float32,
    uint32_t frame_count
) {
    size_t frame_count_size;
    size_t channel_count_size;
    size_t sample_count;
    size_t byte_count;
    size_t frame_index;
    uint32_t voice_index;

    if (state == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    if (frame_count == 0) {
        return VTX_C_MIXER_STATUS_OK;
    }
    if (output_interleaved_float32 == NULL) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }

    state->config = vtx_c_mixer_sanitized_config(state->config);
    frame_count_size = (size_t)frame_count;
    channel_count_size = (size_t)state->config.channel_count;
    if (channel_count_size == 0 || frame_count_size > SIZE_MAX / channel_count_size) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }
    sample_count = frame_count_size * channel_count_size;
    if (sample_count > SIZE_MAX / sizeof(float)) {
        return VTX_C_MIXER_STATUS_INVALID_ARGUMENT;
    }

    byte_count = sample_count * sizeof(float);
    memset(output_interleaved_float32, 0, byte_count);

    for (frame_index = 0; frame_index < frame_count_size; frame_index++) {
        size_t frame_offset = frame_index * channel_count_size;
        uint64_t absolute_frame = state->current_frame;
        vtx_c_mixer_apply_voice_state_events(state, absolute_frame);
        for (voice_index = 0; voice_index < state->voice_count; voice_index++) {
            VTXCMixerVoice *voice = &state->voices[voice_index];
            uint32_t source_index;
            float mono_sample;
            float onset = 1.0f;

            if (!voice->active) {
                continue;
            }
            if (absolute_frame < voice->scheduled_start_frame) {
                continue;
            }
            vtx_c_mixer_update_voice_key_state(voice, absolute_frame);
            if (voice->sample_position < 0.0 || voice->sample_position > (double)UINT32_MAX) {
                voice->active = 0;
                continue;
            }
            source_index = (uint32_t)voice->sample_position;
            if (voice->loop_mode == VTX_C_MIXER_LOOP_PING_PONG &&
                voice->sample_position >= (double)(voice->loop_end_frame - 1u) &&
                voice->sample_position <= (double)voice->loop_end_frame) {
                source_index = voice->loop_end_frame - 1u;
            }
            if (voice->sample_pcm == NULL || source_index >= voice->sample_frame_count) {
                voice->active = 0;
                continue;
            }

            if (voice->onset_age_frames < voice->onset_duration_frames) {
                onset = (float)voice->onset_age_frames / (float)voice->onset_duration_frames;
            }

            if (voice->output.enabled) {
                // Round each managed contribution before adding it. Reused slots can
                // reverse incoming/retiring voice order during an overlap of two sources.
#pragma clang fp contract(off)
                VTXCMixerOutputGains gains = vtx_c_mixer_output_value(voice->output);
                mono_sample = vtx_c_mixer_linear_interpolated_sample(voice, source_index) * onset;
                if (channel_count_size == 1) {
                    output_interleaved_float32[frame_offset] += mono_sample * gains.mono;
                } else {
                    output_interleaved_float32[frame_offset] += mono_sample * gains.left;
                    output_interleaved_float32[frame_offset + 1] += mono_sample * gains.right;
                }
            } else {
                mono_sample = vtx_c_mixer_linear_interpolated_sample(voice, source_index) *
                    vtx_c_mixer_effective_gain(voice) *
                    vtx_c_mixer_evaluate_envelope(&voice->volume_envelope, 1.0f) *
                    voice->fadeout_value * onset;
                if (channel_count_size == 1) {
                    output_interleaved_float32[frame_offset] += mono_sample;
                } else {
                    float effective_pan = vtx_c_mixer_sanitized_pan(
                        vtx_c_mixer_effective_pan(voice) +
                        vtx_c_mixer_evaluate_envelope(&voice->pan_envelope, 0.0f)
                    );
                    output_interleaved_float32[frame_offset] += mono_sample * vtx_c_mixer_pan_left_gain(state->config.pan_law, effective_pan);
                    output_interleaved_float32[frame_offset + 1] += mono_sample * vtx_c_mixer_pan_right_gain(state->config.pan_law, effective_pan);
                }
            }

            vtx_c_mixer_advance_sample_position(voice);
            // Output time advances even when PCM gain or pitch step is zero.
            // A displaced attack contributes its current value, never a still-growing attack.
            if (voice->onset_age_frames < voice->onset_duration_frames &&
                voice->deactivate_after_gain_ramp != VTX_C_MIXER_RETIRE_SONG) { voice->onset_age_frames++; }
            vtx_c_mixer_output_advance(&voice->output, 1u);
            vtx_c_mixer_advance_voice_envelopes(voice);
            vtx_c_mixer_advance_value_ramps(state, voice);
            vtx_c_mixer_advance_voice_fadeout(voice);
        }
        if (state->config.output_scale != 1.0f) {
            size_t channel_index;
            for (channel_index = 0; channel_index < channel_count_size; channel_index++) {
                output_interleaved_float32[frame_offset + channel_index] *= state->config.output_scale;
            }
        }
        vtx_c_mixer_advance_render_cursor(state);
    }
    return VTX_C_MIXER_STATUS_OK;
}
