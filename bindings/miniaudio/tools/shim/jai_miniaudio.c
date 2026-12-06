/*
jai_miniaudio.c: miniaudio itself and the flat API of jai_miniaudio.h, in one translation unit.

MA_API is defined as static, so miniaudio's own ma_ procedures are private to this object: only the jma_ procedures
below are global. The build passes the backend and feature macros (see tools/build_libs.jai).

Public domain or MIT-0, like miniaudio; or MIT, like the rest of jai-libs, at your option.
*/
#define MA_API static
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"

#include "jai_miniaudio.h"

#include <string.h>

/* Keeps the compiler quiet about the many static procedures nothing here calls. */
#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic ignored "-Wunused-function"
#endif

typedef char jma_assert_device_id_fits[(sizeof(ma_device_id) <= sizeof(jma_device_id)) ? 1 : -1];
typedef char jma_assert_name_fits[(MA_MAX_DEVICE_NAME_LENGTH + 1 <= 256) ? 1 : -1];

struct jma_context {
    ma_context context;
    int loopback;
};

struct jma_device {
    ma_device device;
    jma_data_proc data;
    void* user;
};

/* ---- The null loopback backend ----------------------------------------------------------------------------------

miniaudio's null backend keeps time with a timer and plays into nothing; its capture side gives silence. This one is
the null backend with its read and write wrapped: what a duplex device writes goes into a ring buffer, and what it reads
comes back out of it, after the null backend has waited as long as a real device would. So the callback's output comes
back as its input, a constant number of frames later, on miniaudio's own audio thread and through its own buffering and
format conversion: a test of the whole path that needs no sound card. One device at a time, duplex only. */

static struct {
    int in_use;
    ma_uint8* ring;
    ma_uint64 capacity;     /* bytes */
    ma_uint64 written;      /* bytes, ever */
    ma_uint64 read;         /* bytes, ever */
    ma_uint32 bytes_per_frame;
} jma_loop;

static ma_result jma_loop_enumerate(ma_context* pContext, ma_enum_devices_callback_proc callback, void* pUserData)
{
    ma_device_info info;
    MA_ZERO_OBJECT(&info);
    ma_strncpy_s(info.name, sizeof(info.name), "Null loopback playback", (size_t)-1);
    info.isDefault = MA_TRUE;
    if (!callback(pContext, ma_device_type_playback, &info, pUserData)) return MA_SUCCESS;
    MA_ZERO_OBJECT(&info);
    ma_strncpy_s(info.name, sizeof(info.name), "Null loopback capture", (size_t)-1);
    info.isDefault = MA_TRUE;
    callback(pContext, ma_device_type_capture, &info, pUserData);
    return MA_SUCCESS;
}

static ma_result jma_loop_device_init(ma_device* pDevice, const ma_device_config* pConfig, ma_device_descriptor* pPlayback, ma_device_descriptor* pCapture)
{
    ma_result result;
    ma_uint32 period;
    if (pConfig->deviceType != ma_device_type_duplex) return MA_DEVICE_TYPE_NOT_SUPPORTED;
    if (jma_loop.in_use) return MA_ALREADY_IN_USE;

    /* Both sides in the playback side's format, so the bytes go straight across. */
    if (pPlayback->format == ma_format_unknown) pPlayback->format = (pCapture->format != ma_format_unknown) ? pCapture->format : MA_DEFAULT_FORMAT;
    if (pPlayback->channels == 0) pPlayback->channels = (pCapture->channels != 0) ? pCapture->channels : MA_DEFAULT_CHANNELS;
    if (pPlayback->sampleRate == 0) pPlayback->sampleRate = (pCapture->sampleRate != 0) ? pCapture->sampleRate : MA_DEFAULT_SAMPLE_RATE;
    pCapture->format = pPlayback->format;
    pCapture->channels = pPlayback->channels;
    pCapture->sampleRate = pPlayback->sampleRate;
    if (pCapture->periodSizeInFrames == 0 && pCapture->periodSizeInMilliseconds == 0) {
        pCapture->periodSizeInFrames = pPlayback->periodSizeInFrames;
        pCapture->periodSizeInMilliseconds = pPlayback->periodSizeInMilliseconds;
    }
    MA_ZERO_MEMORY(pCapture->channelMap, sizeof(pCapture->channelMap));
    MA_ZERO_MEMORY(pPlayback->channelMap, sizeof(pPlayback->channelMap));

    result = ma_device_init__null(pDevice, pConfig, pPlayback, pCapture);
    if (result != MA_SUCCESS) return result;

    period = ma_max(pPlayback->periodSizeInFrames, pCapture->periodSizeInFrames);
    jma_loop.bytes_per_frame = ma_get_bytes_per_frame(pPlayback->format, pPlayback->channels);
    jma_loop.capacity = (ma_uint64)ma_max(period, 64) * 64 * jma_loop.bytes_per_frame;
    jma_loop.ring = (ma_uint8*)ma_calloc((size_t)jma_loop.capacity, NULL);
    if (jma_loop.ring == NULL) {
        ma_device_uninit__null(pDevice);
        return MA_OUT_OF_MEMORY;
    }
    jma_loop.written = 0;
    jma_loop.read = 0;
    jma_loop.in_use = 1;
    return MA_SUCCESS;
}

