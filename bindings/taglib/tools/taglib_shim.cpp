// The extern "C" layer this binding wraps, compiled into the archive by tools/build_libs.jai next to TagLib's own
// sources. vendor/include/taglib_shim.h documents each function; this file only implements them.
//
// It uses TagLib's C++ API: FileRef over a stream of our own (edit_stream.h), so that it can tell a missing file from an
// unreadable one and an unknown format from a damaged file, hand back the bytes of a file saved in memory, and write to
// a file only once TagLib has finished, with every write checked. Strings cross as UTF-8 with a byte count. No exception
// leaves.
#include "taglib_shim.h"
#include "edit_stream.h"
#include "layout_check.h"

#include <cerrno>
#include <cstring>
#include <memory>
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
#include "dsdiffdiintag.h"
#include "apetag.h"
#include "id3v1tag.h"
#include "id3v2tag.h"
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
#endif

using namespace TagLib;

struct taglib_shim_file {
    EditStream *stream = nullptr;
    bool in_memory = false;
    bool broken = false;                // Saving failed, and then the file couldn't be read again.
    FileRef *ref = nullptr;
    int32_t format = TAGLIB_SHIM_FORMAT_UNKNOWN;
    int32_t style = TAGLIB_SHIM_READ_AVERAGE;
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

// A file whose first bytes leave no doubt, with its format's name, or null if they do. TagLib goes by the file name's
// extension before this, and some of its own checks look for a signature anywhere in the first kilobyte: to them, a
// Matroska file with FLAC in it is a FLAC file, which its tags were then written into the middle of.
File *open_by_signature(IOStream *stream, bool read_audio, AudioProperties::ReadStyle style, const char **name)
{
    stream->seek(0);
    const ByteVector head = stream->readBlock(16);
    stream->seek(0);
    const ByteVector type = head.mid(8, 4);
    if (head.startsWith("\x1A\x45\xDF\xA3")) { *name = "Matroska"; return new Matroska::File(stream, read_audio, style); }
    if (head == ByteVector("\x30\x26\xB2\x75\x8E\x66\xCF\x11\xA6\xD9\x00\xAA\x00\x62\xCE\x6C", 16)) { *name = "ASF"; return new ASF::File(stream, read_audio, style); }
    if (head.mid(4, 4) == "ftyp") { *name = "MP4"; return new MP4::File(stream, read_audio, style); }
    if ((head.startsWith("RIFF") || head.startsWith("RF64") || head.startsWith("BW64")) && type == "WAVE") { *name = "WAV"; return new RIFF::WAV::File(stream, read_audio, style); }
    if (head.startsWith("FORM") && (type == "AIFF" || type == "AIFC")) { *name = "AIFF"; return new RIFF::AIFF::File(stream, read_audio, style); }
    if (head.startsWith("DSD ")) { *name = "DSF"; return new DSF::File(stream, read_audio, style); }
    if (head.startsWith("FRM8")) { *name = "DSDIFF"; return new DSDIFF::File(stream, read_audio, style); }
    if (head.startsWith("ajkg")) { *name = "Shorten"; return new Shorten::File(stream, read_audio, style); }
    if (head.startsWith("fLaC")) { *name = "FLAC"; return new FLAC::File(stream, read_audio, style); }
    return nullptr;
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

// Whether the contents look like the format that TagLib opened the file as. It goes by the name's extension first, and
// its files for these formats take any contents at all: it would put an MP3's tags into a picture, or into an M4A,
// whose audio then can't be found.
bool contents_match(File *file, IOStream *stream)
{
    if (auto mpeg = dynamic_cast<MPEG::File *>(file)) {
        // The check reads a kilobyte, and an MP3 may begin with more than that of something else. So it's only overruled
        // by another format's signature, or if there's no MPEG frame and no tag in the whole file.
        if (MPEG::File::isSupported(stream)) return true;
        if (signature_match(stream)) return false;
        return mpeg->hasID3v2Tag() || mpeg->hasID3v1Tag() || mpeg->hasAPETag() || mpeg->firstFrameOffset() >= 0;
    }
    if (dynamic_cast<APE::File *>(file)) return APE::File::isSupported(stream);
    if (dynamic_cast<MPC::File *>(file)) return MPC::File::isSupported(stream);
    if (dynamic_cast<WavPack::File *>(file)) return WavPack::File::isSupported(stream);
    if (dynamic_cast<TrueAudio::File *>(file)) return TrueAudio::File::isSupported(stream);
    if (dynamic_cast<RIFF::WAV::File *>(file)) return RIFF::WAV::File::isSupported(stream);
    if (dynamic_cast<RIFF::AIFF::File *>(file)) return RIFF::AIFF::File::isSupported(stream);
    return true; // The others check for themselves.
}

// Copies what's in an ID3v1 tag into the format's main one, where that has nothing. TagLib does so when it saves an MP3, and
// then deletes a track "A1" or a date "May 1999" in the main tag, as they aren't numbers to it. And it gives WavPack, Monkey's
// Audio, Musepack and TrueAudio files with only an ID3v1 tag no other, so that a title is cut to 30 letters.
void fill_from_id3v1(Tag *main, const Tag *old)
{
    if (!main || !old || old->isEmpty()) return;
    const PropertyMap has = main->properties();
    if (!has.contains("TITLE") && !old->title().isEmpty()) main->setTitle(old->title());
    if (!has.contains("ARTIST") && !old->artist().isEmpty()) main->setArtist(old->artist());
    if (!has.contains("ALBUM") && !old->album().isEmpty()) main->setAlbum(old->album());
    if (!has.contains("COMMENT") && !old->comment().isEmpty()) main->setComment(old->comment());
    if (!has.contains("GENRE") && !old->genre().isEmpty()) main->setGenre(old->genre());
    if (!has.contains("DATE") && old->year()) main->setYear(old->year());
    if (!has.contains("TRACKNUMBER") && old->track()) main->setTrack(old->track());
}

// The same for an MP3 whose only tag but ID3v1 is APE. Once it had an ID3v2 tag with a new title, nothing would show the
// artist in the APE tag any more. mp3gain's items are for the APE tag alone.
void fill_from_ape(MPEG::File *file)
{
    if (file->hasID3v2Tag() || !file->hasAPETag()) return;
    PropertyMap all = file->APETag()->properties();
    for (const auto &entry : file->APETag()->properties())
        if (entry.first.startsWith("MP3GAIN_")) all.erase(entry.first);
    all.removeEmpty();
    ID3v2::Tag *main = file->ID3v2Tag(true);
    main->setProperties(all);
    const List<VariantMap> pictures = file->APETag()->complexProperties("PICTURE");
    if (!pictures.isEmpty()) main->setComplexProperties("PICTURE", pictures);
}

// Has every file have its format's main tag, with all that's in the file.
FileRef *with_main_tag(FileRef *ref)
{
    File *file = ref->file();
    if (!file || !file->isValid()) return ref;
    if (auto *f = dynamic_cast<MPEG::File *>(file)) {
        fill_from_ape(f);
        fill_from_id3v1(f->ID3v2Tag(true), f->hasID3v1Tag() ? f->ID3v1Tag() : nullptr);
    }
    if (auto *f = dynamic_cast<TrueAudio::File *>(file)) fill_from_id3v1(f->ID3v2Tag(true), f->hasID3v1Tag() ? f->ID3v1Tag() : nullptr);
    if (auto *f = dynamic_cast<APE::File *>(file)) fill_from_id3v1(f->APETag(true), f->hasID3v1Tag() ? f->ID3v1Tag() : nullptr);
    if (auto *f = dynamic_cast<MPC::File *>(file)) fill_from_id3v1(f->APETag(true), f->hasID3v1Tag() ? f->ID3v1Tag() : nullptr);
    if (auto *f = dynamic_cast<WavPack::File *>(file)) fill_from_id3v1(f->APETag(true), f->hasID3v1Tag() ? f->ID3v1Tag() : nullptr);
    return ref;
}

// What TagLib makes of the stream, with the format's name if its first bytes leave no doubt. The file may be null or
// invalid. The stream stays the caller's.
FileRef *open_ref(EditStream *stream, bool read_audio, AudioProperties::ReadStyle style, const char **name)
{
    if (File *certain = open_by_signature(stream, read_audio, style, name)) return with_main_tag(new FileRef(certain));
    auto *ref = new FileRef(stream, read_audio, style);
    File *file = ref->file();
    if (!file || !file->isValid() || contents_match(file, stream)) return with_main_tag(ref);
    delete ref;
    stream->name_hidden = true;
    stream->seek(0);
    return with_main_tag(new FileRef(stream, read_audio, style));
}

// Parses an open stream into a new handle, which takes the stream, or fails and deletes it.
int finish_open(EditStream *stream, bool in_memory, int32_t style, const std::string &what, taglib_shim_file **out)
{
    taglib_shim_file *f = nullptr;
    const char *name = nullptr;
    try {
        f = new taglib_shim_file;
        f->stream = stream;
        f->in_memory = in_memory;
        f->style = style;
        f->ref = open_ref(stream, style != TAGLIB_SHIM_READ_NONE, read_style(style), &name);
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
    stream->seek(0);
    if (!name) name = signature_match(stream);
    int code = name ? TAGLIB_SHIM_INVALID_FILE : TAGLIB_SHIM_UNSUPPORTED_FORMAT;
    std::string message = name ? what + " looks like " + name + " but can't be parsed: damaged or truncated"
                               : what + " is not in a format TagLib reads";
    if (stream->read_failed) {
        code = TAGLIB_SHIM_IO;
        message = "can't read " + what + ": " + stream->file.error_text();
    }
    delete f->stream;
    delete f;
    return fail(code, message);
}

// ---- What TagLib leaves undone when it saves -----------------------------------------------------------------------

// A WAV or AIFF can say that its audio goes on past the end of the file: it's been cut off, or its program couldn't go
// back to fill in the size, as when FFmpeg writes to a pipe. TagLib reads what's there, and puts its tags after it without
// correcting the size, so that they're inside the audio: no program finds them, and they're heard as noise. This writes
// the size that TagLib goes by. It returns what's wrong, or "", with files that TagLib can't add to:
// - The size is 0, with audio after it. The tags would come before the audio, and nothing would find that again.
// - Something else goes on past the end. It's a chunk that was cut off, or not a chunk: an ID3v1 tag after the last one
//   looks like a chunk called "TAGS".
std::string correct_last_chunk(EditStream *stream, const RiffShape &shape)
{
    View v{stream, false};
    bool big = v.is(0, "FORM");
    if (shape.chunks.empty() || (!big && !v.is(0, "RIFF"))) return ""; // RF64 and BW64 keep their sizes elsewhere.
    const RiffChunk &last = shape.chunks.back();
    bool audio = last.name == (big ? "SSND" : "data");
    if (audio && last.size <= (big ? 8 : 0) && shape.end < v.length())
        return "the file doesn't say how long its audio is, as if its program had crashed, and the tags would end up before the audio";
    if ((int64_t) v.number(last.at - 4, 4, big) > last.size) {
        if (!audio && !is_riff_tag(v, last)) return "the file ends with something that isn't a whole chunk, and the tags would end up inside it";
        stream->seek(last.at - 4);
        stream->writeBlock(ByteVector::fromUInt((unsigned int) last.size, big));
    }
    return "";
}

// Other programs keep a WMA's second artist and those after it as "Author" attributes. TagLib doesn't show those, and
// leaves them as they are, next to a new artist.
void forget_more_authors(ASF::File *file)
{
    file->tag()->removeItem("Author");
}

// The text in DSDIFF's own chunks is one byte a character. TagLib cuts others down to their lowest byte there, and the
// ID3v2 tag beside them has it all.
void drop_what_diin_cannot_hold(DSDIFF::File *file)
{
    DSDIFF::DIIN::Tag *diin = file->DIINTag();
    if (!diin) return;
    if (!diin->title().isLatin1()) diin->setTitle(String());
    if (!diin->artist().isLatin1()) diin->setArtist(String());
}

// What the tags hold, for comparing it with what's been written, and for setting it again after a save that failed.
struct Wanted {
    String texts[5];
    unsigned int year = 0;
    unsigned int track = 0;
    PropertyMap properties;
    List<VariantMap> pictures;
};

Wanted wanted(const FileRef *ref)
{
    Wanted w;
    if (Tag *tag = ref->tag()) {
        w.texts[0] = tag->title();
        w.texts[1] = tag->artist();
        w.texts[2] = tag->album();
        w.texts[3] = tag->comment();
        w.texts[4] = tag->genre();
        w.year = tag->year();
        w.track = tag->track();
    }
    w.properties = ref->properties();
    w.properties.removeEmpty();
    w.pictures = ref->complexProperties("PICTURE");
    return w;
}

// TagLib writes the first of an attribute's values to one place in a WMA's header and the others to another, and reads the
// places in their order in the file. If the second one comes first, the values change their order with every save. So the
// last one goes to the front then.
void keep_order_in_asf(EditStream *stream, ASF::File *file)
{
    View v{stream, false};
    int64_t extended = -1, extension = -1, end = std::min((int64_t) v.number(16, 8, false), v.length());
    for (int64_t at = 30; at + 24 <= end;) {
        int64_t size = (int64_t) v.number(at + 16, 8, false);
        if (v.is(at, "\x40\xA4\xD0\xD2")) extended = at;
        if (v.is(at, "\xB5\x03\xBF\x5F")) extension = at;
        if (size < 24 || size > end - at) break;
        at += size;
    }
    if (extension < 0 || (extended >= 0 && extended < extension)) return;
    for (auto &entry : file->tag()->attributeListMap()) {
        ASF::AttributeList &list = entry.second;
        if (list.size() < 2) continue;
        bool plain = true;
        for (const auto &a : list) plain = plain && a.type() != ASF::Attribute::GuidType && a.dataSize() <= 65535 && !a.language() && !a.stream();
        if (!plain) continue;
        ASF::AttributeList turned;
        turned.append(list.back());
        for (unsigned int i = 0; i + 1 < list.size(); i++) turned.append(list[i]);
        list = turned;
    }
}

// The first of the tags that TagLib couldn't write, in words, or "".
std::string missing(const Wanted &want, const Wanted &got, bool any_order)
{
    auto same = [&](StringList a, StringList b) {
        if (any_order) {
            a.sort();
            b.sort();
        }
        return a == b;
    };
    static const char *const NAMES[] = {"title", "artist", "album", "comment", "genre"};
    for (int i = 0; i < 5; i++) {
        String a = want.texts[i].stripWhiteSpace(), b = got.texts[i].stripWhiteSpace();
        // A genre can be a number, which is read as its name.
        if (i == 4 ? a.isEmpty() != b.isEmpty() : a != b) return std::string("the ") + NAMES[i];
    }
    for (const auto &[key, values] : want.properties)
        if (key != "GENRE" && !same(got.properties.value(key), values) && !values.toString("").stripWhiteSpace().isEmpty()) return to_utf8(key);
    std::multiset<std::string> pictures;
    auto data = [](const VariantMap &m) {
        ByteVector d = m.value("data").toByteVector();
        return std::string(d.data(), d.size());
    };
    for (const VariantMap &m : got.pictures) pictures.insert(data(m));
    for (const VariantMap &m : want.pictures) {
        auto it = pictures.find(data(m));
        if (it == pictures.end()) return "a picture";
        pictures.erase(it);
    }
    return "";
}

// A fragmented MP4 can say in each fragment where in the file its audio is, and once more in an index at the end.
// TagLib 2.3.2 corrects that for the first fragment only, when a tag before them changes its size, and the audio of the
// others is lost. This does the rest. check_mp4 looks at the result.
void update_fragments(EditStream *stream)
{
    View now{stream, false};
    Kept kept(stream);
    for (const auto &[at, bytes] : fragment_places(now)) {
        if (!kept.untouched(at, bytes)) continue; // TagLib has.
        int64_t place = (int64_t) now.number(at, bytes), there = kept.place(place);
        if (there < 0 || there == place || (bytes == 4 && there > 0xffffffffLL)) continue;
        stream->seek(at);
        stream->writeBlock(bytes == 8 ? ByteVector::fromLongLong(there) : ByteVector::fromUInt((unsigned int) there));
    }
}

// When the comments take more or fewer pages than before, TagLib 2.3.2 adds the difference to the numbers of all pages that
// follow, until the first stream ends. Where video or other audio lies between, each stream has numbers of its own, and
// those of the others are then wrong. This sets them all: the others have their old numbers, and the comments' own stream
// the old ones and the difference.
void number_ogg_pages(EditStream *stream)
{
    View was{stream, true}, now{stream, false};
    Kept kept(stream);
    int64_t end;
    std::map<int64_t, const OggPage *> old_at; // By where they are now
    const std::vector<OggPage> old_pages = ogg_pages(was, &end);
    for (const OggPage &p : old_pages) {
        int64_t there = kept.whole(p.at, 18);
        if (there >= 0) old_at[there] = &p;
    }
    const std::vector<OggPage> pages = ogg_pages(now, &end);
    int64_t difference = (int64_t) pages.size() - (int64_t) old_pages.size(), serial = -1;
    if (!difference) return;
    for (const OggPage &p : pages)
        if (!old_at.count(p.at)) serial = p.serial;
    bool ended = false, begun = false;
    for (const OggPage &p : pages) {
        auto it = old_at.find(p.at);
        begun = begun || it == old_at.end();
        if (it == old_at.end()) continue;
        int64_t number = it->second->number;
        if (p.serial == serial && begun && !ended) {
            number += difference;
            ended = now.number(p.at + 5, 1) & 4;
        }
        if (number == p.number) continue;
        stream->seek(p.at + 18);
        stream->writeBlock(ByteVector::fromUInt((unsigned int) number, false));
        uint32_t sum = ogg_checksum(now.read(p.at, p.end - p.at));
        stream->seek(p.at + 22);
        stream->writeBlock(ByteVector::fromUInt(sum, false));
    }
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
#ifdef _WIN32
        int wide_length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), (int) utf8.size(), nullptr, 0);
        if (wide_length <= 0) return fail(TAGLIB_SHIM_INVALID_ARGUMENT, "the path isn't valid UTF-8");
        std::wstring native((size_t) wide_length, L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), (int) utf8.size(), &native[0], wide_length);
        // As TagLib's own stream does, for paths that are longer than Windows takes otherwise.
        if (native.size() > MAX_PATH && native.compare(0, 4, L"\\\\?\\") != 0)
            native = native.compare(0, 2, L"\\\\") == 0 ? L"\\\\?\\UNC\\" + native.substr(2) : L"\\\\?\\" + native;
        DWORD attributes = GetFileAttributesW(native.c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES) {
            DWORD error = GetLastError();
            if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND || error == ERROR_INVALID_NAME)
                return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == ERROR_ACCESS_DENIED) return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + " (Windows error " + std::to_string(error) + ")");
        }
        if (attributes & FILE_ATTRIBUTE_DIRECTORY) return fail(TAGLIB_SHIM_IO, utf8 + " is a folder");
