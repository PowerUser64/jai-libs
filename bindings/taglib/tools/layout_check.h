// What's checked before a save goes into the file: that the audio is all there, byte for byte, and where the file says
// it is, and that what TagLib wrote around it has the format's structure. It doesn't rely on TagLib's own parsing, except
// for the chunks of WAV and AIFF (RiffShape), whose rules for broken files TagLib has and the check has to share.
//
// No audio is read for this. The stream knows which stretches of the file are kept and where they've gone (Kept), so
// "the same bytes" is a question of numbers. Files that were odd before may stay odd in the same way: something is asked
// of the new contents only if it was so in the old ones.
#pragma once

#include <map>
#include <set>
#include <utility>
#include <vector>

#include "edit_stream.h"

#include "mp4file.h"
#include "matroskafile.h"
#include "oggfile.h"
#include "flacfile.h"
#include "asffile.h"
#include "dsffile.h"
#include "dsdifffile.h"
#include "rifffile.h"

namespace {

using TagLib::ByteVector;

// The contents before or after the changes.
struct View {
    EditStream *stream;
    bool old;

    int64_t length() const { return old ? stream->old_length() : (int64_t) stream->length(); }

    ByteVector read(int64_t at, int64_t count) const
    {
        count = std::min(count, length() - at);
        if (at < 0 || count <= 0) return ByteVector();
        ByteVector result((unsigned int) count, 0);
        int64_t n = old ? stream->read_old(at, result.data(), count) : stream->read_new(at, result.data(), count);
        result.resize((unsigned int) std::max<int64_t>(n, 0));
        return result;
    }

    bool is(int64_t at, const char *text) const { return read(at, (int64_t) strlen(text)) == text; }

    uint64_t number(int64_t at, int bytes, bool big = true) const
    {
        ByteVector b = read(at, bytes);
        uint64_t n = 0;
        if (b.size() != (unsigned int) bytes) return 0;
        for (int i = 0; i < bytes; i++) n = n << 8 | (unsigned char) b[big ? i : bytes - 1 - i];
        return n;
    }
};

// Where the bytes of the old contents are in the new ones.
class Kept
{
public:
    explicit Kept(const EditStream *stream) : stretches(stream->kept()) {}

    // Where all of `count` bytes are now, one after the other, or -1.
    int64_t whole(int64_t at, int64_t count) const
    {
        const auto *s = find(at);
        return s && at + count <= s->source + s->length ? s->start + (at - s->source) : -1;
    }

    int64_t place(int64_t at) const { return whole(at, 1); }

    // Whether bytes of the new contents were there before.
    bool untouched(int64_t at, int64_t count) const
    {
        auto it = std::upper_bound(stretches.begin(), stretches.end(), at, [](int64_t v, const EditStream::Stretch &s) { return v < s.start; });
        if (it == stretches.begin()) return false;
        --it;
        return at + count <= it->start + it->length;
    }

    const std::vector<EditStream::Stretch> &all() const { return stretches; }

private:
    const EditStream::Stretch *find(int64_t at) const
    {
        auto it = std::upper_bound(stretches.begin(), stretches.end(), at, [](int64_t v, const EditStream::Stretch &s) { return v < s.source; });
        if (it == stretches.begin()) return nullptr;
        --it;
        return at < it->source + it->length ? &*it : nullptr;
    }

