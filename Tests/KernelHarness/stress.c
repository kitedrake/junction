// Stress test for the render kernel's sample-rate converter, built with address and undefined-behaviour sanitizers
// by test.sh: random buffer sizes on both sides, stalls of either side, odd buffer layouts and every pair of common
// rates, through a renderer that mixes converted channels. Any out-of-bounds access stops the run; the output must
// stay finite and bounded. Then effect chains are swapped in and out from one thread while another renders through
// them: a chain freed too early is a use-after-free the address sanitizer reports. Then a correction stage's settings
// blocks are swapped the same way while it cross-fades between them. Then the same with sub-mix buses: chains swapped
// in slots, buses and after the mix while route and master gains change. Last, calibration takes are started and stopped
// from one thread while another runs the measurement IOProc with random buffer sizes, layouts and lost buffers.
#include "JunctionKernel.h"

#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static uint64_t state = 0x9E3779B97F4A7C15ull;
static uint32_t Random(uint32_t below) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return (uint32_t)(state % below);
}

static int failures = 0;
#define CHECK(condition, ...) do { if (!(condition)) { failures++; printf("FAIL " __VA_ARGS__); printf("\n"); } } while (0)

// MARK: Chains swapped while rendering

typedef struct {
    JKRenderer *renderer;
    _Atomic int stop;
    _Atomic uint64_t rendered;
    int finite;
} ChainRun;

static void *RenderLoop(void *argument) {
    ChainRun *run = argument;
    static float input[(JK_MAX_FRAMES + 512) * 2], output[(JK_MAX_FRAMES + 512) * 2];
    uint64_t seed = 0x2545F4914F6CDD1Dull;
    while (!atomic_load(&run->stop)) {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17;
        uint32_t frames = 1 + (uint32_t)(seed % (JK_MAX_FRAMES + 300));  // now and then longer than chains take
        for (uint32_t i = 0; i < frames * 2; i++) input[i] = 0.25f * (float)((i * 7919) % 200) / 100.0f - 0.25f;
        AudioBufferList in = {1, {{2, frames * 8, input}}};
        AudioBufferList out = {1, {{2, frames * 8, output}}};
        AudioTimeStamp time = {0};
        jk_renderer_ioproc(0, &time, &in, &time, &out, &time, run->renderer);
        for (uint32_t i = 0; i < frames * 2; i++) if (!isfinite(output[i])) run->finite = 0;
        atomic_fetch_add(&run->rendered, 1);
    }
    return NULL;
}

/// Settings for a correction stage: random stable peaking biquads, delays (some beyond what the stage holds) and
/// levels, for a random number of channels.
static JKCorrection *RandomCorrection(double sampleRate) {
    JKCorrection *correction = jk_correction_create(1 + Random(3));
    if (!correction) return NULL;
    for (uint32_t c = 0; c < jk_correction_channels(correction); c++) {
        uint32_t sections = Random(JK_CORRECTION_MAX_SECTIONS + 1);
        double coefficients[JK_CORRECTION_MAX_SECTIONS * 5];
        for (uint32_t k = 0; k < sections; k++) {
            double frequency = 20 * pow(1000, Random(1000) / 1000.0), q = 0.3 + Random(100) / 10.0;
            double a = pow(10, ((double)Random(300) - 150) / 400), w = 2 * M_PI * frequency / sampleRate;
            double alpha = sin(w) / (2 * q), a0 = 1 + alpha / a;
            double *b = coefficients + k * 5;
            b[0] = (1 + alpha * a) / a0; b[1] = -2 * cos(w) / a0; b[2] = (1 - alpha * a) / a0;
            b[3] = -2 * cos(w) / a0; b[4] = (1 - alpha / a) / a0;
        }
        jk_correction_set_channel(correction, c, coefficients, sections, Random(3000), (float)Random(100) / 100.0f);
    }
    jk_correction_set_preamp(correction, 0.5f);
    return correction;
}

static JKChain *RandomChain(uint32_t channels) {
    JKChain *chain = jk_chain_create(channels, 48000, 6);
    if (!chain) return NULL;
    uint32_t stages = Random(6);
    for (uint32_t i = 0; i < stages; i++) {
        int stage = jk_chain_add(chain, (JKEffectKind)(JK_EFFECT_GAIN + Random(5)));
        if (stage < 0) continue;
        jk_chain_set_parameter(chain, (uint32_t)stage, 0, (float)Random(100) / 50.0f);
        jk_chain_set_bypass(chain, (uint32_t)stage, Random(4) == 0);
        uint64_t ticket;
        if (Random(2)) jk_chain_swap_correction(chain, (uint32_t)stage, RandomCorrection(48000), &ticket);
    }
    return chain;
}

