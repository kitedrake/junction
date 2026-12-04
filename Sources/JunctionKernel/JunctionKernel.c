#include "JunctionKernel.h"
#include "JunctionTiming.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct JKRenderer {
    uint32_t inputChannels;          // the aggregate's
    uint32_t rawInputs;              // the aggregate's, then every converter's
    uint32_t totalInputs;            // those, then the source slots' lanes, then the buses' lanes
    uint32_t outputChannels;
    uint32_t routeCount;
    uint32_t *sources;
    uint32_t *destinations;
    _Atomic uint32_t *targetGains;   // float bit patterns, written by any thread
    float *currentGains;             // audio thread only
    _Atomic uint32_t targetMaster;
    float currentMaster;
    _Atomic uint32_t *inputPeaks;    // float bit patterns of non-negative values: they order like the integers
    _Atomic uint32_t *outputPeaks;
    _Atomic uint64_t cycles;         // IO cycles begun
    _Atomic uint64_t finished;       // IO cycles finished (see jk_renderer_is_done_with)
    _Atomic uint64_t mismatches;
    // Timing: how long rendering took (see jk_renderer_timing). The rate is set before the IOProc starts.
    double sampleRate;
    double secondsPerTick;
    _Atomic uint64_t busyTicks;
    _Atomic uint64_t renderedFrames;
    _Atomic uint64_t overloads;
    _Atomic uint32_t peakLoad;       // float bits
    // Fade applied to everything the sink receives, for cross-fading a rebuilt sink with its replacement.
    _Atomic uint32_t fadeTarget;     // float bits, 0…1
    _Atomic uint32_t fadeFrames;     // frames for a full 0 → 1 ramp
    _Atomic uint32_t fadeLevel;      // float bits: where the fade stood after the last cycle
    float fade;                      // audio thread only
    // Converted sources (not owned) and the audio read from them each cycle: JK_MAX_FRAMES per channel.
    JKConverter **converters;
    uint32_t converterCount;
    float *converted;
    // Per-app captures (not owned), pumped into their converters at the start of each cycle.
    JKCapture **captures;
    uint32_t captureCount;
    // Effect slots for sources: lanes after the raw inputs, each carrying one raw input, processed by its slot's chain.
    uint32_t slotCount;
    uint32_t laneCount;
    uint32_t *slotFirst;             // first lane of each slot
    uint32_t *slotLanes;             // lanes per slot
    uint32_t *laneSources;           // raw input of each lane
    _Atomic(JKChain *) *slotChains;
    float *laneAudio;                // JK_MAX_FRAMES per lane
    float **lanePointers;
    // Buses (sub-mixes): lanes after the slots' lanes. Routes into a bus's lanes are mixed (without the master gain),
    // then its chain processes them; routes from its lanes read the result. Buses run in order, so a bus may read
    // only earlier buses' lanes.
    uint32_t busCount;
    uint32_t busLaneCount;
    uint32_t busBase;                // input index of the first bus lane
    uint32_t *busFirst;              // first bus lane of each bus
    uint32_t *busLanes;              // lanes per bus
    _Atomic(JKChain *) *busChains;
    float *busAudio;                 // JK_MAX_FRAMES per bus lane
    float **busPointers;
    _Atomic uint32_t *busInputPeaks; // bus lanes before their chain (inputPeaks has them after it)
    uint32_t *routeOrder;            // routes by stage: into bus 0, bus 1, …, then into the sink
    uint32_t *stageFirst;            // busCount + 2 entries: where each stage starts in routeOrder
    // The chain after the mix, and the sink's channels copied out for it.
    _Atomic(JKChain *) outputChain;
    float *outputAudio;              // JK_MAX_FRAMES per sink channel
    float **outputPointers;
    // Per-cycle channel tables (audio thread only), sized for the expected layout.
    const float **inputs;
    uint32_t *inputStrides;
    float **outputs;
    uint32_t *outputStrides;
};

static inline uint32_t Bits(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof bits);
    return bits;
}