#else
        const std::string &native = utf8;
        struct stat info;
        if (stat(utf8.c_str(), &info) != 0) {
            int error = errno;
            if (error == ENOENT || error == ENOTDIR) return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == EACCES) return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + ": " + strerror(error));
        }
        if (S_ISDIR(info.st_mode)) return fail(TAGLIB_SHIM_IO, utf8 + " is a folder");
#endif
        auto *stream = new EditStream(native);
        if (!stream->isOpen()) {
            auto error = stream->file.error;
            std::string text = stream->file.error_text();
            delete stream;
#ifdef _WIN32
            if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND)
                return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == ERROR_ACCESS_DENIED || error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION)
                return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
#else
            if (error == ENOENT) return fail(TAGLIB_SHIM_NOT_FOUND, "no such file: " + utf8);
            if (error == EACCES || error == EPERM) return fail(TAGLIB_SHIM_PERMISSION_DENIED, "permission denied: " + utf8);
#endif
            return fail(TAGLIB_SHIM_IO, "can't open " + utf8 + ": " + text);
        }
        return finish_open(stream, false, style, utf8, out);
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
        return finish_open(new EditStream((const char *) data, (size_t) length), true, style, "the data", out);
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
    return usable(f) && (f->ref->file()->readOnly() || f->format == TAGLIB_SHIM_FORMAT_SHORTEN) ? 1 : 0;
}

