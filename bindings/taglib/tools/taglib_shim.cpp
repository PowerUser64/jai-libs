// The extern "C" layer this binding wraps, compiled into the archive by tools/build_libs.jai next to TagLib's own
// sources. vendor/include/taglib_shim.h documents each function; this file only implements them.
//
// It uses TagLib's C++ API: FileRef over a stream it opens itself (a FileStream for a path, a ByteVectorStream for
// bytes in memory), so that it can tell a missing file from an unreadable one, an unknown format from a damaged file,
// and hand back the bytes of a file saved in memory. Strings cross as UTF-8 with a byte count. No exception leaves.
#include "taglib_shim.h"

#include <cerrno>
#include <cstring>
#include <new>
#include <stdexcept>
#include <string>
#include <typeinfo>
#include <utility>
#include <vector>

#include "taglib.h"
#include "fileref.h"
#include "tag.h"
#include "audioproperties.h"
#include "tbytevector.h"
#include "tbytevectorstream.h"
#include "tfilestream.h"
#include "tpicturetype.h"
#include "tpropertymap.h"
#include "tstring.h"
#include "tstringlist.h"
#include "tvariant.h"

#include "mpegfile.h"
#include "flacfile.h"
#include "flacproperties.h"
#include "vorbisfile.h"
#include "opusfile.h"
#include "speexfile.h"
#include "oggflacfile.h"
#include "mp4file.h"
#include "mp4properties.h"
#include "asffile.h"
#include "apefile.h"
#include "apeproperties.h"
#include "mpcfile.h"
#include "wavpackfile.h"
#include "wavpackproperties.h"
#include "trueaudiofile.h"
#include "trueaudioproperties.h"
#include "wavfile.h"
#include "wavproperties.h"
#include "aifffile.h"
#include "aiffproperties.h"
#include "dsffile.h"
#include "dsdifffile.h"
#include "shortenfile.h"
#include "matroskafile.h"

// After TagLib's headers, so that none of windows.h's macros can reach them.
#ifdef _WIN32
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  ifndef NOMINMAX
#    define NOMINMAX
#  endif
#  include <windows.h>
#else
#  include <sys/stat.h>
#endif

using namespace TagLib;

struct taglib_shim_file {
    IOStream *stream = nullptr;
    ByteVectorStream *memory = nullptr; // The same object as `stream` for a file opened from memory.
    FileRef *ref = nullptr;
    int32_t format = TAGLIB_SHIM_FORMAT_UNKNOWN;
    std::string text;                   // What taglib_shim_tag_text last returned.
};

struct taglib_shim_properties {
    std::vector<std::pair<std::string, std::vector<std::string>>> entries;
};

struct shim_picture {
    std::string data;
    std::string mime_type;
    std::string description;
    int32_t type = 0;
};

struct taglib_shim_pictures {
    std::vector<shim_picture> items;
};

namespace {

thread_local char last_message[512];

int fail(int code, const std::string &message)
{
    size_t n = message.size() < sizeof last_message - 1 ? message.size() : sizeof last_message - 1;
    memcpy(last_message, message.data(), n);
    last_message[n] = 0;
    return code;
}

int ok()
{
    last_message[0] = 0;
    return TAGLIB_SHIM_OK;
}

// Runs `body`, which returns a TAGLIB_SHIM_ code, and turns any C++ exception into one.
template <typename F>
int guarded(F body)
{
    try {
        return body();
    } catch (const std::bad_alloc &) {
        return fail(TAGLIB_SHIM_OUT_OF_MEMORY, "out of memory");
    } catch (const std::exception &e) {
        return fail(TAGLIB_SHIM_OTHER, std::string("C++ exception: ") + e.what());
    } catch (...) {
        return fail(TAGLIB_SHIM_OTHER, "unknown C++ exception");
    }
}

String from_utf8(const char *text, int64_t length)
{
    if (!text || length <= 0) return String();
    return String(std::string(text, (size_t) length), String::UTF8);
}

std::string to_utf8(const String &s)
{
    return s.to8Bit(true);
}

bool has_zero(const char *text, int64_t length)
{
    return text && length > 0 && memchr(text, 0, (size_t) length) != nullptr;
}

bool usable(const taglib_shim_file *f)
{
    return f && f->ref && f->ref->file() && f->ref->file()->isValid();
}

int not_open()
{
    return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "the file isn't open");
}