static ma_result jma_loop_device_uninit(ma_device* pDevice)
{
    ma_result result = ma_device_uninit__null(pDevice);
    ma_free(jma_loop.ring, NULL);
    MA_ZERO_OBJECT(&jma_loop);
    return result;
}

static ma_result jma_loop_write(ma_device* pDevice, const void* pFrames, ma_uint32 frameCount, ma_uint32* pFramesWritten)
{
    ma_uint64 bytes = (ma_uint64)frameCount * jma_loop.bytes_per_frame;
    ma_uint64 i;
    if (jma_loop.written - jma_loop.read + bytes > jma_loop.capacity) bytes = jma_loop.capacity - (jma_loop.written - jma_loop.read);
    for (i = 0; i < bytes; i += 1) jma_loop.ring[(jma_loop.written + i) % jma_loop.capacity] = ((const ma_uint8*)pFrames)[i];
    jma_loop.written += bytes;
    return ma_device_write__null(pDevice, pFrames, frameCount, pFramesWritten);
}

static ma_result jma_loop_read(ma_device* pDevice, void* pFrames, ma_uint32 frameCount, ma_uint32* pFramesRead)
{
    ma_uint32 got = 0;
    ma_uint64 bytes, i;
    ma_result result = ma_device_read__null(pDevice, pFrames, frameCount, &got);   /* waits, and writes silence */
    if (pFramesRead != NULL) *pFramesRead = got;
    bytes = (ma_uint64)got * jma_loop.bytes_per_frame;
    if (bytes > jma_loop.written - jma_loop.read) bytes = jma_loop.written - jma_loop.read;
    for (i = 0; i < bytes; i += 1) ((ma_uint8*)pFrames)[i] = jma_loop.ring[(jma_loop.read + i) % jma_loop.capacity];
    jma_loop.read += bytes;
    return result;
}

static ma_result jma_loop_context_init(ma_context* pContext, const ma_context_config* pConfig, ma_backend_callbacks* pCallbacks)
{
    ma_result result = ma_context_init__null(pContext, pConfig, pCallbacks);
    if (result != MA_SUCCESS) return result;
    pCallbacks->onContextEnumerateDevices = jma_loop_enumerate;
    pCallbacks->onDeviceInit = jma_loop_device_init;
    pCallbacks->onDeviceUninit = jma_loop_device_uninit;
    pCallbacks->onDeviceRead = jma_loop_read;
    pCallbacks->onDeviceWrite = jma_loop_write;
    return MA_SUCCESS;
}

/* ---- The flat API ----------------------------------------------------------------------------------------------- */

const char* jma_version(void) { return ma_version_string(); }
const char* jma_result_text(int32_t result) { return ma_result_description((ma_result)result); }

const char* jma_backend_name(int32_t backend)
{
    if (backend == JMA_BACKEND_NULL_LOOPBACK) return "Null loopback";
    return ma_get_backend_name((ma_backend)backend);
}

int32_t jma_backend_enabled(int32_t backend)
{
    if (backend == JMA_BACKEND_NULL_LOOPBACK) return 1;
    if (backend < 0 || backend > ma_backend_null) return 0;
    return ma_is_backend_enabled((ma_backend)backend) ? 1 : 0;
}

