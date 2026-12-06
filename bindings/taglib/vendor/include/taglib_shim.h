/* The C API this binding wraps: a small extern "C" layer over TagLib's C++ API, in tools/taglib_shim.cpp. It is this
 * binding's own code, not upstream's, and tools/generate.jai turns it into c/module.jai.
 *
 * Strings are UTF-8, passed as a pointer and a byte count, never relying on a terminating zero. Every procedure that
 * can fail returns one of the TAGLIB_SHIM_ codes; the message for the last failure on this thread is in
 * taglib_shim_last_message. Pointers handed out stay valid until the next call on the same object, or until it is
 * freed, as each comment says. No C++ exception ever leaves this API: each entry point catches them and returns
 * TAGLIB_SHIM_OUT_OF_MEMORY or TAGLIB_SHIM_OTHER. */
#ifndef TAGLIB_SHIM_H
#define TAGLIB_SHIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct taglib_shim_file taglib_shim_file;             /* An open file and TagLib's view of it. */
typedef struct taglib_shim_properties taglib_shim_properties; /* A copy of a property map: keys with lists of values. */
typedef struct taglib_shim_pictures taglib_shim_pictures;     /* A copy of a list of embedded pictures. */

enum {
    TAGLIB_SHIM_OK = 0,
    TAGLIB_SHIM_NOT_FOUND = 1,          /* No file at that path. */
    TAGLIB_SHIM_PERMISSION_DENIED = 2,  /* The file is there but can't be opened for reading. */
    TAGLIB_SHIM_UNSUPPORTED_FORMAT = 3, /* Not a format TagLib knows. */
    TAGLIB_SHIM_INVALID_FILE = 4,       /* It looks like a format TagLib knows, but it is damaged or truncated. */
    TAGLIB_SHIM_READ_ONLY = 5,          /* Saving a file that could only be opened for reading. */
    TAGLIB_SHIM_REJECTED = 6,           /* The format can't hold what was given. */
    TAGLIB_SHIM_IO = 7,                 /* Reading or writing failed for another reason. */
    TAGLIB_SHIM_INVALID_ARGUMENT = 8,   /* A null handle, a bad index or enum value, or a string holding a zero byte. */
    TAGLIB_SHIM_OUT_OF_MEMORY = 9,
    TAGLIB_SHIM_NOT_AVAILABLE = 10,     /* No such data for this file, such as audio properties not read. */
    TAGLIB_SHIM_OTHER = 11              /* Any other C++ exception. */
};

/* How much work goes into audio properties when opening. NONE skips them. */
enum {
    TAGLIB_SHIM_READ_NONE = 0,
    TAGLIB_SHIM_READ_FAST = 1,
    TAGLIB_SHIM_READ_AVERAGE = 2,
    TAGLIB_SHIM_READ_ACCURATE = 3
};

/* The kind of file, from what TagLib made of it. */
enum {
    TAGLIB_SHIM_FORMAT_UNKNOWN = 0,
    TAGLIB_SHIM_FORMAT_MPEG = 1,
    TAGLIB_SHIM_FORMAT_FLAC = 2,
    TAGLIB_SHIM_FORMAT_OGG_VORBIS = 3,
    TAGLIB_SHIM_FORMAT_OGG_OPUS = 4,
    TAGLIB_SHIM_FORMAT_OGG_SPEEX = 5,
    TAGLIB_SHIM_FORMAT_OGG_FLAC = 6,
    TAGLIB_SHIM_FORMAT_MP4 = 7,
    TAGLIB_SHIM_FORMAT_ASF = 8,
    TAGLIB_SHIM_FORMAT_APE = 9,
    TAGLIB_SHIM_FORMAT_MPC = 10,
    TAGLIB_SHIM_FORMAT_WAVPACK = 11,
    TAGLIB_SHIM_FORMAT_TRUE_AUDIO = 12,
    TAGLIB_SHIM_FORMAT_WAV = 13,
    TAGLIB_SHIM_FORMAT_AIFF = 14,
    TAGLIB_SHIM_FORMAT_DSF = 15,
    TAGLIB_SHIM_FORMAT_DSDIFF = 16,
    TAGLIB_SHIM_FORMAT_SHORTEN = 17,
    TAGLIB_SHIM_FORMAT_MATROSKA = 18
};

/* The basic tag's text fields. */
enum {
    TAGLIB_SHIM_TITLE = 0,
    TAGLIB_SHIM_ARTIST = 1,
    TAGLIB_SHIM_ALBUM = 2,
    TAGLIB_SHIM_COMMENT = 3,
    TAGLIB_SHIM_GENRE = 4
};

/* The basic tag's number fields. */
enum {
    TAGLIB_SHIM_YEAR = 0,
    TAGLIB_SHIM_TRACK = 1
};

/* The message for the last failure on this thread, in a buffer owned by the thread. Empty after a success. */
const char *taglib_shim_last_message(int64_t *length);

/* TagLib's version, from its headers. */
void taglib_shim_version(int32_t *major, int32_t *minor, int32_t *patch);

/* Opens a file by path for reading and, where permitted, writing. The path is UTF-8 on every platform; on Windows it
 * is converted to UTF-16. On success *out is a new handle for taglib_shim_close; on failure it is null. */
int taglib_shim_open_path(const char *path, int64_t path_length, int32_t read_style, taglib_shim_file **out);