    std::vector<EditStream::Stretch> stretches;
};

struct Compared {
    View was;
    View now;
    Kept kept;
};

// Each check returns what's wrong, or "".
const char *const AUDIO_LOST = "the audio wouldn't all be there";
const char *const NOT_FOUND = "the file would say that its audio is somewhere else";
const char *const BROKEN = "the file's structure would be broken";

// ---- MP4 ------------------------------------------------------------------------------------------------------------

struct Box {
    ByteVector type;
    int64_t at = 0;
    int64_t contents = 0;
    int64_t end = 0;
};

// The boxes from `at` to `end`. `exact` becomes false if they don't end there.
std::vector<Box> boxes(const View &v, int64_t at, int64_t end, bool *exact = nullptr)
{
    std::vector<Box> result;
    while (at + 8 <= end) {
        int64_t size = (int64_t) v.number(at, 4);
        int64_t header = 8;
        if (size == 1) {
            size = (int64_t) v.number(at + 8, 8);
            header = 16;
        } else if (size == 0) {
            size = end - at;
        }
        if (size < header || size > end - at) break;
        result.push_back({v.read(at + 4, 4), at, at + header, at + size});
        at += size;
    }
    if (exact && at != end) *exact = false;
    return result;
}

struct Mp4Places {
    std::vector<int64_t> places; // Every position in the file that the file itself gives, in order
    bool exact = true;           // Whether all the boxes looked at fill their parents
};

void collect_moov(const View &v, int64_t from, int64_t to, int depth, Mp4Places *out)
{
    static const char *const PARENTS[] = {"trak", "mdia", "minf", "stbl", "udta"};
    for (const Box &b : boxes(v, from, to, depth && from + 4 == to ? nullptr : &out->exact)) { // udta may end with 4 zeros
        bool parent = false;
        for (const char *p : PARENTS) parent = parent || b.type == p;
        if (parent && depth < 8) {
            collect_moov(v, b.contents, b.end, depth + 1, out);
        } else if (b.type == "meta" && depth < 8) {
            bool plain = v.is(b.contents + 4, "hdlr"); // QuickTime's has no version before its boxes.
            for (const Box &inner : boxes(v, b.contents + (plain ? 0 : 4), b.end, &out->exact))
                if (inner.type == "ilst")
                    for (const Box &item : boxes(v, inner.contents, inner.end, &out->exact)) boxes(v, item.contents, item.end, &out->exact);
        } else if (b.type == "stco" || b.type == "co64" || b.type == "saio") {
            int wide = b.type == "co64" ? 8 : 4;
            int64_t at = b.contents + 4;
            if (b.type == "saio") {
                int64_t head = (int64_t) v.number(b.contents, 4);
                if (head & 1) at += 8;
                if (head >> 24) wide = 8;
            }
            int64_t count = std::min<int64_t>((int64_t) v.number(at, 4), (b.end - at - 4) / wide);
            ByteVector table = v.read(at + 4, count * wide);
            for (int64_t i = 0; i + wide <= (int64_t) table.size(); i += wide) {
                uint64_t n = 0;
                for (int k = 0; k < wide; k++) n = n << 8 | (unsigned char) table[(unsigned int) (i + k)];
                out->places.push_back((int64_t) n);
            }
        }
    }
}

// Where a fragment's header (tfhd) and the index of fragments (tfra) store positions, and how many bytes each has.
std::vector<std::pair<int64_t, int>> fragment_places(const View &v)
{
    std::vector<std::pair<int64_t, int>> result;
    for (const Box &top : boxes(v, 0, v.length())) {
        if (top.type == "moof") {
            for (const Box &traf : boxes(v, top.contents, top.end)) {
                if (traf.type != "traf") continue;
                for (const Box &tfhd : boxes(v, traf.contents, traf.end))
                    // Version, 3 bytes of flags, the track, and if flag 1 is set, the place.
                    if (tfhd.type == "tfhd" && tfhd.end - tfhd.contents >= 16 && v.number(tfhd.contents, 4) & 1) result.emplace_back(tfhd.contents + 8, 8);
            }
        } else if (top.type == "mfra") {
            for (const Box &tfra : boxes(v, top.contents, top.end)) {
                // Version and flags, the track, the sizes of three numbers, and how many entries: a time, a place, and
                // the three numbers.
                if (tfra.type != "tfra" || tfra.end - tfra.contents < 16) continue;
                int wide = v.number(tfra.contents, 1) == 1 ? 8 : 4;
                int sizes = (int) v.number(tfra.contents + 8, 4);
                int64_t entry = 2 * wide + ((sizes >> 4) & 3) + ((sizes >> 2) & 3) + (sizes & 3) + 3;
                int64_t at = tfra.contents + 16;
                for (int64_t left = (int64_t) v.number(tfra.contents + 12, 4); left > 0 && at + entry <= tfra.end; left--, at += entry)
                    result.emplace_back(at + wide, wide);
            }
        }
    }
    return result;
}

Mp4Places mp4_places(const View &v)
{
    Mp4Places p;
    for (const Box &top : boxes(v, 0, v.length(), &p.exact))
        if (top.type == "moov") collect_moov(v, top.contents, top.end, 0, &p);
    for (const auto &[at, wide] : fragment_places(v)) p.places.push_back((int64_t) v.number(at, wide));
    return p;
}

std::string check_mp4(const Compared &c)
{
    for (const Box &b : boxes(c.was, 0, c.was.length())) {
        if (b.type == "moov" || b.type == "free" || b.type == "skip" || b.type == "mfra") continue;
        if (b.type == "moof") {
            int64_t now = c.kept.place(b.at);
            if (now < 0 || !c.now.is(now + 4, "moof")) return AUDIO_LOST;
        } else if (c.kept.whole(b.at, b.end - b.at) < 0) {
            return AUDIO_LOST;
        }
    }
    Mp4Places was = mp4_places(c.was), now = mp4_places(c.now);
    if (was.places.size() != now.places.size()) return BROKEN;
    for (size_t i = 0; i < was.places.size(); i++) {
        if (was.places[i] >= c.was.length()) continue; // Cut off
        int64_t there = c.kept.place(was.places[i]);
        if (there > 0xffffffffLL && now.places[i] != there) return "the audio's positions would go past 4 GB, and this MP4 has no room for such numbers";
        if (now.places[i] != there) return NOT_FOUND;
    }
    return was.exact && !now.exact ? BROKEN : "";
}

// ---- Matroska -------------------------------------------------------------------------------------------------------

struct Element {
    int64_t id = 0;
    int64_t at = 0;
    int64_t start = 0;
    int64_t end = 0;
    bool unknown = false; // The size says only that it isn't known. `end` is the parent's then.
};

bool read_element(const View &v, int64_t at, int64_t end, Element *e)
{
    ByteVector head = v.read(at, std::min<int64_t>(12, end - at));
    auto byte = [&](unsigned int i) { return i < head.size() ? (int64_t) (unsigned char) head[i] : 0; };
    int id_length = 1, size_length = 1;
    while (id_length <= 4 && !(byte(0) & (0x80 >> (id_length - 1)))) id_length++;
    if (id_length > 4 || head.size() < (unsigned int) id_length + 1) return false;
    while (size_length <= 8 && !(byte(id_length) & (0x80 >> (size_length - 1)))) size_length++;
    if (size_length > 8 || head.size() < (unsigned int) (id_length + size_length)) return false;
    *e = Element();
    e->at = at;
    for (int i = 0; i < id_length; i++) e->id = e->id << 8 | byte(i);
    int64_t size = byte(id_length) & ((0x80 >> (size_length - 1)) - 1);
    for (int i = 1; i < size_length; i++) size = size << 8 | byte(id_length + i);
    e->unknown = size == ((int64_t) 1 << (7 * size_length)) - 1;
    e->start = at + id_length + size_length;
    if (!e->unknown && size > end - e->start) return false;
    e->end = e->unknown ? end : e->start + size;
    return true;
}

constexpr int64_t SEGMENT = 0x18538067, CLUSTER = 0x1F43B675, SEEK_HEAD = 0x114D9B74, CUES = 0x1C53BB6B, INFO = 0x1549A966,
                  TRACKS = 0x1654AE6B, TAGS = 0x1254C367, ATTACHMENTS = 0x1941A469, CHAPTERS = 0x1043A770;

bool is_top_level(int64_t id)
{
    return id == CLUSTER || id == SEEK_HEAD || id == CUES || id == INFO || id == TRACKS || id == TAGS || id == ATTACHMENTS || id == CHAPTERS;
}

std::vector<Element> elements(const View &v, int64_t at, int64_t end, bool *exact)
{
    std::vector<Element> result;
    Element e;
    while (at < end && read_element(v, at, end, &e)) {
        if (e.unknown && e.id == CLUSTER) {
            // Up to the next element that can't be in a cluster
            Element inner;
            int64_t next = e.start;
            while (next < end && read_element(v, next, end, &inner) && !is_top_level(inner.id)) next = inner.end;
            e.end = next;
        }
        result.push_back(e);
        at = e.end;
    }
    if (at != end) *exact = false;
    return result;
}

// Whether what's new inside an element that TagLib writes is sound: no unknown sizes, and children that fill their parent.
bool sound(const Compared &c, const Element &e, int depth)
{
    static const std::set<int64_t> PARENTS = {SEEK_HEAD, CUES, TAGS, ATTACHMENTS, CHAPTERS, 0x4DBB, 0xBB, 0xB7, 0xDB, 0x7373, 0x63C0, 0x67C8, 0x61A7, 0x45B9, 0xB6, 0x80};
    if (c.kept.untouched(e.at, e.end - e.at)) return true;
    if (e.unknown) return false;
    if (!PARENTS.count(e.id) || depth > 20) return true;
    bool exact = true;
    for (const Element &child : elements(c.now, e.start, e.end, &exact))
        if (!sound(c, child, depth + 1)) return false;
    return exact;
}

struct MatroskaShape {
    bool found = false;
    bool exact = true;
    Element segment;
    std::vector<Element> children;
    bool index_right = true; // Every position in SeekHead and Cues holds what it should.
};

MatroskaShape matroska_shape(const View &v)
{
    MatroskaShape m;
    for (const Element &e : elements(v, 0, v.length(), &m.exact)) {
        if (e.id != SEGMENT) continue;
        m.found = true;
        m.segment = e;
        m.children = elements(v, e.start, e.end, &m.exact);
        break;
    }
    std::map<int64_t, int64_t> ids;
    for (const Element &e : m.children) ids[e.at] = e.id;
    auto holds = [&](int64_t place, int64_t id) {
        auto it = ids.find(m.segment.start + place);
        if (it == ids.end() || it->second != id) m.index_right = false;
    };
    bool ignored = true;
    for (const Element &e : m.children) {
        if (e.id == SEEK_HEAD) {
            for (const Element &seek : elements(v, e.start, e.end, &ignored)) {
                if (seek.id != 0x4DBB) continue;
                int64_t id = 0, place = -1;
                for (const Element &x : elements(v, seek.start, seek.end, &ignored)) {
                    if (x.id == 0x53AB && x.end - x.start <= 4) id = (int64_t) v.number(x.start, (int) (x.end - x.start));
                    if (x.id == 0x53AC && x.end - x.start <= 8) place = (int64_t) v.number(x.start, (int) (x.end - x.start));
                }
                holds(place, id);
            }
        } else if (e.id == CUES) {
            for (const Element &point : elements(v, e.start, e.end, &ignored)) {
                if (point.id != 0xBB) continue;
                for (const Element &track : elements(v, point.start, point.end, &ignored)) {
                    if (track.id != 0xB7) continue;
                    for (const Element &x : elements(v, track.start, track.end, &ignored))
                        if (x.id == 0xF1 && x.end - x.start <= 8) holds((int64_t) v.number(x.start, (int) (x.end - x.start)), CLUSTER);
                }
            }
        }
    }
    return m;
}

std::string check_matroska(const Compared &c)
{
    MatroskaShape was = matroska_shape(c.was), now = matroska_shape(c.now);
    if (!was.found) return "";
    if (!now.found) return BROKEN;
    std::map<int64_t, Element> by_place;
    for (const Element &e : now.children) by_place[e.at] = e;
    for (const Element &e : was.children) {
        if (e.id != CLUSTER && e.id != TRACKS && e.id != INFO) continue;
        int64_t there = c.kept.whole(e.at, e.end - e.at);
        auto it = by_place.find(there);
        if (there < 0) return AUDIO_LOST;
        if (it == by_place.end() || it->second.id != e.id || it->second.end - there != e.end - e.at) return BROKEN;
    }
    if (was.exact && !now.exact) return BROKEN;
    for (const Element &e : now.children)
        if (!sound(c, e, 0)) return BROKEN;
    return was.index_right && !now.index_right ? NOT_FOUND : "";
}

// ---- Ogg ------------------------------------------------------------------------------------------------------------

struct OggPage {
    int64_t at = 0;
    int64_t body = 0;
    int64_t end = 0;
    int64_t serial = 0;
    int64_t number = 0;
    int64_t granule = 0;
    std::string lacing;
};

// The pages from the first one on. `end` is where they stop: the file's end, or something that isn't a page.
std::vector<OggPage> ogg_pages(const View &v, int64_t *end)
{
    std::vector<OggPage> pages;
    int64_t at = 0;
    if (!v.is(0, "OggS")) { // Something else may come before them.
        int found = v.read(0, 1 << 20).find("OggS");
        if (found > 0) at = found;
    }
    for (;;) {
        ByteVector head = v.read(at, 27 + 255);
        if (head.size() < 27 || !head.startsWith("OggS")) break;
        unsigned int segments = (unsigned char) head[26];
        if (head.size() < 27 + segments) break;
        OggPage p;
        p.at = at;
        p.body = p.end = at + 27 + segments;
        p.lacing.assign(head.data() + 27, segments);
        for (char n : p.lacing) p.end += (unsigned char) n;
        if (p.end > v.length()) break;
        p.granule = head.toLongLong(6U, false);
        p.serial = head.toUInt(14U, false);
        p.number = head.toUInt(18U, false);
        at = p.end;
        pages.push_back(std::move(p));
    }
    *end = at;
    return pages;
}

uint32_t ogg_checksum(ByteVector page)
{
    static const std::vector<uint32_t> table = [] {
        std::vector<uint32_t> t(256);
        for (uint32_t i = 0; i < 256; i++) {
            t[i] = i << 24;
            for (int k = 0; k < 8; k++) t[i] = t[i] << 1 ^ (t[i] >> 31 ? 0x04C11DB7u : 0);
        }
        return t;
    }();
    uint32_t crc = 0;
    for (unsigned int i = 0; i < page.size(); i++) crc = crc << 8 ^ table[crc >> 24 ^ (i >= 22 && i < 26 ? 0 : (unsigned char) page[i])];
    return crc;
}

// The packets of one stream that end in these pages.
std::vector<std::string> ogg_packets(const View &v, const std::vector<OggPage> &pages, int64_t serial)
{
    std::vector<std::string> packets;
    std::string packet;
    for (const OggPage &p : pages) {
        if (p.serial != serial) continue;
        int64_t at = p.body;
        for (char n : p.lacing) {
            ByteVector part = v.read(at, (unsigned char) n);
            packet.append(part.data(), part.size());
            at += (unsigned char) n;
            if ((unsigned char) n == 255) continue;
            packets.push_back(std::move(packet));
            packet.clear();
        }
    }
    return packets;
}

std::string check_ogg(const Compared &c)
{
    int64_t was_end, now_end;
    std::vector<OggPage> was = ogg_pages(c.was, &was_end), now = ogg_pages(c.now, &now_end);
    std::map<int64_t, const OggPage *> by_place;
    for (const OggPage &p : now) by_place[p.at] = &p;

    // Pages are kept, but for their numbers and checksums, or they're of the headers and written anew.
    std::vector<OggPage> replaced;
    std::set<int64_t> kept;
    for (const OggPage &p : was) {
        int64_t head = c.kept.whole(p.at, 18), rest = c.kept.whole(p.at + 26, p.end - p.at - 26);
        if (head >= 0 && rest == head + 26 && by_place.count(head)) {
            kept.insert(head);
            continue;
        }
        if (p.granule != 0 && p.granule != -1) return AUDIO_LOST;
        replaced.push_back(p);
    }
    if (!was.empty() && was[0].at > 0 && c.kept.whole(0, was[0].at) != 0) return BROKEN;
    int64_t rest = c.was.length() - was_end;
    if (rest > 0 && c.kept.whole(was_end, rest) < 0) {
        // TagLib numbers a page that was cut off like the others.
        int64_t head = c.kept.whole(was_end, 18);
        if (!c.was.is(was_end, "OggS") || rest <= 26 || head < 0 || c.kept.whole(was_end + 26, rest - 26) != head + 26) return AUDIO_LOST;
    }
    if (was_end == c.was.length() && now_end != c.now.length()) return BROKEN;

    std::vector<OggPage> written;
    for (const OggPage &p : now) {
        if (!kept.count(p.at)) written.push_back(p);
        if (!c.kept.untouched(p.at, p.end - p.at) && ogg_checksum(c.now.read(p.at, p.end - p.at)) != c.now.number(p.at + 22, 4, false)) return BROKEN;
    }
    // All of the header packets but the comments are the same.
    for (const OggPage &p : written)
        if (replaced.empty() || p.serial != replaced[0].serial) return BROKEN;
    if (!replaced.empty()) {
        std::vector<std::string> a = ogg_packets(c.was, replaced, replaced[0].serial), b = ogg_packets(c.now, written, replaced[0].serial);
        if (a.size() != b.size()) return BROKEN;
        int changed = 0;
        for (size_t i = 0; i < a.size(); i++) changed += a[i] != b[i];
        if (changed > 1) return AUDIO_LOST;
    }
    auto in_order = [](const std::vector<OggPage> &pages) {
        std::map<int64_t, int64_t> last;
        for (const OggPage &p : pages) {
            auto it = last.find(p.serial);
            if (it != last.end() && p.number != it->second + 1) return false;
            last[p.serial] = p.number;
        }
        return true;
    };
    return in_order(was) && !in_order(now) ? BROKEN : "";
}

// ---- FLAC -----------------------------------------------------------------------------------------------------------

int64_t id3v2_size(const View &v, int64_t at)
{
    ByteVector h = v.read(at, 10);
    if (h.size() < 10 || !h.startsWith("ID3")) return 0;
    for (int i = 6; i < 10; i++)
        if ((unsigned char) h[i] >= 0x80) return 0;
    return 10 + (h[5] & 0x10 ? 10 : 0) + (h[6] << 21 | h[7] << 14 | h[8] << 7 | h[9]);
}

// ID3v2 tags that follow each other. TagLib takes them for one, and writes a new one over all of them.
int64_t id3v2_tags_size(const View &v)
{
    int64_t at = 0;
    while (int64_t size = id3v2_size(v, at)) at += size;
    return at;
}

struct FlacShape {
    int64_t start = -1;
    int64_t audio = -1;
    std::vector<ByteVector> blocks; // Those that TagLib has no business with, with their type first
};

FlacShape flac_shape(const View &v)
{
    FlacShape f;
    // Behind a tag, as TagLib looks for it: more tags, zeros or something else may come first.
    int64_t at = id3v2_tags_size(v);
    while (!v.is(at, "fLaC")) {
        int found = v.read(at, 1 << 20).find("fLaC");
        if (found < 0 && at + (1 << 20) >= v.length()) return f;
        at += found < 0 ? (1 << 20) - 3 : found;
    }
    f.start = at;
    for (at += 4;;) {
        ByteVector head = v.read(at, 4);
        if (head.size() < 4) return f;
        int type = head[0] & 0x7F;
        int64_t size = (int64_t) head.toUInt(1U, 3U);
        if (at + 4 + size > v.length()) return f;
        if (type == 0 || type == 3 || type == 5) f.blocks.push_back(ByteVector(1, (char) type) + v.read(at + 4, size));
        at += 4 + size;
        if (head[0] & 0x80) break;
    }
    f.audio = at;
    return f;
}

std::string check_flac(const Compared &c)
{
    FlacShape was = flac_shape(c.was), now = flac_shape(c.now);
    if (was.audio < 0) return "";
    int64_t end = c.was.length();
    if (end - was.audio >= 128 && c.was.is(end - 128, "TAG")) end -= 128;
    if (end > was.audio && c.kept.whole(was.audio, end - was.audio) != now.audio) return AUDIO_LOST;
    int64_t tag = id3v2_tags_size(c.was);
    if (was.start > tag && c.kept.whole(tag, was.start - tag) < 0) return BROKEN;
    return was.blocks == now.blocks ? "" : BROKEN;
}

// ---- ASF ------------------------------------------------------------------------------------------------------------

struct AsfShape {
    int64_t header = 0;
    bool exact = true;
    std::multiset<std::string> others; // The objects that TagLib doesn't write to
};

void asf_objects(const View &v, int64_t at, int64_t end, bool inside, AsfShape *out)
{
    // Content description, extended content description, padding; and in the header extension, metadata and its library
    static const std::string TAG_OBJECTS[] = {std::string("\x33\x26\xB2\x75", 4), std::string("\x40\xA4\xD0\xD2", 4), std::string("\x74\xD4\x06\x18", 4),
                                              std::string("\xEA\xCB\xF8\xC5", 4), std::string("\x94\x1C\x23\x44", 4)};
    while (at < end) {
        int64_t size = (int64_t) v.number(at + 16, 8, false);
        if (size < 24 || size > end - at) {
            out->exact = false;
            return;
        }
        ByteVector data = v.read(at, size);
        std::string object(data.data(), data.size());
        bool tag = false;
        for (const std::string &id : TAG_OBJECTS) tag = tag || object.compare(0, 4, id) == 0;
        if (!inside && object.compare(0, 4, "\xB5\x03\xBF\x5F") == 0) asf_objects(v, at + 46, at + size, true, out);
        else if (!tag) out->others.insert(std::move(object));
        at += size;
    }
}

AsfShape asf_shape(const View &v)
{
    AsfShape a;
    a.header = (int64_t) v.number(16, 8, false);
    if (a.header < 30 || a.header > v.length()) {
        a.exact = false;
        return a;
    }
    asf_objects(v, 30, a.header, false, &a);
    return a;
}

std::string check_asf(const Compared &c)
{
    AsfShape was = asf_shape(c.was), now = asf_shape(c.now);
    if (was.header > 0 && was.header < c.was.length() && c.kept.whole(was.header, c.was.length() - was.header) != now.header) return AUDIO_LOST;
    if (!was.exact) return "";
    return now.exact && was.others == now.others ? "" : BROKEN;
}

// ---- Formats that are audio with tags before and after --------------------------------------------------------------

// MPEG, TrueAudio, Monkey's Audio, Musepack and WavPack. Only tags may be taken out, and nothing put between audio.
std::string check_tagged(const Compared &c)
{
    const View &v = c.was;
    std::set<int64_t> seams = {0, v.length()}; // Where something may be put in
    int64_t end = v.length();
    if (end >= 128 && v.is(end - 128, "TAG")) seams.insert(end -= 128);
    int64_t ape = -1, ape_end = end;
    if (end >= 32 && v.is(end - 32, "APETAGEX")) {
        ape = end - (int64_t) v.number(end - 20, 4, false);
        if (v.number(end - 12, 4, false) & 0x80000000) ape -= 32;
        if (ape >= 0) seams.insert(ape);
    }
    int64_t at = 0;
    bool first = true;
    for (size_t i = 0; i <= c.kept.all().size(); i++) {
        bool last = i == c.kept.all().size();
        int64_t next = last ? v.length() : c.kept.all()[i].source;
        if (next == at && !first && !last && !seams.count(at)) return AUDIO_LOST;
        while (at < next) {
            int64_t size = id3v2_size(v, at);
            if (!size && at == ape) size = ape_end - ape;
            if (!size && at == v.length() - 128 && v.is(at, "TAG")) size = 128;
            if (!size) return AUDIO_LOST;
            at += size; // A tag that says it's longer than what was taken out: the rest stays.
        }
        if (!last) at = std::max(at, next + c.kept.all()[i].length);
        first = false;
    }
    return "";
}

// ---- DSF and DSDIFF -------------------------------------------------------------------------------------------------

std::string check_dsf(const Compared &c)
{
    int64_t tag = (int64_t) c.was.number(20, 8, false), said = (int64_t) c.was.number(12, 8, false);
    int64_t end = std::min(tag ? tag : said, c.was.length()); // What comes after that isn't DSF's.
    if (end > 28 && c.kept.whole(28, end - 28) != 28) return AUDIO_LOST;
    if (said != c.was.length()) return "";
    tag = (int64_t) c.now.number(20, 8, false);
    if ((int64_t) c.now.number(12, 8, false) != c.now.length()) return BROKEN;
    return !tag || id3v2_size(c.now, tag) == c.now.length() - tag ? "" : BROKEN;
}

std::vector<Box> dsdiff_chunks(const View &v, bool *exact)
{
    std::vector<Box> result;
    int64_t at = 16;
    if ((int64_t) v.number(4, 8) != v.length() - 12) *exact = false;
    while (at + 12 <= v.length()) {
        int64_t size = (int64_t) v.number(at + 4, 8);
        if (size < 0 || size > v.length() - at - 12) break;
        result.push_back({v.read(at, 4), at, at + 12, at + 12 + size});
        at += 12 + size + (size & 1);
    }
    if (at != v.length()) *exact = false;
    return result;
}

std::string check_dsdiff(const Compared &c)
{
    bool was_exact = true, now_exact = true;
    std::vector<Box> was = dsdiff_chunks(c.was, &was_exact), now = dsdiff_chunks(c.now, &now_exact);
    std::set<int64_t> places;
    for (const Box &b : now) places.insert(b.at);
    for (const Box &b : was) {
        if (b.type == "ID3 " || b.type == "id3 " || b.type == "DIIN" || b.type == "PROP") continue;
        int64_t there = c.kept.whole(b.at, b.end - b.at);
        if (there < 0) return AUDIO_LOST;
        if (!places.count(there)) return BROKEN;
    }
    return was_exact && !now_exact ? BROKEN : "";
}

// ---- WAV and AIFF ---------------------------------------------------------------------------------------------------

struct RiffChunk {
    ByteVector name;
    int64_t at = 0; // Of its contents
    int64_t size = 0;
};

// The chunks as TagLib sees them: a chunk may lack its padding byte, or say it goes on past the end of the file.
struct RiffShape {
    std::vector<RiffChunk> chunks;
    int64_t end = 12; // Of the last one, with its padding
};

bool is_riff_tag(const View &v, const RiffChunk &k)
{
    return k.name == "ID3 " || k.name == "id3 " || k.name == "bext" || k.name == "iXML" || (k.name == "LIST" && v.is(k.at, "INFO"));
}

std::string check_riff(const Compared &c, const RiffShape &was, const RiffShape &now)
{
    bool big = c.was.is(0, "FORM"), wide = !big && !c.was.is(0, "RIFF");
    if (!wide && c.now.length() - 8 > 0xffffffffLL && c.was.length() - 8 <= 0xffffffffLL) return "the file would be larger than 4 GB, which it has no room to say";
    size_t n = 0;
    for (const RiffChunk &k : was.chunks) {
        if (is_riff_tag(c.was, k)) continue;
        while (n < now.chunks.size() && is_riff_tag(c.now, now.chunks[n])) n++;
        if (n == now.chunks.size() || now.chunks[n].name != k.name || now.chunks[n].size != k.size) return BROKEN;
        const RiffChunk &m = now.chunks[n++];
        if (k.name == "ds64") continue; // The sizes of an RF64, the file's among them
        if (k.size && c.kept.whole(k.at, k.size) != m.at) return AUDIO_LOST;
        if (!wide && (int64_t) c.now.number(m.at - 4, 4, big) != k.size) return BROKEN;
    }
    while (n < now.chunks.size() && is_riff_tag(c.now, now.chunks[n])) n++;
    if (n != now.chunks.size()) return BROKEN;
    if (was.end < c.was.length() && c.kept.whole(was.end, c.was.length() - was.end) < 0) return AUDIO_LOST;
    return "";
}

// TagLib keeps these to itself and its formats.
struct RiffAccess : TagLib::RIFF::File {
    static RiffShape shape(TagLib::RIFF::File *f)
    {
        RiffShape r;
        unsigned int count = (f->*&RiffAccess::chunkCount)();
        for (unsigned int i = 0; i < count; i++) {
            RiffChunk k;
            k.name = (f->*&RiffAccess::chunkName)(i);
            k.at = (f->*&RiffAccess::chunkOffset)(i);
            k.size = (f->*&RiffAccess::chunkDataSize64)(i);
            r.end = k.at + k.size + (f->*&RiffAccess::chunkPadding)(i);
            r.chunks.push_back(std::move(k));
        }
        return r;
    }
};

// ---- All of them ----------------------------------------------------------------------------------------------------

// What's wrong with the file that the changes in the stream would make, or "". `file` is TagLib's parse of the new
// contents, and `riff` is the shape that a WAV or AIFF had before.
std::string check_layout(EditStream *stream, TagLib::File *file, const RiffShape &riff)
{
    Compared c{{stream, true}, {stream, false}, Kept(stream)};
    if (dynamic_cast<TagLib::MP4::File *>(file)) return check_mp4(c);
    if (dynamic_cast<TagLib::Matroska::File *>(file)) return check_matroska(c);
    if (dynamic_cast<TagLib::Ogg::File *>(file)) return check_ogg(c);
    if (dynamic_cast<TagLib::FLAC::File *>(file)) return check_flac(c);
    if (dynamic_cast<TagLib::ASF::File *>(file)) return check_asf(c);
    if (dynamic_cast<TagLib::DSF::File *>(file)) return check_dsf(c);
    if (dynamic_cast<TagLib::DSDIFF::File *>(file)) return check_dsdiff(c);
    if (auto *f = dynamic_cast<TagLib::RIFF::File *>(file)) return check_riff(c, riff, RiffAccess::shape(f));
    return check_tagged(c);
}

} // namespace