int32_t jma_context_open(const int32_t* backends, uint32_t count, jma_context** out)
{
    ma_backend list[MA_BACKEND_COUNT];
    int is_loopback[MA_BACKEND_COUNT];
    size_t n = 0, i;
    ma_result result = MA_NO_BACKEND;
    jma_context* c;

    if (out == NULL) return MA_INVALID_ARGS;
    *out = NULL;
    if (count == 0) {
        /* miniaudio's own order of preference, the null backend last. */
        result = ma_get_enabled_backends(list, MA_BACKEND_COUNT, &n);
        if (result != MA_SUCCESS) return result;
        for (i = 0; i < n; i += 1) is_loopback[i] = 0;
    } else {
        for (i = 0; i < count; i += 1) {
            if (n == MA_BACKEND_COUNT) return MA_INVALID_ARGS;
            if (backends[i] == JMA_BACKEND_NULL_LOOPBACK) {
                is_loopback[n] = 1;
                list[n++] = ma_backend_custom;
            } else if (backends[i] >= 0 && backends[i] <= ma_backend_null) {
                is_loopback[n] = 0;
                list[n++] = (ma_backend)backends[i];
            } else {
                return MA_INVALID_ARGS;
            }
        }
    }

    c = (jma_context*)ma_calloc(sizeof(jma_context), NULL);
    if (c == NULL) return MA_OUT_OF_MEMORY;
    /* One backend at a time, each on a zeroed context. miniaudio 0.11.26 tries a list in one ma_context, whose backend
    union isn't cleared between attempts: after PulseAudio fails, JACK's initialization frees a pointer PulseAudio
    left there, and crashes. */
    for (i = 0; i < n; i += 1) {
        ma_context_config config = ma_context_config_init();
        if (is_loopback[i]) config.custom.onContextInit = jma_loop_context_init;
        MA_ZERO_OBJECT(&c->context);
        result = ma_context_init(&list[i], 1, &config, &c->context);
        if (result == MA_SUCCESS) {
            c->loopback = is_loopback[i];
            *out = c;
            return MA_SUCCESS;
        }
    }
    ma_free(c, NULL);
    return (n == 1) ? result : MA_NO_BACKEND;
}

void jma_context_close(jma_context* c)
{
    if (c == NULL) return;
    ma_context_uninit(&c->context);
    ma_free(c, NULL);
}

static int32_t jma_backend_of(const ma_context* context, int loopback)
{
    if (context->backend == ma_backend_custom && loopback) return JMA_BACKEND_NULL_LOOPBACK;
    return (int32_t)context->backend;
}

int32_t jma_context_backend(const jma_context* c)
{
    if (c == NULL) return -1;
    return jma_backend_of(&c->context, c->loopback);
}

static void jma_copy_info(jma_device_info* out, const ma_device_info* in)
{
    ma_uint32 i;
    memset(out, 0, sizeof(*out));
    memcpy(out->id.bytes, &in->id, sizeof(in->id));
    ma_strncpy_s(out->name, sizeof(out->name), in->name, (size_t)-1);
    out->is_default = in->isDefault ? 1 : 0;
    out->native_format_count = ma_min(in->nativeDataFormatCount, 64);
    for (i = 0; i < out->native_format_count; i += 1) {
        out->native_formats[i].format = (int32_t)in->nativeDataFormats[i].format;
        out->native_formats[i].channels = in->nativeDataFormats[i].channels;
        out->native_formats[i].sample_rate = in->nativeDataFormats[i].sampleRate;
        out->native_formats[i].flags = in->nativeDataFormats[i].flags;
    }
}

int32_t jma_context_devices(jma_context* c, int32_t kind, jma_device_info* out, uint32_t capacity, uint32_t* count)
{
    ma_device_info* playback;
    ma_device_info* capture;
    ma_uint32 playback_count = 0, capture_count = 0, n, i;
    ma_device_info* list;
    ma_result result;
    if (count) *count = 0;
    if (c == NULL || (kind != ma_device_type_playback && kind != ma_device_type_capture)) return MA_INVALID_ARGS;
    result = ma_context_get_devices(&c->context, &playback, &playback_count, &capture, &capture_count);
    if (result != MA_SUCCESS) return result;
    list = (kind == ma_device_type_playback) ? playback : capture;
    n = (kind == ma_device_type_playback) ? playback_count : capture_count;
    for (i = 0; i < n && i < capacity; i += 1) jma_copy_info(&out[i], &list[i]);
    if (count) *count = n;
    return MA_SUCCESS;
}