static inline float Float(uint32_t bits) {
    float value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

JKRenderer *jk_renderer_create(uint32_t inputChannels, uint32_t outputChannels, uint32_t routeCount,
                               const uint32_t *sources, const uint32_t *destinations, const float *gains) {
    return jk_renderer_create_converting(inputChannels, outputChannels, routeCount, sources, destinations, gains, NULL, 0);
}

JKRenderer *jk_renderer_create_converting(uint32_t inputChannels, uint32_t outputChannels, uint32_t routeCount,
                                          const uint32_t *sources, const uint32_t *destinations, const float *gains,
                                          JKConverter *const *converters, uint32_t converterCount) {
    return jk_renderer_create_slots(inputChannels, outputChannels, routeCount, sources, destinations, gains, converters,
                                    converterCount, 0, NULL, NULL);
}

JKRenderer *jk_renderer_create_slots(uint32_t inputChannels, uint32_t outputChannels, uint32_t routeCount,
                                     const uint32_t *sources, const uint32_t *destinations, const float *gains,
                                     JKConverter *const *converters, uint32_t converterCount, uint32_t slotCount,
                                     const uint32_t *slotChannels, const uint32_t *laneSources) {
    return jk_renderer_create_buses(inputChannels, outputChannels, routeCount, sources, destinations, gains, converters,
                                    converterCount, slotCount, slotChannels, laneSources, 0, NULL);
}

/// The bus whose lanes include `lane` (counted from the first bus lane), or `busCount` if none.
static uint32_t BusOfLane(const JKRenderer *r, uint32_t lane) {
    for (uint32_t b = 0; b < r->busCount; b++) {
        if (lane >= r->busFirst[b] && lane < r->busFirst[b] + r->busLanes[b]) return b;
    }
    return r->busCount;
}

JKRenderer *jk_renderer_create_buses(uint32_t inputChannels, uint32_t outputChannels, uint32_t routeCount,
                                     const uint32_t *sources, const uint32_t *destinations, const float *gains,
                                     JKConverter *const *converters, uint32_t converterCount, uint32_t slotCount,
                                     const uint32_t *slotChannels, const uint32_t *laneSources, uint32_t busCount,
                                     const uint32_t *busChannels) {
    JKRenderer *r = calloc(1, sizeof *r);
    if (!r) return NULL;
    uint32_t convertedChannels = 0;
    for (uint32_t i = 0; converters && i < converterCount; i++) convertedChannels += jk_converter_channels(converters[i]);
    uint32_t lanes = 0;
    for (uint32_t s = 0; slotChannels && s < slotCount; s++) lanes += slotChannels[s];
    if (!slotChannels || (lanes && !laneSources)) slotCount = 0, lanes = 0;
    uint32_t busLanes = 0;
    for (uint32_t b = 0; busChannels && b < busCount; b++) busLanes += busChannels[b];
    if (!busChannels) busCount = 0, busLanes = 0;
    r->inputChannels = inputChannels;
    r->rawInputs = inputChannels + convertedChannels;
    r->busBase = r->rawInputs + lanes;
    r->totalInputs = r->busBase + busLanes;
    r->outputChannels = outputChannels;
    r->routeCount = routeCount;
    size_t routes = routeCount ? routeCount : 1, ins = r->totalInputs ? r->totalInputs : 1,
           outs = outputChannels ? outputChannels : 1;
    if (converters && converterCount) {
        r->converters = calloc(converterCount, sizeof *r->converters);
        r->converted = calloc((size_t)convertedChannels * JK_MAX_FRAMES, sizeof *r->converted);
        if (!r->converters || !r->converted) {
            jk_renderer_destroy(r);
            return NULL;
        }
        memcpy(r->converters, converters, converterCount * sizeof *converters);
        r->converterCount = converterCount;
    }
    r->sources = calloc(routes, sizeof *r->sources);
    r->destinations = calloc(routes, sizeof *r->destinations);
    r->targetGains = calloc(routes, sizeof *r->targetGains);
    r->currentGains = calloc(routes, sizeof *r->currentGains);
    r->inputPeaks = calloc(ins, sizeof *r->inputPeaks);
    r->outputPeaks = calloc(outs, sizeof *r->outputPeaks);
    r->inputs = calloc(ins, sizeof *r->inputs);
    r->inputStrides = calloc(ins, sizeof *r->inputStrides);
    r->outputs = calloc(outs, sizeof *r->outputs);
    r->outputStrides = calloc(outs, sizeof *r->outputStrides);
    r->outputAudio = calloc(outs * JK_MAX_FRAMES, sizeof *r->outputAudio);
    r->outputPointers = calloc(outs, sizeof *r->outputPointers);
    if (!r->outputAudio || !r->outputPointers) {
        jk_renderer_destroy(r);
        return NULL;
    }
    for (size_t c = 0; c < outs; c++) r->outputPointers[c] = r->outputAudio + c * JK_MAX_FRAMES;
    atomic_init(&r->outputChain, NULL);
    if (slotCount) {
        r->slotFirst = calloc(slotCount, sizeof *r->slotFirst);
        r->slotLanes = calloc(slotCount, sizeof *r->slotLanes);
        r->slotChains = calloc(slotCount, sizeof *r->slotChains);
        r->laneSources = calloc(lanes ? lanes : 1, sizeof *r->laneSources);
        r->laneAudio = calloc((size_t)(lanes ? lanes : 1) * JK_MAX_FRAMES, sizeof *r->laneAudio);
        r->lanePointers = calloc(lanes ? lanes : 1, sizeof *r->lanePointers);
        if (!r->slotFirst || !r->slotLanes || !r->slotChains || !r->laneSources || !r->laneAudio || !r->lanePointers) {
            jk_renderer_destroy(r);
            return NULL;
        }
        r->slotCount = slotCount;
        r->laneCount = lanes;
        for (uint32_t s = 0, lane = 0; s < slotCount; lane += slotChannels[s], s++) {
            r->slotFirst[s] = lane;
            r->slotLanes[s] = slotChannels[s];
            atomic_init(&r->slotChains[s], NULL);
        }
        for (uint32_t l = 0; l < lanes; l++) {
            r->laneSources[l] = laneSources[l];
            r->lanePointers[l] = r->laneAudio + (size_t)l * JK_MAX_FRAMES;
        }
    }
    if (busCount) {
        size_t busLanesOrOne = busLanes ? busLanes : 1;
        r->busFirst = calloc(busCount, sizeof *r->busFirst);
        r->busLanes = calloc(busCount, sizeof *r->busLanes);
        r->busChains = calloc(busCount, sizeof *r->busChains);
        r->busAudio = calloc(busLanesOrOne * JK_MAX_FRAMES, sizeof *r->busAudio);
        r->busPointers = calloc(busLanesOrOne, sizeof *r->busPointers);
        r->busInputPeaks = calloc(busLanesOrOne, sizeof *r->busInputPeaks);
        if (!r->busFirst || !r->busLanes || !r->busChains || !r->busAudio || !r->busPointers || !r->busInputPeaks) {
            jk_renderer_destroy(r);
            return NULL;
        }
        r->busCount = busCount;
        r->busLaneCount = busLanes;
        for (uint32_t b = 0, lane = 0; b < busCount; lane += busChannels[b], b++) {
            r->busFirst[b] = lane;
            r->busLanes[b] = busChannels[b];
            atomic_init(&r->busChains[b], NULL);
        }
        for (uint32_t l = 0; l < busLanes; l++) r->busPointers[l] = r->busAudio + (size_t)l * JK_MAX_FRAMES;
    }
    r->routeOrder = calloc(routes, sizeof *r->routeOrder);
    r->stageFirst = calloc((size_t)busCount + 2, sizeof *r->stageFirst);
    if (!r->sources || !r->destinations || !r->targetGains || !r->currentGains || !r->inputPeaks || !r->outputPeaks ||
        !r->inputs || !r->inputStrides || !r->outputs || !r->outputStrides || !r->routeOrder || !r->stageFirst) {
        jk_renderer_destroy(r);
        return NULL;
    }
    for (uint32_t i = 0; i < routeCount; i++) {
        r->sources[i] = sources ? sources[i] : 0;
        r->destinations[i] = destinations ? destinations[i] : 0;
        float gain = gains ? gains[i] : 1.0f;
        atomic_init(&r->targetGains[i], Bits(gain));
        r->currentGains[i] = gain;  // start at the target: no fade-in from silence on (re)build
    }
    // Stages: a route into a bus lane runs with that bus, any other (into the sink, or nowhere) after every bus. A
    // route may read only buses that run before its own stage.
    uint32_t *stage = calloc(routes, sizeof *stage);
    if (!stage) {
        jk_renderer_destroy(r);
        return NULL;
    }
    for (uint32_t i = 0; i < routeCount; i++) {
        uint32_t d = r->destinations[i], s = r->sources[i];
        stage[i] = d >= outputChannels && d - outputChannels < r->busLaneCount ? BusOfLane(r, d - outputChannels)
                                                                                : r->busCount;
        if (s >= r->busBase && s < r->totalInputs && BusOfLane(r, s - r->busBase) >= stage[i]) {
            free(stage);
            jk_renderer_destroy(r);
            return NULL;
        }
        r->stageFirst[stage[i] + 1]++;
    }
    for (uint32_t b = 0; b <= r->busCount; b++) r->stageFirst[b + 1] += r->stageFirst[b];
    uint32_t *next = calloc((size_t)r->busCount + 1, sizeof *next);
    if (!next) {
        free(stage);
        jk_renderer_destroy(r);
        return NULL;
    }
    memcpy(next, r->stageFirst, ((size_t)r->busCount + 1) * sizeof *next);
    for (uint32_t i = 0; i < routeCount; i++) r->routeOrder[next[stage[i]]++] = i;  // stable: same order within a stage
    free(next);
    free(stage);
    atomic_init(&r->targetMaster, Bits(1.0f));
    r->currentMaster = 1.0f;
    atomic_init(&r->fadeTarget, Bits(1.0f));
    atomic_init(&r->fadeFrames, 1);
    atomic_init(&r->fadeLevel, Bits(1.0f));
    r->fade = 1.0f;
    r->secondsPerTick = jk_seconds_per_tick();
    return r;
}

void jk_renderer_destroy(JKRenderer *r) {
    if (!r) return;
    free(r->sources);
    free(r->destinations);
    free((void *)r->targetGains);
    free(r->currentGains);
    free((void *)r->inputPeaks);
    free((void *)r->outputPeaks);
    free((void *)r->inputs);
    free(r->inputStrides);
    free(r->outputs);
    free(r->outputStrides);
    free(r->converters);
    free(r->captures);
    free(r->converted);
    free(r->outputAudio);
    free(r->outputPointers);
    free(r->slotFirst);
    free(r->slotLanes);
    free((void *)r->slotChains);
    free(r->laneSources);
    free(r->laneAudio);
    free(r->lanePointers);
    free(r->busFirst);
    free(r->busLanes);
    free((void *)r->busChains);
    free(r->busAudio);
    free(r->busPointers);
    free((void *)r->busInputPeaks);
    free(r->routeOrder);
    free(r->stageFirst);
    free(r);
}

uint32_t jk_renderer_slot_count(const JKRenderer *r) { return r->slotCount; }

uint32_t jk_renderer_bus_count(const JKRenderer *r) { return r->busCount; }

uint32_t jk_renderer_bus_base(const JKRenderer *r) { return r->busBase; }

JKChain *jk_renderer_swap_chain(JKRenderer *r, uint32_t slot, JKChain *chain, uint64_t *ticket) {
    JKChain *old;
    if (slot == JK_OUTPUT_CHAIN) {
        old = atomic_exchange(&r->outputChain, chain);
    } else if (slot < r->slotCount) {
        old = atomic_exchange(&r->slotChains[slot], chain);
    } else if (slot - r->slotCount < r->busCount) {
        old = atomic_exchange(&r->busChains[slot - r->slotCount], chain);
    } else {
        old = chain;  // no such slot: hand the chain straight back
    }
    // Every cycle begun from here on loads the new chain (both sides are sequentially consistent); the ones begun
    // before may still be using the old one until they finish.
    *ticket = atomic_load(&r->cycles);
    return old;
}

int jk_renderer_is_done_with(const JKRenderer *r, uint64_t ticket) {
    return atomic_load((_Atomic uint64_t *)&r->finished) >= ticket;
}

void jk_renderer_set_route_gain(JKRenderer *r, uint32_t route, float gain) {
    if (route < r->routeCount && isfinite(gain)) atomic_store_explicit(&r->targetGains[route], Bits(gain), memory_order_relaxed);
}

void jk_renderer_set_master_gain(JKRenderer *r, float gain) {
    if (isfinite(gain)) atomic_store_explicit(&r->targetMaster, Bits(gain), memory_order_relaxed);
}

static inline float Clamp01(float value) {
    return value < 0 ? 0 : (value > 1 ? 1 : value);
}

void jk_renderer_fade(JKRenderer *r, float target, uint32_t frames) {
    if (!isfinite(target)) return;
    atomic_store_explicit(&r->fadeFrames, frames ? frames : 1, memory_order_relaxed);
    atomic_store_explicit(&r->fadeTarget, Bits(Clamp01(target)), memory_order_release);
}

void jk_renderer_set_fade_now(JKRenderer *r, float level) {
    if (!isfinite(level)) return;
    float value = Clamp01(level);
    r->fade = value;
    atomic_store_explicit(&r->fadeLevel, Bits(value), memory_order_relaxed);
    atomic_store_explicit(&r->fadeTarget, Bits(value), memory_order_release);
}

float jk_renderer_fade_level(const JKRenderer *r) {
    return Float(atomic_load_explicit((_Atomic uint32_t *)&r->fadeLevel, memory_order_relaxed));
}

float jk_renderer_take_input_peak(JKRenderer *r, uint32_t channel) {
    if (channel >= r->totalInputs) return 0;
    return Float(atomic_exchange_explicit(&r->inputPeaks[channel], 0, memory_order_relaxed));
}

float jk_renderer_take_bus_input_peak(JKRenderer *r, uint32_t lane) {
    if (lane >= r->busLaneCount) return 0;
    return Float(atomic_exchange_explicit(&r->busInputPeaks[lane], 0, memory_order_relaxed));
}

float jk_renderer_take_output_peak(JKRenderer *r, uint32_t channel) {
    if (channel >= r->outputChannels) return 0;
    return Float(atomic_exchange_explicit(&r->outputPeaks[channel], 0, memory_order_relaxed));
}

uint64_t jk_renderer_cycle_count(const JKRenderer *r) {
    return atomic_load_explicit((_Atomic uint64_t *)&r->cycles, memory_order_relaxed);
}

uint64_t jk_renderer_layout_mismatch_count(const JKRenderer *r) {
    return atomic_load_explicit((_Atomic uint64_t *)&r->mismatches, memory_order_relaxed);
}

static inline void RaisePeak(_Atomic uint32_t *slot, float peak) {
    uint32_t bits = Bits(peak);
    uint32_t old = atomic_load_explicit(slot, memory_order_relaxed);
    while (bits > old && !atomic_compare_exchange_weak_explicit(slot, &old, bits, memory_order_relaxed,
                                                                 memory_order_relaxed)) {
    }
}

int jk_renderer_set_captures(JKRenderer *r, JKCapture *const *captures, uint32_t count) {
    free(r->captures);
    r->captures = NULL;
    r->captureCount = 0;
    if (!captures || count == 0) return 1;
    r->captures = calloc(count, sizeof *r->captures);
    if (!r->captures) return 0;
    memcpy(r->captures, captures, count * sizeof *captures);
    r->captureCount = count;
    return 1;
}

static uint32_t Render(JKRenderer *r, const AudioBufferList *input, AudioBufferList *output,
                       const AudioTimeStamp *now, const AudioTimeStamp *outputTime);

OSStatus jk_renderer_ioproc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                            const AudioTimeStamp *inputTime, AudioBufferList *output, const AudioTimeStamp *outputTime,
                            void *clientData) {
    (void)device; (void)inputTime;
    JKRenderer *r = clientData;
    if (!r) return noErr;
    atomic_fetch_add(&r->cycles, 1);  // sequentially consistent: see jk_renderer_swap_chain
    uint64_t start = mach_absolute_time();
    uint32_t frames = Render(r, input, output, now, outputTime);
    uint64_t ticks = mach_absolute_time() - start;
    if (frames > 0 && r->sampleRate > 0) {
        float load = jk_load(ticks, r->secondsPerTick, frames, r->sampleRate);
        atomic_fetch_add_explicit(&r->busyTicks, ticks, memory_order_relaxed);
        atomic_fetch_add_explicit(&r->renderedFrames, frames, memory_order_relaxed);
        if (load > JK_OVERLOAD_LOAD) atomic_fetch_add_explicit(&r->overloads, 1, memory_order_relaxed);
        jk_raise_load(&r->peakLoad, load);
    }
    atomic_fetch_add_explicit(&r->finished, 1, memory_order_release);
    return noErr;
}