static PropertyMap set_map(taglib_shim_file *f, const PropertyMap &before, const PropertyMap &after);

// Has TagLib save into the stream, looks at what it made of the file, and only then puts it there.
static int try_save(taglib_shim_file *f, const Wanted &want)
{
    File *file = f->ref->file();
    RiffShape riff;
    if (auto *r = dynamic_cast<RIFF::File *>(file)) {
        riff = RiffAccess::shape(r);
        std::string problem = correct_last_chunk(f->stream, riff);
        if (!problem.empty()) return fail(TAGLIB_SHIM_INVALID_FILE, "nothing was written, because " + problem);
    }
    if (auto *dsdiff = dynamic_cast<DSDIFF::File *>(file)) drop_what_diin_cannot_hold(dsdiff);
    if (auto *asf = dynamic_cast<ASF::File *>(file)) keep_order_in_asf(f->stream, asf);
    bool saved;
    if (auto *mpeg = dynamic_cast<MPEG::File *>(file)) {
        // As TagLib would do by itself, without copying from ID3v1 to ID3v2: see fill_from_id3v1.
        Tag::duplicate(mpeg->ID3v2Tag(true), mpeg->ID3v1Tag(true), false);
        saved = mpeg->save(MPEG::File::AllTags, File::StripOthers, ID3v2::v4, File::DoNotDuplicate);
    } else {
        saved = file->save();
    }
    if (!saved) return fail(TAGLIB_SHIM_IO, "TagLib couldn't save the file, so nothing was written");
    if (f->format == TAGLIB_SHIM_FORMAT_MP4) update_fragments(f->stream);
    if (dynamic_cast<Ogg::File *>(file)) number_ogg_pages(f->stream);

    // From here on it's a new parse that's used. TagLib can't be trusted to save twice: what 2.3.2 remembers of an MP4 or
    // a Matroska file is wrong after some saves, and the next one breaks the file.
    const char *name = nullptr;
    std::unique_ptr<FileRef> again(open_ref(f->stream, f->style != TAGLIB_SHIM_READ_NONE, read_style(f->style), &name));
    if (!again->file() || !again->file()->isValid() || format_of(again->file()) != f->format)
        return fail(TAGLIB_SHIM_IO, "TagLib would have broken the file, so nothing was written: it couldn't open the result");
    std::string problem = check_layout(f->stream, again->file(), riff);
    if (!problem.empty()) return fail(TAGLIB_SHIM_IO, "nothing was written, because " + problem);
    // TagLib reports success when a text has no room, or when it found nowhere to put a tag.
    std::string what = missing(want, wanted(again.get()), f->format == TAGLIB_SHIM_FORMAT_ASF);
    if (!what.empty())
        return fail(TAGLIB_SHIM_REJECTED, "nothing was written, because TagLib couldn't write " + what + ": it may be too large for this format or have a name that TagLib can't write, or the file is damaged or cut off");
    std::string why;
    if (!f->stream->commit(&why)) return fail(TAGLIB_SHIM_IO, "the file wasn't saved: " + why);
    delete f->ref;
    f->ref = again.release();
    return ok();
}