int32_t jma_context_device_info(jma_context* c, int32_t kind, const jma_device_id* id, jma_device_info* out)
{
    ma_device_info info;
    ma_result result;
    if (c == NULL || out == NULL || (kind != ma_device_type_playback && kind != ma_device_type_capture)) return MA_INVALID_ARGS;
    MA_ZERO_OBJECT(&info);
    result = ma_context_get_device_info(&c->context, (ma_device_type)kind, (const ma_device_id*)(id ? id->bytes : NULL), &info);
    if (result != MA_SUCCESS) return result;
    jma_copy_info(out, &info);
    return MA_SUCCESS;
}

static void jma_on_data(ma_device* d, void* output, const void* input, ma_uint32 frames)
{
    jma_device* j = (jma_device*)d->pUserData;
    if (j->data) j->data(j->user, output, input, frames);
}

int32_t jma_device_open(jma_context* c, const jma_device_config* in, jma_device** out)
{
    ma_device_config config;
    ma_result result;
    jma_device* j;
    if (in == NULL || out == NULL) return MA_INVALID_ARGS;
    *out = NULL;
    if (in->kind < ma_device_type_playback || in->kind > ma_device_type_loopback) return MA_INVALID_ARGS;
    j = (jma_device*)ma_calloc(sizeof(jma_device), NULL);
    if (j == NULL) return MA_OUT_OF_MEMORY;
    j->data = in->data;
    j->user = in->user;

    config = ma_device_config_init((ma_device_type)in->kind);
    config.playback.format = (ma_format)in->playback_format;
    config.capture.format = (ma_format)in->capture_format;
    config.playback.channels = in->playback_channels;
    config.capture.channels = in->capture_channels;
    config.sampleRate = in->sample_rate;
    config.periodSizeInFrames = in->period_frames;
    config.periodSizeInMilliseconds = in->period_ms;
    config.periods = in->periods;
    config.performanceProfile = in->performance_profile ? ma_performance_profile_conservative : ma_performance_profile_low_latency;
    config.playback.shareMode = in->playback_share_mode ? ma_share_mode_exclusive : ma_share_mode_shared;
    config.capture.shareMode = in->capture_share_mode ? ma_share_mode_exclusive : ma_share_mode_shared;
    config.playback.pDeviceID = (const ma_device_id*)(in->playback_id ? in->playback_id->bytes : NULL);
    config.capture.pDeviceID = (const ma_device_id*)(in->capture_id ? in->capture_id->bytes : NULL);
    config.noPreSilencedOutputBuffer = in->no_pre_silenced_output ? MA_TRUE : MA_FALSE;
    config.noClip = in->no_clip ? MA_TRUE : MA_FALSE;
    config.noFixedSizedCallback = in->no_fixed_sized_callback ? MA_TRUE : MA_FALSE;
    config.noDisableDenormals = in->no_disable_denormals ? MA_TRUE : MA_FALSE;
    config.dataCallback = jma_on_data;
    config.pUserData = j;

    result = ma_device_init(c ? &c->context : NULL, &config, &j->device);
    if (result != MA_SUCCESS) {
        ma_free(j, NULL);
        return result;
    }
    *out = j;
    return MA_SUCCESS;
}

void jma_device_close(jma_device* j)
{
    if (j == NULL) return;
    ma_device_uninit(&j->device);
    ma_free(j, NULL);
}

int32_t jma_device_start(jma_device* j) { return j ? ma_device_start(&j->device) : MA_INVALID_ARGS; }
int32_t jma_device_stop(jma_device* j) { return j ? ma_device_stop(&j->device) : MA_INVALID_ARGS; }
int32_t jma_device_state(jma_device* j) { return j ? (int32_t)ma_device_get_state(&j->device) : 0; }