static void StressChains(void) {
    // Two stereo sources on lanes (slots 0 and 1), mixed into a stereo sink with a chain after the mix.
    uint32_t slotChannels[] = {2, 2}, laneSources[] = {0, 1, 1, 0};
    uint32_t sources[] = {2, 3, 4, 5}, destinations[] = {0, 1, 0, 1};
    float gains[] = {0.5f, 0.5f, 0.5f, 0.5f};
    ChainRun run = {.renderer = jk_renderer_create_slots(2, 2, 4, sources, destinations, gains, NULL, 0, 2, slotChannels,
                                                         laneSources),
                    .finite = 1};
    CHECK(run.renderer != NULL, "renderer with slots");
    if (!run.renderer) return;
    enum { Pending = 64 };
    struct { JKChain *chain; uint64_t ticket; } retired[Pending];
    int retiredCount = 0;
    uint64_t swaps = 0, handedBackWrong = 0;
    JKChain *live[3] = {NULL, NULL, NULL};
    pthread_t thread;
    pthread_create(&thread, NULL, RenderLoop, &run);
    uint64_t start = mach_absolute_time();
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    while ((double)(mach_absolute_time() - start) * timebase.numer / timebase.denom < 1.5e9) {
        uint32_t which = Random(3), slot = which == 2 ? JK_OUTPUT_CHAIN : which;
        uint64_t ticket;
        JKChain *chain = Random(5) == 0 ? NULL : RandomChain(2);
        JKChain *old = jk_renderer_swap_chain(run.renderer, slot, chain, &ticket);
        if (old != live[which]) handedBackWrong++;
        live[which] = chain;
        swaps++;
        if (old) {
            if (retiredCount == Pending) {  // wait for the oldest, as the router would on its next pass
                while (!jk_renderer_is_done_with(run.renderer, retired[0].ticket)) {}
                jk_chain_destroy(retired[0].chain);
                memmove(retired, retired + 1, sizeof retired[0] * (Pending - 1));
                retiredCount--;
            }
            retired[retiredCount].chain = old;
            retired[retiredCount].ticket = ticket;
            retiredCount++;
        }
        for (int i = 0; i < retiredCount;) {
            if (jk_renderer_is_done_with(run.renderer, retired[i].ticket)) {
                jk_chain_destroy(retired[i].chain);
                retired[i] = retired[--retiredCount];
            } else {
                i++;
            }
        }
        // Parameters and bypass change on the live chains while they render: atomics only.
        for (int i = 0; i < 3; i++) {
            if (!live[i] || !jk_chain_count(live[i])) continue;
            jk_chain_set_parameter(live[i], 0, 0, (float)Random(100) / 100.0f);
            jk_chain_set_bypass(live[i], jk_chain_count(live[i]) - 1, (int)Random(2));
        }
    }
    atomic_store(&run.stop, 1);
    pthread_join(thread, NULL);
    for (int i = 0; i < retiredCount; i++) jk_chain_destroy(retired[i].chain);
    for (uint32_t slot = 0; slot < 3; slot++) {
        uint64_t ticket;
        JKChain *last = jk_renderer_swap_chain(run.renderer, slot == 2 ? JK_OUTPUT_CHAIN : slot, NULL, &ticket);
        if (last) jk_chain_destroy(last);
    }
    CHECK(run.finite, "chains: output is finite");
    CHECK(handedBackWrong == 0, "chains: swaps hand back the chain that was there");
    CHECK(atomic_load(&run.rendered) > 100, "chains: rendered while swapping");
    printf("ok   chains: %llu swaps over %llu IO cycles\n", (unsigned long long)swaps,
           (unsigned long long)atomic_load(&run.rendered));
    jk_renderer_destroy(run.renderer);
}

// MARK: Buses: chains and gains changed while rendering