// After a save that failed: back to what's in the file, with the changes set again. So the next save starts anew, with
// nothing left of this one, and works once there's room, or with a shorter text.
static void start_again(taglib_shim_file *f, const Wanted &want)
{
    f->broken = true;
    f->stream->rollback();
    const char *name = nullptr;
    std::unique_ptr<FileRef> again(open_ref(f->stream, f->style != TAGLIB_SHIM_READ_NONE, read_style(f->style), &name));
    if (!again->file() || !again->file()->isValid() || format_of(again->file()) != f->format) return;
    delete f->ref;
    f->ref = again.release();
    Wanted is = wanted(f->ref);
    if (is.properties != want.properties) set_map(f, f->ref->properties(), want.properties);
    if (Tag *tag = f->ref->tag()) {
        if (tag->title() != want.texts[0]) tag->setTitle(want.texts[0]);
        if (tag->artist() != want.texts[1]) tag->setArtist(want.texts[1]);
        if (tag->album() != want.texts[2]) tag->setAlbum(want.texts[2]);
        if (tag->comment() != want.texts[3]) tag->setComment(want.texts[3]);
        if (tag->genre() != want.texts[4]) tag->setGenre(want.texts[4]);
        if (tag->year() != want.year) tag->setYear(want.year);
        if (tag->track() != want.track) tag->setTrack(want.track);
    }
    if (!(is.pictures == want.pictures)) f->ref->setComplexProperties("PICTURE", want.pictures);
    f->broken = false;
}