AudioProperties::ReadStyle read_style(int32_t style)
{
    switch (style) {
    case TAGLIB_SHIM_READ_FAST: return AudioProperties::Fast;
    case TAGLIB_SHIM_READ_ACCURATE: return AudioProperties::Accurate;
    default: return AudioProperties::Average;
    }
}

int32_t format_of(File *file)
{
    if (!file) return TAGLIB_SHIM_FORMAT_UNKNOWN;
    if (dynamic_cast<MPEG::File *>(file)) return TAGLIB_SHIM_FORMAT_MPEG;
    if (dynamic_cast<FLAC::File *>(file)) return TAGLIB_SHIM_FORMAT_FLAC;
    if (dynamic_cast<Ogg::Vorbis::File *>(file)) return TAGLIB_SHIM_FORMAT_OGG_VORBIS;
    if (dynamic_cast<Ogg::Opus::File *>(file)) return TAGLIB_SHIM_FORMAT_OGG_OPUS;
    if (dynamic_cast<Ogg::Speex::File *>(file)) return TAGLIB_SHIM_FORMAT_OGG_SPEEX;
    if (dynamic_cast<Ogg::FLAC::File *>(file)) return TAGLIB_SHIM_FORMAT_OGG_FLAC;
    if (dynamic_cast<MP4::File *>(file)) return TAGLIB_SHIM_FORMAT_MP4;
    if (dynamic_cast<ASF::File *>(file)) return TAGLIB_SHIM_FORMAT_ASF;
    if (dynamic_cast<APE::File *>(file)) return TAGLIB_SHIM_FORMAT_APE;
    if (dynamic_cast<MPC::File *>(file)) return TAGLIB_SHIM_FORMAT_MPC;
    if (dynamic_cast<WavPack::File *>(file)) return TAGLIB_SHIM_FORMAT_WAVPACK;
    if (dynamic_cast<TrueAudio::File *>(file)) return TAGLIB_SHIM_FORMAT_TRUE_AUDIO;
    if (dynamic_cast<RIFF::WAV::File *>(file)) return TAGLIB_SHIM_FORMAT_WAV;
    if (dynamic_cast<RIFF::AIFF::File *>(file)) return TAGLIB_SHIM_FORMAT_AIFF;
    if (dynamic_cast<DSF::File *>(file)) return TAGLIB_SHIM_FORMAT_DSF;
    if (dynamic_cast<DSDIFF::File *>(file)) return TAGLIB_SHIM_FORMAT_DSDIFF;
    if (dynamic_cast<Shorten::File *>(file)) return TAGLIB_SHIM_FORMAT_SHORTEN;
    if (dynamic_cast<Matroska::File *>(file)) return TAGLIB_SHIM_FORMAT_MATROSKA;
    return TAGLIB_SHIM_FORMAT_UNKNOWN;
}

// The name of the first format whose quick signature check accepts the stream, or null. FileRef drops a file that
// passes this check but then fails to parse, and this tells that case apart from a format TagLib doesn't know.
const char *signature_match(IOStream *stream)
{
    if (Ogg::Vorbis::File::isSupported(stream)) return "Ogg Vorbis";
    if (Ogg::FLAC::File::isSupported(stream)) return "Ogg FLAC";
    if (FLAC::File::isSupported(stream)) return "FLAC";
    if (Ogg::Speex::File::isSupported(stream)) return "Ogg Speex";
    if (Ogg::Opus::File::isSupported(stream)) return "Ogg Opus";
    if (MPC::File::isSupported(stream)) return "Musepack";
    if (WavPack::File::isSupported(stream)) return "WavPack";
    if (APE::File::isSupported(stream)) return "Monkey's Audio";
    if (TrueAudio::File::isSupported(stream)) return "TrueAudio";
    if (MP4::File::isSupported(stream)) return "MP4";
    if (ASF::File::isSupported(stream)) return "ASF";
    if (RIFF::AIFF::File::isSupported(stream)) return "AIFF";
    if (RIFF::WAV::File::isSupported(stream)) return "WAV";
    if (DSF::File::isSupported(stream)) return "DSF";
    if (DSDIFF::File::isSupported(stream)) return "DSDIFF";
    if (Shorten::File::isSupported(stream)) return "Shorten";
    if (Matroska::File::isSupported(stream)) return "Matroska";
    if (MPEG::File::isSupported(stream)) return "MPEG";
    return nullptr;
}