void jk_renderer_set_sample_rate(JKRenderer *r, double sampleRate) {
    r->sampleRate = sampleRate > 0 && isfinite(sampleRate) ? sampleRate : 0;
}

void jk_renderer_timing(JKRenderer *r, JKTiming *timing, int takePeak) {
    timing->frames = atomic_load_explicit(&r->renderedFrames, memory_order_relaxed);
    timing->seconds = (double)atomic_load_explicit(&r->busyTicks, memory_order_relaxed) * r->secondsPerTick;
    timing->late = atomic_load_explicit(&r->overloads, memory_order_relaxed);
    timing->peakLoad = takePeak ? Float(atomic_exchange_explicit(&r->peakLoad, 0, memory_order_relaxed))
                                : Float(atomic_load_explicit(&r->peakLoad, memory_order_relaxed));
}

/// Runs each source slot's chain on copies of its channels (lanes); a slot without one passes them through.
static void ProcessSlots(JKRenderer *r, uint32_t frames) {
    int processable = frames <= JK_MAX_FRAMES;
    for (uint32_t s = 0; s < r->slotCount; s++) {
        JKChain *chain = atomic_load(&r->slotChains[s]);
        int active = chain && jk_chain_count(chain) > 0 && processable;
        if (chain && jk_chain_count(chain) > 0 && !processable) atomic_fetch_add_explicit(&r->mismatches, 1, memory_order_relaxed);
        uint32_t first = r->slotFirst[s];
        for (uint32_t l = first; l < first + r->slotLanes[s]; l++) {
            uint32_t raw = r->laneSources[l], lane = r->rawInputs + l;
            const float *samples = raw < r->rawInputs ? r->inputs[raw] : NULL;
            uint32_t stride = raw < r->rawInputs ? r->inputStrides[raw] : 1;
            if (!active) {
                r->inputs[lane] = samples;
                r->inputStrides[lane] = stride;
                continue;
            }
            float *audio = r->lanePointers[l];
            if (samples) {
                for (uint32_t f = 0; f < frames; f++) audio[f] = samples[(size_t)f * stride];
            } else {
                memset(audio, 0, frames * sizeof *audio);
            }
            r->inputs[lane] = audio;
            r->inputStrides[lane] = 1;
        }
        if (active) jk_chain_process(chain, r->lanePointers + first, r->slotLanes[s], frames);
    }
}