static void StressBuses(void) {
    // Two stereo sources on lanes 2…5 (slots 0 and 1). Bus 0 (stereo, lanes 6–7) mixes both sources; bus 1 (stereo,
    // lanes 8–9) takes bus 0 and source 1; bus 2 (mono, lane 10) folds bus 1 down. All three buses reach the sink.
    uint32_t slotChannels[] = {2, 2}, laneSources[] = {0, 1, 1, 0}, busChannels[] = {2, 2, 1};
    enum { Bus = 2 };  // destination of bus lane l: outputChannels (2) + l
    uint32_t sources[] = {2, 3, 4, 5, 6, 7, 4, 5, 8, 9, 6, 7, 8, 9, 10, 10};
    uint32_t destinations[] = {Bus + 0, Bus + 1, Bus + 0, Bus + 1, Bus + 2, Bus + 3, Bus + 2, Bus + 3, Bus + 4, Bus + 4,
                               0, 1, 0, 1, 0, 1};
    enum { Routes = sizeof sources / sizeof sources[0] };
    float gains[Routes];
    for (int i = 0; i < Routes; i++) gains[i] = 0.5f;
    ChainRun run = {.renderer = jk_renderer_create_buses(2, 2, Routes, sources, destinations, gains, NULL, 0, 2,
                                                         slotChannels, laneSources, 3, busChannels),
                    .finite = 1};
    CHECK(run.renderer != NULL, "renderer with buses");
    if (!run.renderer) return;
    CHECK(jk_renderer_bus_count(run.renderer) == 3 && jk_renderer_bus_base(run.renderer) == 6, "buses: layout");
    // A bus reading itself or a later bus is refused.
    uint32_t backwardSources[] = {8}, backwardDestinations[] = {Bus + 0};
    JKRenderer *backward = jk_renderer_create_buses(2, 2, 1, backwardSources, backwardDestinations, NULL, NULL, 0, 2,
                                                    slotChannels, laneSources, 3, busChannels);
    CHECK(backward == NULL, "buses: a route back to an earlier bus is refused");
    if (backward) jk_renderer_destroy(backward);

    enum { Pending = 64, Places = 6 };  // slots 0–1, buses 0–2, after the mix
    const uint32_t channels[Places] = {2, 2, 2, 2, 1, 2};
    struct { JKChain *chain; uint64_t ticket; } retired[Pending];
    int retiredCount = 0;
    uint64_t swaps = 0, handedBackWrong = 0;
    JKChain *live[Places] = {NULL};
    pthread_t thread;
    pthread_create(&thread, NULL, RenderLoop, &run);
    uint64_t start = mach_absolute_time();
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    while ((double)(mach_absolute_time() - start) * timebase.numer / timebase.denom < 1.5e9) {
        uint32_t which = Random(Places), slot = which == Places - 1 ? JK_OUTPUT_CHAIN : which;
        uint64_t ticket;
        JKChain *chain = Random(5) == 0 ? NULL : RandomChain(channels[which]);
        JKChain *old = jk_renderer_swap_chain(run.renderer, slot, chain, &ticket);
        if (old != live[which]) handedBackWrong++;
        live[which] = chain;
        swaps++;
        if (old) {
            if (retiredCount == Pending) {
                while (!jk_renderer_is_done_with(run.renderer, retired[0].ticket)) {}
                jk_chain_destroy(retired[0].chain);
                memmove(retired, retired + 1, sizeof retired[0] * (Pending - 1));
                retiredCount--;
            }
            retired[retiredCount].chain = old;
            retired[retiredCount].ticket = ticket;
            retiredCount++;
        }
        for (int i = 0; i < retiredCount;) {
            if (jk_renderer_is_done_with(run.renderer, retired[i].ticket)) {
                jk_chain_destroy(retired[i].chain);
                retired[i] = retired[--retiredCount];
            } else {
                i++;
            }
        }
        jk_renderer_set_route_gain(run.renderer, Random(Routes), Random(4) == 0 ? 0 : (float)Random(100) / 100.0f);
        if (Random(8) == 0) jk_renderer_set_master_gain(run.renderer, (float)Random(100) / 100.0f);
        if (Random(50) == 0) jk_renderer_fade(run.renderer, (float)Random(2), 1 + Random(4096));
        (void)jk_renderer_take_bus_input_peak(run.renderer, Random(6));  // one past the last lane too
        (void)jk_renderer_take_input_peak(run.renderer, Random(12));
    }
    atomic_store(&run.stop, 1);
    pthread_join(thread, NULL);
    for (int i = 0; i < retiredCount; i++) jk_chain_destroy(retired[i].chain);
    for (uint32_t which = 0; which < Places; which++) {
        uint64_t ticket;
        JKChain *last = jk_renderer_swap_chain(run.renderer, which == Places - 1 ? JK_OUTPUT_CHAIN : which, NULL, &ticket);
        if (last) jk_chain_destroy(last);
    }
    uint64_t ticket;
    CHECK(jk_renderer_swap_chain(run.renderer, Places, NULL, &ticket) == NULL, "buses: no slot past the last bus");
    CHECK(run.finite, "buses: output is finite");
    CHECK(handedBackWrong == 0, "buses: swaps hand back the chain that was there");
    CHECK(atomic_load(&run.rendered) > 100, "buses: rendered while swapping");
    printf("ok   buses: %llu swaps over %llu IO cycles\n", (unsigned long long)swaps,
           (unsigned long long)atomic_load(&run.rendered));
    jk_renderer_destroy(run.renderer);
}