// Parses an open stream into a new handle, which takes the stream, or fails and deletes it.
int finish_open(IOStream *stream, ByteVectorStream *memory, int32_t style, const std::string &what,
                taglib_shim_file **out)
{
    taglib_shim_file *f = nullptr;
    try {
        f = new taglib_shim_file;
        f->stream = stream;
        f->memory = memory;
        f->ref = new FileRef(stream, style != TAGLIB_SHIM_READ_NONE, read_style(style));
    } catch (...) {
        if (f) delete f->ref;
        delete f;
        delete stream;
        throw;
    }
    File *file = f->ref->file();
    if (file && file->isValid()) {
        f->format = format_of(file);
        *out = f;
        return ok();
    }
    // FileRef keeps a file it chose by extension even when parsing failed, and drops one it chose by content. Either
    // way, the contents decide between a damaged file and one that isn't audio TagLib knows, whatever its name.
    delete f->ref;
    f->ref = nullptr;
    stream->clear();
    stream->seek(0);
    const char *name = signature_match(stream);
    int code = name ? TAGLIB_SHIM_INVALID_FILE : TAGLIB_SHIM_UNSUPPORTED_FORMAT;
    std::string message = name ? what + " looks like " + name + " but can't be parsed: damaged or truncated"
                               : what + " is not in a format TagLib reads";
    delete f->stream;
    delete f;
    return fail(code, message);
}

// Throws from a separate C++ function, as TagLib would.
#if defined(_MSC_VER)
__declspec(noinline)
#else
__attribute__((noinline))
#endif
void shim_throw(int value)
{
    if (value >= 0) throw std::runtime_error("taglib runtime check " + std::to_string(value));
}

} // namespace

extern "C" {

const char *taglib_shim_last_message(int64_t *length)
{
    if (length) *length = (int64_t) strlen(last_message);
    return last_message;
}

void taglib_shim_version(int32_t *major, int32_t *minor, int32_t *patch)
{
    if (major) *major = TAGLIB_MAJOR_VERSION;
    if (minor) *minor = TAGLIB_MINOR_VERSION;
    if (patch) *patch = TAGLIB_PATCH_VERSION;
}

int taglib_shim_open_path(const char *path, int64_t path_length, int32_t style, taglib_shim_file **out)
{
    if (!out) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no place for the result");
    *out = nullptr;
    return guarded([&]() -> int {
        if (!path || path_length <= 0) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "empty path");
        if (has_zero(path, path_length)) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "the path holds a zero byte");
        if (style < TAGLIB_SHIM_READ_NONE || style > TAGLIB_SHIM_READ_ACCURATE)
            return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown read style");
        std::string utf8(path, (size_t) path_length);
        FileStream *stream = nullptr;
#ifdef _WIN32
        int wide_length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), (int) utf8.size(), nullptr, 0);
        if (wide_length <= 0) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "the path isn't valid UTF-8");
        std::wstring wide((size_t) wide_length, L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), (int) utf8.size(), &wide[0], wide_length);
        DWORD attributes = GetFileAttributesW(wide.c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES) {
            DWORD error = GetLastError();
            if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND || error == ERROR_INVALID_NAME)
                return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == ERROR_ACCESS_DENIED) return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + " (Windows error " + std::to_string(error) + ")");
        }
        if (attributes & FILE_ATTRIBUTE_DIRECTORY) return fail(TAGLIB_SHIM_IO, utf8 + " is a folder");
        SetLastError(0);
        stream = new FileStream(wide.c_str());
        if (!stream->isOpen()) {
            DWORD error = GetLastError();
            delete stream;
            if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND)
                return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == ERROR_ACCESS_DENIED || error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION)
                return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + " (Windows error " + std::to_string(error) + ")");
        }