/// Runs the chain after the mix on the sink's channels: copied out of the interleaved buffers and back.
static void ProcessOutputChain(JKRenderer *r, uint32_t availableOutputs, uint32_t frames) {
    JKChain *chain = atomic_load(&r->outputChain);
    if (!chain || jk_chain_count(chain) == 0) return;
    if (frames > JK_MAX_FRAMES) {
        atomic_fetch_add_explicit(&r->mismatches, 1, memory_order_relaxed);
        return;
    }
    for (uint32_t c = 0; c < r->outputChannels; c++) {
        float *audio = r->outputPointers[c];
        if (c >= availableOutputs) {
            memset(audio, 0, frames * sizeof *audio);
            continue;
        }
        const float *samples = r->outputs[c];
        uint32_t stride = r->outputStrides[c];
        for (uint32_t f = 0; f < frames; f++) audio[f] = samples[(size_t)f * stride];
    }
    jk_chain_process(chain, r->outputPointers, r->outputChannels, frames);
    for (uint32_t c = 0; c < availableOutputs; c++) {
        const float *audio = r->outputPointers[c];
        float *samples = r->outputs[c];
        uint32_t stride = r->outputStrides[c];
        for (uint32_t f = 0; f < frames; f++) samples[(size_t)f * stride] = audio[f];
    }
}