void jma_device_get_props(jma_device* j, jma_device_props* out)
{
    ma_device* d;
    memset(out, 0, sizeof(*out));
    if (j == NULL) return;
    d = &j->device;
    out->backend = jma_backend_of(d->pContext, d->pContext->backend == ma_backend_custom && d->pContext->callbacks.onDeviceInit == jma_loop_device_init);
    out->sample_rate = d->sampleRate;
    if (d->type == ma_device_type_playback || d->type == ma_device_type_duplex) {
        out->playback_format = (int32_t)d->playback.format;
        out->playback_channels = d->playback.channels;
        out->playback_internal_sample_rate = d->playback.internalSampleRate;
        out->playback_internal_channels = d->playback.internalChannels;
        out->playback_period_frames = d->playback.internalPeriodSizeInFrames;
        out->playback_periods = d->playback.internalPeriods;
        ma_strncpy_s(out->playback_name, sizeof(out->playback_name), d->playback.name, (size_t)-1);
    }
    if (d->type == ma_device_type_capture || d->type == ma_device_type_duplex || d->type == ma_device_type_loopback) {
        out->capture_format = (int32_t)d->capture.format;
        out->capture_channels = d->capture.channels;
        out->capture_internal_sample_rate = d->capture.internalSampleRate;
        out->capture_internal_channels = d->capture.internalChannels;
        out->capture_period_frames = d->capture.internalPeriodSizeInFrames;
        out->capture_periods = d->capture.internalPeriods;
        ma_strncpy_s(out->capture_name, sizeof(out->capture_name), d->capture.name, (size_t)-1);
    }
}

/* ---- Decoding --------------------------------------------------------------------------------------------------- */

static int32_t jma_decode_all(ma_decoder* decoder, float** frames, uint64_t* frame_count, uint32_t* out_channels, uint32_t* out_sample_rate)
{
    ma_format format;
    ma_uint32 channels, rate;
    ma_uint64 capacity = 0, count = 0;
    float* data = NULL;
    ma_result result = ma_decoder_get_data_format(decoder, &format, &channels, &rate, NULL, 0);
    if (result != MA_SUCCESS) return result;
    if (channels == 0) return MA_INVALID_DATA;
    for (;;) {
        ma_uint64 got = 0;
        if (count == capacity) {
            ma_uint64 grown = capacity ? capacity * 2 : 65536;
            float* bigger = (float*)ma_realloc(data, (size_t)(grown * channels * sizeof(float)), NULL);
            if (bigger == NULL) { ma_free(data, NULL); return MA_OUT_OF_MEMORY; }
            data = bigger;
            capacity = grown;
        }
        result = ma_decoder_read_pcm_frames(decoder, data + count * channels, capacity - count, &got);
        count += got;
        if (result == MA_AT_END || got == 0) break;
        if (result != MA_SUCCESS) { ma_free(data, NULL); return result; }
    }
    *frames = data;
    *frame_count = count;
    *out_channels = channels;
    *out_sample_rate = rate;
    return MA_SUCCESS;
}

int32_t jma_decode_memory(const void* bytes, uint64_t size, uint32_t channels, uint32_t sample_rate,
                          float** frames, uint64_t* frame_count, uint32_t* out_channels, uint32_t* out_sample_rate)
{
    ma_decoder decoder;
    ma_decoder_config config = ma_decoder_config_init(ma_format_f32, channels, sample_rate);
    ma_result result;
    if (!frames || !frame_count || !out_channels || !out_sample_rate) return MA_INVALID_ARGS;
    *frames = NULL; *frame_count = 0; *out_channels = 0; *out_sample_rate = 0;
    result = ma_decoder_init_memory(bytes, (size_t)size, &config, &decoder);
    if (result != MA_SUCCESS) return result;
    result = jma_decode_all(&decoder, frames, frame_count, out_channels, out_sample_rate);
    ma_decoder_uninit(&decoder);
    return result;
}

int32_t jma_decode_file(const char* path, uint32_t channels, uint32_t sample_rate,
                        float** frames, uint64_t* frame_count, uint32_t* out_channels, uint32_t* out_sample_rate)
{
    ma_decoder decoder;
    ma_decoder_config config = ma_decoder_config_init(ma_format_f32, channels, sample_rate);
    ma_result result;
    if (!path || !frames || !frame_count || !out_channels || !out_sample_rate) return MA_INVALID_ARGS;
    *frames = NULL; *frame_count = 0; *out_channels = 0; *out_sample_rate = 0;
    result = ma_decoder_init_file(path, &config, &decoder);
    if (result != MA_SUCCESS) return result;
    result = jma_decode_all(&decoder, frames, frame_count, out_channels, out_sample_rate);
    ma_decoder_uninit(&decoder);
    return result;
}

void jma_free(void* p) { ma_free(p, NULL); }