#else
        struct stat info;
        if (stat(utf8.c_str(), &info) != 0) {
            int error = errno;
            if (error == ENOENT || error == ENOTDIR) return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == EACCES) return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + ": " + strerror(error));
        }
        if (S_ISDIR(info.st_mode)) return fail(TAGLIB_SHIM_IO, utf8 + " is a folder");
        errno = 0;
        stream = new FileStream(utf8.c_str());
        if (!stream->isOpen()) {
            int error = errno;
            delete stream;
            if (error == ENOENT) return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == EACCES || error == EPERM) return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + ": " + strerror(error));
        }
#endif
        return finish_open(stream, nullptr, style, utf8, out);
    });
}

int taglib_shim_open_memory(const uint8_t *data, int64_t length, int32_t style, taglib_shim_file **out)
{
    if (!out) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no place for the result");
    *out = nullptr;
    return guarded([&]() -> int {
        if (length < 0 || (length > 0 && !data)) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "bad buffer");
        if (length > 0xffffffffLL) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "more than 4 GB in memory");
        if (style < TAGLIB_SHIM_READ_NONE || style > TAGLIB_SHIM_READ_ACCURATE)
            return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown read style");
        auto *stream = new ByteVectorStream(ByteVector((const char *) data, (unsigned int) length));
        return finish_open(stream, stream, style, "the data", out);
    });
}

void taglib_shim_close(taglib_shim_file *f)
{
    if (!f) return;
    try {
        delete f->ref;
        delete f->stream;
        delete f;
    } catch (...) {
    }
}

int32_t taglib_shim_format(const taglib_shim_file *f)
{
    return f ? f->format : TAGLIB_SHIM_FORMAT_UNKNOWN;
}

int32_t taglib_shim_read_only(const taglib_shim_file *f)
{
    return usable(f) && f->ref->file()->readOnly() ? 1 : 0;
}

int taglib_shim_save(taglib_shim_file *f)
{
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        File *file = f->ref->file();
        if (file->readOnly()) return fail(TAGLIB_SHIM_READ_ONLY, "the file was opened read-only, so it can't be saved");
        if (!file->save()) return fail(TAGLIB_SHIM_IO, "TagLib couldn't save the file");
        return ok();
    });
}

int taglib_shim_memory_data(taglib_shim_file *f, const uint8_t **data, int64_t *length)
{
    if (data) *data = nullptr;
    if (length) *length = 0;
    if (!usable(f)) return not_open();
    if (!f->memory) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "the file was opened by path, not from memory");
    ByteVector *bytes = f->memory->data();
    if (data) *data = (const uint8_t *) bytes->data();
    if (length) *length = (int64_t) bytes->size();
    return ok();
}

int taglib_shim_tag_text(taglib_shim_file *f, int32_t field, const char **text, int64_t *length)
{
    if (text) *text = "";
    if (length) *length = 0;
    if (!usable(f)) return not_open();
    if (field < TAGLIB_SHIM_TITLE || field > TAGLIB_SHIM_GENRE) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown field");
    return guarded([&]() -> int {
        Tag *tag = f->ref->tag();
        if (!tag) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "this file has no tag");
        String value;
        switch (field) {
        case TAGLIB_SHIM_TITLE: value = tag->title(); break;
        case TAGLIB_SHIM_ARTIST: value = tag->artist(); break;
        case TAGLIB_SHIM_ALBUM: value = tag->album(); break;
        case TAGLIB_SHIM_COMMENT: value = tag->comment(); break;
        default: value = tag->genre(); break;
        }
        f->text = to_utf8(value);
        if (text) *text = f->text.c_str();
        if (length) *length = (int64_t) f->text.size();
        return ok();
    });
}

int taglib_shim_set_tag_text(taglib_shim_file *f, int32_t field, const char *text, int64_t length)
{
    if (!usable(f)) return not_open();
    if (field < TAGLIB_SHIM_TITLE || field > TAGLIB_SHIM_GENRE) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown field");
    if (has_zero(text, length)) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "the text holds a zero byte");
    return guarded([&]() -> int {
        Tag *tag = f->ref->tag();
        if (!tag) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "this file has no tag");
        String value = from_utf8(text, length);
        switch (field) {
        case TAGLIB_SHIM_TITLE: tag->setTitle(value); break;
        case TAGLIB_SHIM_ARTIST: tag->setArtist(value); break;
        case TAGLIB_SHIM_ALBUM: tag->setAlbum(value); break;
        case TAGLIB_SHIM_COMMENT: tag->setComment(value); break;
        default: tag->setGenre(value); break;
        }
        return ok();
    });
}