/// Adds `in` × a gain gliding from `start` to `end` over the cycle into `out`.
static inline void Mix(const float *in, uint32_t inStride, float *out, uint32_t outStride, float start, float end,
                       uint32_t frames) {
    if (start == end) {
        for (uint32_t f = 0; f < frames; f++) out[(size_t)f * outStride] += in[(size_t)f * inStride] * end;
    } else {
        float delta = (end - start) / (float)frames;
        float gain = start;
        for (uint32_t f = 0; f < frames; f++) {
            gain += delta;
            out[(size_t)f * outStride] += in[(size_t)f * inStride] * gain;
        }
    }
}

static inline float Peak(const float *samples, uint32_t stride, uint32_t frames) {
    float peak = 0;
    for (uint32_t f = 0; f < frames; f++) {
        float v = fabsf(samples[(size_t)f * stride]);
        if (v > peak) peak = v;
    }
    return peak;
}

/// Mixes each bus from its routes (no master gain), then runs its chain, bus after bus. While silent, or when the
/// cycle is longer than the bus buffers, bus lanes read as nothing.
static void ProcessBuses(JKRenderer *r, uint32_t frames, uint32_t availableInputs, int silent) {
    if (!r->busCount) return;
    int processable = frames <= JK_MAX_FRAMES;
    if (!processable) atomic_fetch_add_explicit(&r->mismatches, 1, memory_order_relaxed);
    int active = processable && !silent;
    for (uint32_t b = 0; b < r->busCount; b++) {
        uint32_t first = r->busFirst[b], lanes = r->busLanes[b];
        for (uint32_t l = first; l < first + lanes; l++) {
            uint32_t input = r->busBase + l;
            if (active) memset(r->busPointers[l], 0, frames * sizeof(float));
            r->inputs[input] = active ? r->busPointers[l] : NULL;
            r->inputStrides[input] = 1;
        }
        for (uint32_t k = r->stageFirst[b]; k < r->stageFirst[b + 1]; k++) {
            uint32_t i = r->routeOrder[k];
            uint32_t s = r->sources[i], lane = r->destinations[i] - r->outputChannels;
            float start = r->currentGains[i];
            float end = Float(atomic_load_explicit(&r->targetGains[i], memory_order_relaxed));
            r->currentGains[i] = end;
            if (!active || s >= availableInputs || !r->inputs[s] || (start == 0 && end == 0)) continue;
            Mix(r->inputs[s], r->inputStrides[s], r->busPointers[lane], 1, start, end, frames);
        }
        if (!active) continue;
        for (uint32_t l = first; l < first + lanes; l++) {
            float peak = Peak(r->busPointers[l], 1, frames);
            if (peak > 0 && isfinite(peak)) RaisePeak(&r->busInputPeaks[l], peak);
        }
        JKChain *chain = atomic_load(&r->busChains[b]);
        if (chain && jk_chain_count(chain) > 0) jk_chain_process(chain, r->busPointers + first, lanes, frames);
        for (uint32_t l = first; l < first + lanes; l++) {
            float peak = Peak(r->busPointers[l], 1, frames);
            if (peak > 0 && isfinite(peak)) RaisePeak(&r->inputPeaks[r->busBase + l], peak);
        }
    }
}