int taglib_shim_save(taglib_shim_file *f)
{
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        if (f->stream->readOnly()) return fail(TAGLIB_SHIM_READ_ONLY, "the file was opened read-only, so it can't be saved");
        if (f->format == TAGLIB_SHIM_FORMAT_SHORTEN) return fail(TAGLIB_SHIM_READ_ONLY, "TagLib reads Shorten files and can't write them");
        std::string why;
        if (!f->stream->can_commit(&why)) return fail(TAGLIB_SHIM_IO, "the file wasn't saved: " + why);
        const Wanted want = wanted(f->ref);
        if (f->broken) start_again(f, want);
        if (f->broken) return fail(TAGLIB_SHIM_IO, "the file couldn't be read again after an earlier save failed, so nothing was written");
        int code;
        std::string message;
        try {
            code = try_save(f, want);
            if (code == TAGLIB_SHIM_OK) return code;
            message = last_message;
        } catch (...) {
            start_again(f, want);
            throw;
        }
        start_again(f, want);
        return fail(code, message);
    });
}

int taglib_shim_memory_data(taglib_shim_file *f, const uint8_t **data, int64_t *length)
{
    if (data) *data = nullptr;
    if (length) *length = 0;
    if (!usable(f)) return not_open();
    if (!f->in_memory) return fail(TAGLIB_SHIM_NOT_AVAILABLE, "the file was opened by path, not from memory");
    if (data) *data = (const uint8_t *) f->stream->memory.data();
    if (length) *length = (int64_t) f->stream->memory.size();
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
        case TAGLIB_SHIM_ARTIST:
            if (auto *asf = dynamic_cast<ASF::File *>(f->ref->file())) forget_more_authors(asf);
            tag->setArtist(value);
            break;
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

// Puts a new property map into the file, and returns what it can't hold. TagLib updates an MP3's ID3v2 and ID3v1 tags, a
// FLAC's comments and a DSDIFF's ID3v2 tag, and would leave an old title in an APE tag, an ID3 tag in a FLAC or DSDIFF's
// own chunks. Here those follow, in what they have: their other items, such as mp3gain's, stay.
static PropertyMap set_map(taglib_shim_file *f, const PropertyMap &before, const PropertyMap &after)
{
    File *file = f->ref->file();
    PropertyMap left;
    if (auto *asf = dynamic_cast<ASF::File *>(file)) {
        // These have one value there. TagLib joins several with a space, and then nobody can tell them apart.
        PropertyMap joined = after;
        for (const char *key : {"TITLE", "ARTIST", "COMMENT", "COPYRIGHT"})
            if (joined[key].size() > 1) joined.replace(key, joined[key].toString(" / "));
        joined.removeEmpty();
        if (after.value("ARTIST") != before.value("ARTIST")) forget_more_authors(asf);
        left = asf->setProperties(joined);
    } else {
        left = f->ref->setProperties(after);
    }
    auto follow = [&](Tag *tag) {
        if (!tag || tag->isEmpty()) return;
        PropertyMap own = tag->properties();
        own.removeEmpty();
        PropertyMap changed = own;
        for (const auto &entry : own) {
            if (after.contains(entry.first)) changed.replace(entry.first, after[entry.first]);
            else if (before.contains(entry.first)) changed.erase(entry.first);
        }
        if (changed != own) tag->setProperties(changed);
    };
    if (auto *mpeg = dynamic_cast<MPEG::File *>(file)) {
        if (mpeg->hasAPETag()) follow(mpeg->APETag());
    } else if (auto *flac = dynamic_cast<FLAC::File *>(file)) {
        if (flac->hasID3v2Tag()) follow(flac->ID3v2Tag());
        if (flac->hasID3v1Tag()) follow(flac->ID3v1Tag());
    } else if (auto *dsdiff = dynamic_cast<DSDIFF::File *>(file)) {
        follow(dsdiff->DIINTag());
    }
    return left;
}

int taglib_shim_properties_write(taglib_shim_file *f, const taglib_shim_properties *p, taglib_shim_properties **rejected)
{
    if (rejected) *rejected = nullptr;
    if (!usable(f)) return not_open();
    return guarded([&]() -> int {
        PropertyMap left = set_map(f, f->ref->properties(), to_map(p));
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
        const PropertyMap before = f->ref->properties();
        PropertyMap map = before;
        if (value_count == 0) {
            map.erase(name);
        } else {
            StringList list;
            for (int64_t i = 0; i < value_count; i++) list.append(from_utf8(values[i], value_lengths[i]));
            map.replace(name, list);
        }
        PropertyMap left = set_map(f, before, map);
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
            // A picture that's there already keeps what this API doesn't show: its size in FLAC, its name in Matroska.
            const List<VariantMap> before = f->ref->complexProperties("PICTURE");
            for (const shim_picture &p : list->items) {
                const ByteVector data(p.data.data(), (unsigned int) p.data.size());
                VariantMap m;
                for (const VariantMap &old : before)
                    if (old.value("data").toByteVector() == data) m = old;
                m.insert("data", data);
                m.insert("mimeType", String(p.mime_type, String::UTF8));
                m.insert("description", String(p.description, String::UTF8));
                m.insert("pictureType", Utils::pictureTypeToString(p.type));
                value.append(m);
            }
        }
        if (!f->ref->setComplexProperties("PICTURE", value))
            return fail(TAGLIB_SHIM_REJECTED, "this format can't hold pictures");
        if (f->ref->complexProperties("PICTURE").size() < value.size())
            return fail(TAGLIB_SHIM_REJECTED, "this format can't hold all of these pictures: an APE tag has room for one of each type");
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