int taglib_shim_tag_number(taglib_shim_file *f, int32_t field, uint32_t *value)
{
    if (value) *value = 0;
    if (!usable(f)) return not_open();
    if (field != TAGLIB_SHIM_YEAR && field != TAGLIB_SHIM_TRACK) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown field");
    return guarded([&]() -> int {
        Tag *tag = f->ref->tag();
        if (!tag) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "this file has no tag");
        if (value) *value = field == TAGLIB_SHIM_YEAR ? tag->year() : tag->track();
        return ok();
    });
}

int taglib_shim_set_tag_number(taglib_shim_file *f, int32_t field, uint32_t value)
{
    if (!usable(f)) return not_open();
    if (field != TAGLIB_SHIM_YEAR && field != TAGLIB_SHIM_TRACK) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown field");
    return guarded([&]() -> int {
        Tag *tag = f->ref->tag();
        if (!tag) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "this file has no tag");
        if (field == TAGLIB_SHIM_YEAR) tag->setYear(value);
        else tag->setTrack(value);
        return ok();
    });
}

int taglib_shim_audio_properties(taglib_shim_file *f, int32_t *length_ms, int32_t *bitrate_kbps, int32_t *sample_rate,
                                 int32_t *channels, int32_t *bits_per_sample)
{
    if (length_ms) *length_ms = 0;
    if (bitrate_kbps) *bitrate_kbps = 0;
    if (sample_rate) *sample_rate = 0;
    if (channels) *channels = 0;
    if (bits_per_sample) *bits_per_sample = 0;
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        AudioProperties *p = f->ref->audioProperties();
        if (!p) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "no audio properties: the file was opened without reading them, or its format has none");
        if (length_ms) *length_ms = p->lengthInMilliseconds();
        if (bitrate_kbps) *bitrate_kbps = p->bitrate();
        if (sample_rate) *sample_rate = p->sampleRate();
        if (channels) *channels = p->channels();
        int bits = 0;
        if (auto q = dynamic_cast<FLAC::Properties *>(p)) bits = q->bitsPerSample();
        else if (auto q = dynamic_cast<RIFF::WAV::Properties *>(p)) bits = q->bitsPerSample();
        else if (auto q = dynamic_cast<RIFF::AIFF::Properties *>(p)) bits = q->bitsPerSample();
        else if (auto q = dynamic_cast<MP4::Properties *>(p)) bits = q->bitsPerSample();
        else if (auto q = dynamic_cast<APE::Properties *>(p)) bits = q->bitsPerSample();
        else if (auto q = dynamic_cast<WavPack::Properties *>(p)) bits = q->bitsPerSample();
        else if (auto q = dynamic_cast<TrueAudio::Properties *>(p)) bits = q->bitsPerSample();
        if (bits_per_sample) *bits_per_sample = bits;
        return ok();
    });
}

// ---- Property maps ------------------------------------------------------------------------------------------------

static taglib_shim_properties *copy_map(const PropertyMap &map)
{
    auto *p = new taglib_shim_properties;
    for (const auto &[key, values] : map) {
        std::vector<std::string> list;
        for (const auto &v : values) list.push_back(to_utf8(v));
        p->entries.emplace_back(to_utf8(key), std::move(list));
    }
    return p;
}

static PropertyMap to_map(const taglib_shim_properties *p)
{
    PropertyMap map;
    if (!p) return map;
    for (const auto &[key, values] : p->entries) {
        StringList list;
        for (const auto &v : values) list.append(String(v, String::UTF8));
        map.insert(String(key, String::UTF8), list);
    }
    return map;
}

int taglib_shim_properties_read(taglib_shim_file *f, taglib_shim_properties **out)
{
    if (!out) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no place for the result");
    *out = nullptr;
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        *out = copy_map(f->ref->properties());
        return ok();
    });
}

taglib_shim_properties *taglib_shim_properties_new(void)
{
    try {
        return new taglib_shim_properties;
    } catch (...) {
        return nullptr;
    }
}