static uint32_t Render(JKRenderer *r, const AudioBufferList *input, AudioBufferList *output,
                       const AudioTimeStamp *now, const AudioTimeStamp *outputTime) {

    uint32_t frames = UINT32_MAX;
    uint32_t outputCount = 0;
    if (output) {
        for (UInt32 b = 0; b < output->mNumberBuffers; b++) {
            AudioBuffer *buffer = &output->mBuffers[b];
            if (!buffer->mData || buffer->mNumberChannels == 0) continue;
            memset(buffer->mData, 0, buffer->mDataByteSize);  // other sub-devices' outputs stay silent
            uint32_t channels = buffer->mNumberChannels;
            uint32_t bufferFrames = buffer->mDataByteSize / (uint32_t)(sizeof(float) * channels);
            if (bufferFrames < frames) frames = bufferFrames;
            for (uint32_t c = 0; c < channels; c++, outputCount++) {
                if (outputCount < r->outputChannels) {
                    r->outputs[outputCount] = (float *)buffer->mData + c;
                    r->outputStrides[outputCount] = channels;
                }
            }
        }
    }
    uint32_t inputCount = 0;
    if (input) {
        for (UInt32 b = 0; b < input->mNumberBuffers; b++) {
            const AudioBuffer *buffer = &input->mBuffers[b];
            uint32_t channels = buffer->mNumberChannels;
            if (channels == 0) continue;
            uint32_t bufferFrames = buffer->mData ? buffer->mDataByteSize / (uint32_t)(sizeof(float) * channels) : 0;
            if (buffer->mData && bufferFrames < frames) frames = bufferFrames;
            for (uint32_t c = 0; c < channels; c++, inputCount++) {
                if (inputCount < r->inputChannels) {
                    r->inputs[inputCount] = buffer->mData ? (const float *)buffer->mData + c : NULL;
                    r->inputStrides[inputCount] = channels;
                }
            }
        }
    }
    if (inputCount != r->inputChannels || outputCount < r->outputChannels)
        atomic_fetch_add_explicit(&r->mismatches, 1, memory_order_relaxed);
    if (frames == UINT32_MAX || frames == 0) return 0;
    for (uint32_t c = inputCount; c < r->inputChannels; c++) r->inputs[c] = NULL;  // missing from the aggregate
    // Converted sources follow the aggregate's channels, read at this cycle's length.
    int convertible = frames <= JK_MAX_FRAMES;
    if (!convertible && r->converterCount) atomic_fetch_add_explicit(&r->mismatches, 1, memory_order_relaxed);
    for (uint32_t i = 0; i < r->captureCount; i++) jk_capture_pump(r->captures[i]);
    for (uint32_t i = 0, channel = r->inputChannels; i < r->converterCount; i++) {
        JKConverter *converter = r->converters[i];
        float *audio = r->converted + (size_t)(channel - r->inputChannels) * JK_MAX_FRAMES;
        if (convertible) jk_converter_read(converter, audio, JK_MAX_FRAMES, frames, now, outputTime);
        for (uint32_t c = 0; c < jk_converter_channels(converter); c++, channel++) {
            r->inputs[channel] = convertible ? audio + (size_t)c * JK_MAX_FRAMES : NULL;
            r->inputStrides[channel] = 1;
        }
    }
    ProcessSlots(r, frames);
    uint32_t availableInputs = r->totalInputs;
    uint32_t availableOutputs = outputCount < r->outputChannels ? outputCount : r->outputChannels;

    // With source slots, routes read the lanes: meter those (after the sources' effects). Bus lanes are metered
    // as their buses run.
    for (uint32_t c = r->laneCount ? r->rawInputs : 0; c < r->busBase; c++) {
        const float *samples = r->inputs[c];
        if (!samples) continue;
        float peak = Peak(samples, r->inputStrides[c], frames);
        if (peak > 0 && isfinite(peak)) RaisePeak(&r->inputPeaks[c], peak);
    }

    float fadeTarget = Float(atomic_load_explicit(&r->fadeTarget, memory_order_acquire));
    float fadeStart = r->fade;
    int silent = fadeStart == 0 && fadeTarget == 0;  // faded out: outputs stay zeroed

    ProcessBuses(r, frames, availableInputs, silent);

    float masterStart = r->currentMaster;
    float masterEnd = Float(atomic_load_explicit(&r->targetMaster, memory_order_relaxed));
    for (uint32_t k = r->stageFirst[r->busCount]; k < r->stageFirst[r->busCount + 1]; k++) {
        uint32_t i = r->routeOrder[k];
        uint32_t s = r->sources[i], d = r->destinations[i];
        float target = Float(atomic_load_explicit(&r->targetGains[i], memory_order_relaxed));
        float start = r->currentGains[i] * masterStart;
        float end = target * masterEnd;
        r->currentGains[i] = target;
        if (silent || s >= availableInputs || d >= availableOutputs || !r->inputs[s]) continue;
        if (start == 0 && end == 0) continue;
        Mix(r->inputs[s], r->inputStrides[s], r->outputs[d], r->outputStrides[d], start, end, frames);
    }
    r->currentMaster = masterEnd;
    if (!silent) ProcessOutputChain(r, availableOutputs, frames);

    if (!silent && !(fadeStart == 1 && fadeTarget == 1)) {
        float rampFrames = (float)atomic_load_explicit(&r->fadeFrames, memory_order_relaxed);
        float fadeStep = 1.0f / (rampFrames > 0 ? rampFrames : 1.0f);
        for (uint32_t c = 0; c < availableOutputs; c++) {
            float *samples = r->outputs[c];
            uint32_t stride = r->outputStrides[c];
            float gain = fadeStart;
            for (uint32_t f = 0; f < frames; f++) {
                if (gain < fadeTarget) {
                    gain += fadeStep;
                    if (gain > fadeTarget) gain = fadeTarget;
                } else if (gain > fadeTarget) {
                    gain -= fadeStep;
                    if (gain < fadeTarget) gain = fadeTarget;
                }
                samples[(size_t)f * stride] *= gain;
            }
        }
        float travel = fadeStep * (float)frames, distance = fadeTarget - fadeStart;
        r->fade = fabsf(distance) <= travel ? fadeTarget : fadeStart + (distance > 0 ? travel : -travel);
        atomic_store_explicit(&r->fadeLevel, Bits(r->fade), memory_order_relaxed);
    }

    for (uint32_t c = 0; c < availableOutputs; c++) {
        float peak = Peak(r->outputs[c], r->outputStrides[c], frames);
        if (peak > 0 && isfinite(peak)) RaisePeak(&r->outputPeaks[c], peak);
    }
    return frames;
}