static void StressCorrections(void) {
    // A stereo sink whose chain after the mix has a correction stage; its blocks change while another thread renders.
    uint32_t sources[] = {0, 1}, destinations[] = {0, 1};
    float gains[] = {1, 1};
    ChainRun run = {.renderer = jk_renderer_create(2, 2, 2, sources, destinations, gains), .finite = 1};
    JKChain *chain = jk_chain_create(2, 48000, 2);
    CHECK(run.renderer != NULL && chain != NULL, "corrections: renderer and chain");
    if (!run.renderer || !chain) return;
    jk_chain_add(chain, JK_EFFECT_GAIN);
    uint32_t stage = (uint32_t)jk_chain_add(chain, JK_EFFECT_CORRECTION);
    CHECK(jk_chain_correction_max_delay(chain, stage) == 2400, "corrections: 50 ms of delay at 48 kHz");
    uint64_t ticket;
    jk_renderer_swap_chain(run.renderer, JK_OUTPUT_CHAIN, chain, &ticket);
    enum { Pending = 64 };
    struct { JKCorrection *block; uint64_t ticket; } retired[Pending];
    int retiredCount = 0;
    uint64_t swaps = 0, freed = 0;
    pthread_t thread;
    pthread_create(&thread, NULL, RenderLoop, &run);
    uint64_t start = mach_absolute_time();
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    while ((double)(mach_absolute_time() - start) * timebase.numer / timebase.denom < 1.5e9) {
        JKCorrection *old = jk_chain_swap_correction(chain, stage, Random(6) == 0 ? NULL : RandomCorrection(48000), &ticket);
        swaps++;
        if (old) {
            if (retiredCount == Pending) {
                while (!jk_chain_is_done_with_correction(chain, stage, retired[0].ticket)) {}
                jk_correction_destroy(retired[0].block);
                freed++;
                memmove(retired, retired + 1, sizeof retired[0] * (Pending - 1));
                retiredCount--;
            }
            retired[retiredCount].block = old;
            retired[retiredCount].ticket = ticket;
            retiredCount++;
        }
        for (int i = 0; i < retiredCount;) {
            if (jk_chain_is_done_with_correction(chain, stage, retired[i].ticket)) {
                jk_correction_destroy(retired[i].block);
                freed++;
                retired[i] = retired[--retiredCount];
            } else {
                i++;
            }
        }
        jk_chain_set_bypass(chain, stage, Random(20) == 0);
        if (Random(4) == 0) {  // let the audio thread catch up now and then
            uint64_t rendered = atomic_load(&run.rendered);
            while (atomic_load(&run.rendered) < rendered + 2) {}
        }
    }
    atomic_store(&run.stop, 1);
    pthread_join(thread, NULL);
    for (int i = 0; i < retiredCount; i++) jk_correction_destroy(retired[i].block);
    jk_renderer_swap_chain(run.renderer, JK_OUTPUT_CHAIN, NULL, &ticket);
    jk_chain_destroy(chain);  // frees the block in place
    CHECK(run.finite, "corrections: output is finite");
    CHECK(freed > 0, "corrections: blocks the audio thread was done with were freed while it ran");
    printf("ok   corrections: %llu swaps over %llu IO cycles, %llu freed while rendering\n", (unsigned long long)swaps,
           (unsigned long long)atomic_load(&run.rendered), (unsigned long long)freed);
    jk_renderer_destroy(run.renderer);
}

// MARK: Measurement takes while IO runs

typedef struct {
    JKMeasure *measure;
    _Atomic int stop;
    float peak;
    int finite;
} MeasureRun;