int taglib_shim_properties_add(taglib_shim_properties *p, const char *key, int64_t key_length, const char *value,
                               int64_t value_length)
{
    if (!p) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no property map");
    if (!key || key_length <= 0) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "empty property key");
    if (has_zero(key, key_length) || has_zero(value, value_length))
        return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "a property key or value holds a zero byte");
    return guarded([&]() -> int {
        // Compared as TagLib does: case-insensitively, by upper-casing.
        std::string upper = to_utf8(String(std::string(key, (size_t) key_length), String::UTF8).upper());
        std::string text = value && value_length > 0 ? std::string(value, (size_t) value_length) : std::string();
        for (auto &entry : p->entries) {
            if (entry.first == upper) {
                entry.second.push_back(std::move(text));
                return ok();
            }
        }
        p->entries.emplace_back(std::move(upper), std::vector<std::string>{std::move(text)});
        return ok();
    });
}

int64_t taglib_shim_properties_count(const taglib_shim_properties *p)
{
    return p ? (int64_t) p->entries.size() : 0;
}

const char *taglib_shim_properties_key(const taglib_shim_properties *p, int64_t index, int64_t *length)
{
    if (length) *length = 0;
    if (!p || index < 0 || index >= (int64_t) p->entries.size()) return nullptr;
    const std::string &key = p->entries[(size_t) index].first;
    if (length) *length = (int64_t) key.size();
    return key.c_str();
}

int64_t taglib_shim_properties_value_count(const taglib_shim_properties *p, int64_t index)
{
    if (!p || index < 0 || index >= (int64_t) p->entries.size()) return 0;
    return (int64_t) p->entries[(size_t) index].second.size();
}

const char *taglib_shim_properties_value(const taglib_shim_properties *p, int64_t index, int64_t value_index,
                                         int64_t *length)
{
    if (length) *length = 0;
    if (!p || index < 0 || index >= (int64_t) p->entries.size()) return nullptr;
    const auto &values = p->entries[(size_t) index].second;
    if (value_index < 0 || value_index >= (int64_t) values.size()) return nullptr;
    const std::string &value = values[(size_t) value_index];
    if (length) *length = (int64_t) value.size();
    return value.c_str();
}

void taglib_shim_properties_free(taglib_shim_properties *p)
{
    delete p;
}

int taglib_shim_properties_write(taglib_shim_file *f, const taglib_shim_properties *p, taglib_shim_properties **rejected)
{
    if (rejected) *rejected = nullptr;
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        PropertyMap left = f->ref->setProperties(to_map(p));
        if (left.isEmpty()) return ok();
        std::string keys;
        for (const auto &entry : left) {
            if (!keys.empty()) keys += ", ";
            keys += to_utf8(entry.first);
        }
        if (rejected) *rejected = copy_map(left);
        return fail(TAGLIB_SHIM_REJECTED, "this format can't hold " + keys);
    });
}

int taglib_shim_set_property(taglib_shim_file *f, const char *key, int64_t key_length, const char *const *values,
                             const int64_t *value_lengths, int64_t value_count)
{
    if (!usable(f)) return not_open();
    if (!key || key_length <= 0) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "empty property key");
    if (has_zero(key, key_length)) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "the key holds a zero byte");
    if (value_count < 0 || (value_count > 0 && (!values || !value_lengths)))
        return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "bad value list");
    for (int64_t i = 0; i < value_count; i++)
        if (has_zero(values[i], value_lengths[i])) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "a value holds a zero byte");
    return guarded([&]() -> int {
        String name = from_utf8(key, key_length).upper();
        PropertyMap map = f->ref->properties();
        if (value_count == 0) {
            map.erase(name);
        } else {
            StringList list;
            for (int64_t i = 0; i < value_count; i++) list.append(from_utf8(values[i], value_lengths[i]));
            map.replace(name, list);
        }
        PropertyMap left = f->ref->setProperties(map);
        if (left.contains(name)) return fail(TAGLIB_SHIM_REJECTED, "this format can't hold " + to_utf8(name));
        return ok();
    });
}

// ---- Pictures -----------------------------------------------------------------------------------------------------