/* Opens a copy of `length` bytes as a file. Saving changes the copy, which taglib_shim_memory_data shows. */
int taglib_shim_open_memory(const uint8_t *data, int64_t length, int32_t read_style, taglib_shim_file **out);

/* Frees a handle. Null is fine. */
void taglib_shim_close(taglib_shim_file *file);

/* A TAGLIB_SHIM_FORMAT_ value. */
int32_t taglib_shim_format(const taglib_shim_file *file);

/* 1 if the file could only be opened for reading, so saving it will fail. */
int32_t taglib_shim_read_only(const taglib_shim_file *file);

/* Writes the file's tags back. */
int taglib_shim_save(taglib_shim_file *file);

/* For a file opened from memory: its bytes as they are now, including what saving changed. Valid until the next call
 * on the file. TAGLIB_SHIM_NOT_AVAILABLE for a file opened by path. */
int taglib_shim_memory_data(taglib_shim_file *file, const uint8_t **data, int64_t *length);

/* A TAGLIB_SHIM_TITLE ... value of the basic tag, valid until the next call on the file. */
int taglib_shim_tag_text(taglib_shim_file *file, int32_t field, const char **text, int64_t *length);
int taglib_shim_set_tag_text(taglib_shim_file *file, int32_t field, const char *text, int64_t length);

/* TAGLIB_SHIM_YEAR or TAGLIB_SHIM_TRACK, 0 when unset. */
int taglib_shim_tag_number(taglib_shim_file *file, int32_t field, uint32_t *value);
int taglib_shim_set_tag_number(taglib_shim_file *file, int32_t field, uint32_t value);

/* Audio properties, read when the file was opened. bits_per_sample is 0 for formats that don't record it.
 * TAGLIB_SHIM_NOT_AVAILABLE if the file was opened with TAGLIB_SHIM_READ_NONE or its format has none. */
int taglib_shim_audio_properties(taglib_shim_file *file, int32_t *length_ms, int32_t *bitrate_kbps,
                                 int32_t *sample_rate, int32_t *channels, int32_t *bits_per_sample);

/* A copy of the file's property map, for taglib_shim_properties_free. Keys are upper case. */
int taglib_shim_properties_read(taglib_shim_file *file, taglib_shim_properties **out);

/* An empty property map, to fill with taglib_shim_properties_add and pass to taglib_shim_properties_write. */
taglib_shim_properties *taglib_shim_properties_new(void);

/* Appends a value to `key`, adding the key if needed. Keys are case-insensitive. */
int taglib_shim_properties_add(taglib_shim_properties *properties, const char *key, int64_t key_length,
                               const char *value, int64_t value_length);

int64_t taglib_shim_properties_count(const taglib_shim_properties *properties);

/* The i-th key and its values, valid until the map is freed. Null for an index out of range. */
const char *taglib_shim_properties_key(const taglib_shim_properties *properties, int64_t index, int64_t *length);
int64_t taglib_shim_properties_value_count(const taglib_shim_properties *properties, int64_t index);
const char *taglib_shim_properties_value(const taglib_shim_properties *properties, int64_t index, int64_t value_index,
                                         int64_t *length);

void taglib_shim_properties_free(taglib_shim_properties *properties);

/* Replaces the file's whole property map with `properties`. What the format couldn't take comes back in *rejected
 * (null if nothing), for taglib_shim_properties_free; the result is then TAGLIB_SHIM_REJECTED. */
int taglib_shim_properties_write(taglib_shim_file *file, const taglib_shim_properties *properties,
                                 taglib_shim_properties **rejected);

/* Replaces one key's values, keeping the rest of the map. No values removes the key. */
int taglib_shim_set_property(taglib_shim_file *file, const char *key, int64_t key_length,
                             const char *const *values, const int64_t *value_lengths, int64_t value_count);

/* A copy of the file's embedded pictures, for taglib_shim_pictures_free. */
int taglib_shim_pictures_read(taglib_shim_file *file, taglib_shim_pictures **out);

/* An empty list, to fill with taglib_shim_pictures_add and pass to taglib_shim_pictures_write. */
taglib_shim_pictures *taglib_shim_pictures_new(void);

/* Appends a picture. `type` is the ID3v2 APIC picture type, 0 to 20; 3 is the front cover. */
int taglib_shim_pictures_add(taglib_shim_pictures *pictures, const uint8_t *data, int64_t data_length,
                             const char *mime_type, int64_t mime_type_length,
                             const char *description, int64_t description_length, int32_t type);

int64_t taglib_shim_pictures_count(const taglib_shim_pictures *pictures);

/* The i-th picture, valid until the list is freed. */
int taglib_shim_pictures_get(const taglib_shim_pictures *pictures, int64_t index,
                             const uint8_t **data, int64_t *data_length,
                             const char **mime_type, int64_t *mime_type_length,
                             const char **description, int64_t *description_length, int32_t *type);

void taglib_shim_pictures_free(taglib_shim_pictures *pictures);

/* Replaces all of the file's pictures. Null or an empty list removes them. TAGLIB_SHIM_REJECTED if the format can't
 * hold pictures. */
int taglib_shim_pictures_write(taglib_shim_file *file, const taglib_shim_pictures *pictures);

/* Throws a C++ exception inside the archive and catches it, then checks RTTI on a TagLib type. 1 if both worked:
 * proof that the archive's private C++ runtime unwinds in this program. */
int32_t taglib_shim_runtime_check(void);

#ifdef __cplusplus
}
#endif

#endif