static void *MeasureLoop(void *argument) {
    MeasureRun *run = argument;
    static float input[JK_MAX_FRAMES * 3], left[JK_MAX_FRAMES], right[JK_MAX_FRAMES];
    uint64_t seed = 0xD1B54A32D192ED03ull;
    double sampleTime = 0;
    while (!atomic_load(&run->stop)) {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17;
        uint32_t frames = 1 + (uint32_t)(seed % JK_MAX_FRAMES);
        if (seed % 97 == 0) sampleTime += 64;  // a lost buffer
        // The microphone (channel 2 of 3) counts frames, so a take can check it recorded them in order.
        for (uint32_t i = 0; i < frames; i++) input[3 * i + 2] = (float)fmod(sampleTime + i, 1 << 20);
        AudioBufferList in = {1, {{3, frames * 12, input}}};
        struct { UInt32 count; AudioBuffer buffers[2]; } out = {2, {{1, frames * 4, left}, {1, frames * 4, right}}};
        AudioTimeStamp time = {.mSampleTime = sampleTime, .mFlags = kAudioTimeStampSampleTimeValid};
        jk_measure_ioproc(0, &time, &in, &time, (AudioBufferList *)&out, &time, run->measure);
        for (uint32_t i = 0; i < frames; i++) {
            if (!isfinite(left[i]) || !isfinite(right[i])) run->finite = 0;
            if (fabsf(left[i]) > run->peak) run->peak = fabsf(left[i]);
            if (fabsf(right[i]) > run->peak) run->peak = fabsf(right[i]);
        }
        sampleTime += frames;
    }
    return NULL;
}

static void StressMeasurement(void) {
    enum { kCapacity = 48000 };
    MeasureRun run = {.measure = jk_measure_create(2, kCapacity), .finite = 1};
    CHECK(run.measure != NULL, "measurement created");
    if (!run.measure) return;
    CHECK(jk_measure_create(0, 0) == NULL, "a measurement needs room for a take");
    static float signal[kCapacity];
    for (int i = 0; i < kCapacity; i++) signal[i] = 0.9f * (float)sin(i * 0.01);
    pthread_t thread;
    pthread_create(&thread, NULL, MeasureLoop, &run);
    int complete = 0, stopped = 0, inOrder = 1, refused = 0;
    for (int take = 0; take < 300; take++) {
        uint32_t frames = 1 + Random(kCapacity);
        CHECK(jk_measure_start(run.measure, signal, kCapacity + 1, 0) == 0, "a take longer than the capacity is refused");
        while (!jk_measure_start(run.measure, signal, frames, Random(3))) refused++;  // the last take is still fading
        uint64_t dropouts = jk_measure_dropouts(run.measure);
        if (Random(4) == 0) {
            usleep(Random(2000));
            jk_measure_stop(run.measure);
            stopped++;
            continue;
        }
        while (!jk_measure_is_done(run.measure)) usleep(50);
        complete++;
        CHECK(jk_measure_recorded(run.measure) == frames, "a done take recorded every frame");
        if (jk_measure_dropouts(run.measure) != dropouts) continue;  // a lost buffer: the take is out of step
        const float *recording = jk_measure_recording(run.measure);
        for (uint32_t i = 1; i < frames; i++) {
            float step = recording[i] - recording[i - 1];
            if (step != 1 && step != 1 - (float)(1 << 20)) inOrder = 0;
        }
    }
    jk_measure_stop(run.measure);
    atomic_store(&run.stop, 1);
    pthread_join(thread, NULL);
    CHECK(inOrder, "takes without a lost buffer recorded the microphone in order");
    CHECK(run.finite && run.peak <= 0.9f, "output is the signal or silence (peak %g)", run.peak);
    CHECK(jk_measure_dropouts(run.measure) > 0, "lost buffers were noticed");
    printf("ok   measurement: %d takes done, %d stopped, %llu cycles, %llu dropouts\n", complete, stopped,
           (unsigned long long)jk_measure_cycles(run.measure), (unsigned long long)jk_measure_dropouts(run.measure));
    (void)refused;
    jk_measure_destroy(run.measure);
}