int taglib_shim_pictures_read(taglib_shim_file *f, taglib_shim_pictures **out)
{
    if (!out) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no place for the result");
    *out = nullptr;
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        auto *list = new taglib_shim_pictures;
        for (const VariantMap &m : f->ref->complexProperties("PICTURE")) {
            shim_picture p;
            ByteVector data = m.value("data").toByteVector();
            p.data.assign(data.data(), data.size());
            p.mime_type = to_utf8(m.value("mimeType").toString());
            p.description = to_utf8(m.value("description").toString());
            p.type = Utils::pictureTypeFromString(m.value("pictureType").toString());
            list->items.push_back(std::move(p));
        }
        *out = list;
        return ok();
    });
}

taglib_shim_pictures *taglib_shim_pictures_new(void)
{
    try {
        return new taglib_shim_pictures;
    } catch (...) {
        return nullptr;
    }
}

int taglib_shim_pictures_add(taglib_shim_pictures *list, const uint8_t *data, int64_t data_length, const char *mime_type,
                             int64_t mime_type_length, const char *description, int64_t description_length,
                             int32_t type)
{
    if (!list) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no picture list");
    if (data_length < 0 || (data_length > 0 && !data)) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "bad picture data");
    if (data_length > 0x7fffffffLL) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "picture over 2 GB");
    if (type < 0 || type > 20) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "unknown picture type");
    if (has_zero(mime_type, mime_type_length) || has_zero(description, description_length))
        return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "a MIME type or description holds a zero byte");
    return guarded([&]() -> int {
        shim_picture p;
        if (data_length > 0) p.data.assign((const char *) data, (size_t) data_length);
        if (mime_type && mime_type_length > 0) p.mime_type.assign(mime_type, (size_t) mime_type_length);
        if (description && description_length > 0) p.description.assign(description, (size_t) description_length);
        p.type = type;
        list->items.push_back(std::move(p));
        return ok();
    });
}

int64_t taglib_shim_pictures_count(const taglib_shim_pictures *list)
{
    return list ? (int64_t) list->items.size() : 0;
}

int taglib_shim_pictures_get(const taglib_shim_pictures *list, int64_t index, const uint8_t **data, int64_t *data_length,
                             const char **mime_type, int64_t *mime_type_length, const char **description,
                             int64_t *description_length, int32_t *type)
{
    if (!list || index < 0 || index >= (int64_t) list->items.size())
        return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "no picture at that index");
    const shim_picture &p = list->items[(size_t) index];
    if (data) *data = (const uint8_t *) p.data.data();
    if (data_length) *data_length = (int64_t) p.data.size();
    if (mime_type) *mime_type = p.mime_type.c_str();
    if (mime_type_length) *mime_type_length = (int64_t) p.mime_type.size();
    if (description) *description = p.description.c_str();
    if (description_length) *description_length = (int64_t) p.description.size();
    if (type) *type = p.type;
    return ok();
}

void taglib_shim_pictures_free(taglib_shim_pictures *list)
{
    delete list;
}

int taglib_shim_pictures_write(taglib_shim_file *f, const taglib_shim_pictures *list)
{
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        List<VariantMap> value;
        if (list) {
            for (const shim_picture &p : list->items) {
                VariantMap m;
                m.insert("data", ByteVector(p.data.data(), (unsigned int) p.data.size()));
                m.insert("mimeType", String(p.mime_type, String::UTF8));
                m.insert("description", String(p.description, String::UTF8));
                m.insert("pictureType", Utils::pictureTypeToString(p.type));
                value.append(m);
            }
        }
        if (!f->ref->setComplexProperties("PICTURE", value))
            return fail(TAGLIB_SHIM_REJECTED, "this format can't hold pictures");
        return ok();
    });
}

// ---- Runtime check ------------------------------------------------------------------------------------------------

int32_t taglib_shim_runtime_check(void)
{
    bool caught = false;
    try {
        shim_throw((int) strlen(last_message) + 7);
    } catch (const std::exception &e) {
        caught = strstr(e.what(), "taglib runtime check") != nullptr;
    } catch (...) {
    }
    if (!caught) return 0;
    try {
        ByteVectorStream stream(ByteVector("not audio"));
        File *file = new MPEG::File(&stream, false);
        bool rtti = dynamic_cast<MPEG::File *>(file) != nullptr && dynamic_cast<FLAC::File *>(file) == nullptr &&
                    typeid(*file) == typeid(MPEG::File);
        delete file;
        return rtti ? 1 : 0;
    } catch (...) {
        return 0;
    }
}

} // extern "C"
