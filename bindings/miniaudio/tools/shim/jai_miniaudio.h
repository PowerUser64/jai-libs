/*
jai_miniaudio.h: a small, flat C API over miniaudio, for the Jai binding in bindings/miniaudio.

miniaudio's own structs (ma_context, ma_device, ma_device_config) hold a union of every backend's state, so their
size and layout differ between Windows, macOS and Linux. Generated Jai declarations of them would be right on one
platform only. This header uses fixed-size types and layouts of its own instead, the same on every platform, and
jai_miniaudio.c translates. Everything of miniaudio's but these jma_ procedures is static inside the archive, so it
can't clash with another copy of miniaudio in the same program.

Integer values of kinds, formats, backends and results are miniaudio's own (ma_device_type, ma_format, ma_backend,
ma_result), except JMA_BACKEND_NULL_LOOPBACK, which is this shim's.

Public domain or MIT-0, like miniaudio; or MIT, like the rest of jai-libs, at your option.
*/
#ifndef JAI_MINIAUDIO_H
#define JAI_MINIAUDIO_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* miniaudio's null backend, with what is played coming back as capture: see jai_miniaudio.c. Duplex devices only. */
#define JMA_BACKEND_NULL_LOOPBACK 1000

typedef struct jma_context jma_context;
typedef struct jma_device jma_device;

/* An opaque device id: a copy of miniaudio's ma_device_id, which is at most 256 bytes on every platform. */
typedef struct jma_device_id {
    uint8_t bytes[256];
} jma_device_id;

typedef struct jma_native_format {
    int32_t format;         /* ma_format; 0 means any */
    uint32_t channels;      /* 0 means any */
    uint32_t sample_rate;   /* 0 means any */
    uint32_t flags;         /* 2: supported in exclusive mode */
} jma_native_format;

typedef struct jma_device_info {
    jma_device_id id;
    char name[256];
    int32_t is_default;
    uint32_t native_format_count;       /* filled in by jma_context_device_info only */
    jma_native_format native_formats[64];
} jma_device_info;

/* Called on miniaudio's audio thread for each period: `frames` frames of interleaved samples. `output` is null for a
capture device and `input` for a playback device. */
typedef void (*jma_data_proc)(void* user, void* output, const void* input, uint32_t frames);

typedef struct jma_device_config {
    int32_t kind;                   /* ma_device_type: 1 playback, 2 capture, 3 duplex, 4 loopback */
    int32_t playback_format;        /* ma_format; 0 for the device's own */
    int32_t capture_format;
    uint32_t playback_channels;     /* 0 for the device's own */
    uint32_t capture_channels;
    uint32_t sample_rate;           /* 0 for the device's own */
    uint32_t period_frames;         /* 0 for the default, from period_ms or the performance profile */
    uint32_t period_ms;
    uint32_t periods;               /* 0 for the default */
    int32_t performance_profile;    /* 0 low latency, 1 conservative */
    int32_t playback_share_mode;    /* 0 shared, 1 exclusive */
    int32_t capture_share_mode;
    const jma_device_id* playback_id;   /* null for the default device */
    const jma_device_id* capture_id;
    int32_t no_pre_silenced_output;
    int32_t no_clip;
    int32_t no_fixed_sized_callback;
    int32_t no_disable_denormals;
    jma_data_proc data;
    void* user;
} jma_device_config;

/* What a device settled on. "Internal" values are the backend's; the others are what the callback sees. */
typedef struct jma_device_props {
    int32_t backend;
    uint32_t sample_rate;
    int32_t playback_format;
    int32_t capture_format;
    uint32_t playback_channels;
    uint32_t capture_channels;
    uint32_t playback_internal_sample_rate;
    uint32_t capture_internal_sample_rate;
    uint32_t playback_internal_channels;
    uint32_t capture_internal_channels;
    uint32_t playback_period_frames;
    uint32_t capture_period_frames;
    uint32_t playback_periods;
    uint32_t capture_periods;
    char playback_name[256];
    char capture_name[256];
} jma_device_props;

const char* jma_version(void);
const char* jma_result_text(int32_t result);
const char* jma_backend_name(int32_t backend);
int32_t jma_backend_enabled(int32_t backend);

/* `backends` in order of preference, or null and 0 for miniaudio's default order. */
int32_t jma_context_open(const int32_t* backends, uint32_t count, jma_context** out);
void jma_context_close(jma_context* context);
int32_t jma_context_backend(const jma_context* context);

/* Fills up to `capacity` entries of `out` with `kind`'s devices (1 playback, 2 capture), and sets `count` to how many
there are, which may be more. */
int32_t jma_context_devices(jma_context* context, int32_t kind, jma_device_info* out, uint32_t capacity, uint32_t* count);
/* Everything the backend knows of one device, native formats included. `id` null for the default. */
int32_t jma_context_device_info(jma_context* context, int32_t kind, const jma_device_id* id, jma_device_info* out);

/* `context` may be null, for a context of the device's own with the default backends. */
int32_t jma_device_open(jma_context* context, const jma_device_config* config, jma_device** out);
void jma_device_close(jma_device* device);
int32_t jma_device_start(jma_device* device);
int32_t jma_device_stop(jma_device* device);
/* ma_device_state: 0 uninitialized, 1 stopped, 2 started, 3 starting, 4 stopping */
int32_t jma_device_state(jma_device* device);
void jma_device_get_props(jma_device* device, jma_device_props* out);

/* Decodes WAV, FLAC or MP3 to interleaved float32, at `channels` and `sample_rate` (0 for the file's own). The frames
come from malloc: free them with jma_free. */
int32_t jma_decode_memory(const void* data, uint64_t size, uint32_t channels, uint32_t sample_rate,
                          float** frames, uint64_t* frame_count, uint32_t* out_channels, uint32_t* out_sample_rate);
int32_t jma_decode_file(const char* path, uint32_t channels, uint32_t sample_rate,
                        float** frames, uint64_t* frame_count, uint32_t* out_channels, uint32_t* out_sample_rate);
void jma_free(void* p);

#ifdef __cplusplus
}
#endif
#endif