int main(void) {
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    double ticks = 1e9 * timebase.denom / timebase.numer;
    const double rates[] = {44100, 48000, 88200, 96000, 192000};
    float *source = malloc(sizeof(float) * 8192 * 3);
    float *sink = malloc(sizeof(float) * (JK_MAX_FRAMES + 512) * 2);
    for (int a = 0; a < 5; a++) {
        for (int b = 0; b < 5; b++) {
            if (a == b) continue;
            double in = rates[a], out = rates[b];
            JKConverter *converter = jk_converter_create(3, in, out);
            CHECK(converter != NULL, "create %g → %g", in, out);
            if (!converter) continue;
            // Aggregate: 1 input channel; converted channels 1…3; sink: 2 outputs.
            uint32_t sources[] = {0, 1, 2, 3}, destinations[] = {0, 0, 1, 1};
            float gains[] = {1, 1, 1, 0.5f};
            JKRenderer *renderer = jk_renderer_create_converting(1, 2, 4, sources, destinations, gains, &converter, 1);
            CHECK(renderer != NULL, "renderer %g → %g", in, out);
            double now = 0, nextWrite = 0, nextRead = 0, inSample = 0, outSample = 0, phase = 0;
            uint32_t writeSize = 64 + Random(2048), readSize = 32 + Random(JK_MAX_FRAMES + 400);
            float peak = 0;
            int finite = 1;
            while (now < 20) {
                int writing = nextWrite <= nextRead;
                now = writing ? nextWrite : nextRead;
                if (Random(200) == 0) writeSize = 1 + Random(8192);    // a device changes its buffer size
                if (Random(200) == 0) readSize = 1 + Random(JK_MAX_FRAMES + 400);
                if (writing) {
                    if (Random(500) != 0 || (now > 5 && now < 5.3)) {  // and sometimes misses a cycle
                        for (uint32_t f = 0; f < writeSize; f++) {
                            float value = (float)(0.5 * sin(phase)) + (float)(Random(1000)) / 10000.0f;
                            phase += 2 * M_PI * 1000 / in;
                            for (int c = 0; c < 3; c++) source[f * 3 + c] = value;
                        }
                        AudioBufferList list = {1, {{3, writeSize * 12, source}}};
                        AudioTimeStamp time = {.mSampleTime = inSample, .mHostTime = (uint64_t)(1e6 + now * ticks),
                                               .mFlags = kAudioTimeStampSampleTimeValid | kAudioTimeStampHostTimeValid};
                        jk_converter_write(converter, (now > 5 && now < 5.3) ? NULL : &list, &time);
                    }
                    inSample += writeSize;
                    nextWrite = now + writeSize / in;
                } else {
                    if (!(now > 9 && now < 10.5) && Random(300) != 0) {  // the sink stalls, then misses cycles
                        float aggregate[JK_MAX_FRAMES + 512];
                        for (uint32_t f = 0; f < readSize; f++) aggregate[f] = 0.1f;
                        AudioBufferList input = {1, {{1, readSize * 4, aggregate}}};
                        AudioBufferList output = {1, {{2, readSize * 8, sink}}};
                        AudioTimeStamp time = {.mSampleTime = outSample, .mHostTime = (uint64_t)(1e6 + now * ticks),
                                               .mFlags = kAudioTimeStampSampleTimeValid | kAudioTimeStampHostTimeValid};
                        jk_renderer_ioproc(0, &time, &input, &time, &output, &time, renderer);
                        for (uint32_t i = 0; i < readSize * 2; i++) {
                            if (!isfinite(sink[i])) finite = 0;
                            if (fabsf(sink[i]) > peak) peak = fabsf(sink[i]);
                        }
                    }
                    outSample += readSize;
                    nextRead = now + readSize / out;
                }
            }
            CHECK(finite, "%g → %g: output is finite", in, out);
            CHECK(peak < 2.5f, "%g → %g: output stays bounded (peak %g)", in, out, peak);
            CHECK(jk_renderer_cycle_count(renderer) > 0, "%g → %g: rendered", in, out);
            printf("ok   %6g → %6g Hz: peak %.2f, %llu underruns, %llu overruns, ratio %.6f\n", in, out, peak,
                   (unsigned long long)jk_converter_underrun_count(converter),
                   (unsigned long long)jk_converter_overrun_count(converter), jk_converter_ratio(converter));
            jk_renderer_destroy(renderer);
            jk_converter_destroy(converter);
        }
    }
    free(source);
    free(sink);
    StressChains();
    StressBuses();
    StressCorrections();
    StressMeasurement();
    printf(failures ? "Kernel stress test: %d failure(s).\n" : "Kernel stress test passed.\n", failures);
    return failures ? 1 : 0;
}
