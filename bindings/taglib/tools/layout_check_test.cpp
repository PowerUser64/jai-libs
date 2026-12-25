// Tests layout_check.h: it has to see a single byte of audio changed, taken out or put in, in every format, and to have
// nothing against a file as it is. tools/build_libs.jai compiles and runs this whenever it builds the archive, with the
// files that the Jai tests use:
//   layout_check_test tests/files.jai
#include "layout_check.h"

#include <cstdio>
#include <cstdlib>
#include <memory>

#include "aifffile.h"
#include "apefile.h"
#include "mpcfile.h"
#include "opusfile.h"
#include "oggflacfile.h"
#include "speexfile.h"
#include "trueaudiofile.h"
#include "vorbisfile.h"
#include "wavpackfile.h"

using namespace TagLib;

// A file of files.jai, out of its base64.
static std::string load(const std::string &source, const std::string &name)
{
    size_t at = source.find("\n" + name + " :: #string END\n");
    if (at == std::string::npos) return "";
    at = source.find("END\n", at) + 4;
    std::string out, text = source.substr(at, source.find("\nEND", at) - at);
    uint32_t bits = 0;
    int count = 0;
    for (char c : text) {
        int value = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '+' ? 62 : c == '/' ? 63 : -1;
        if (value < 0) continue;
        bits = bits << 6 | (uint32_t) value;
        if ((count += 6) >= 8) out += (char) (bits >> (count -= 8) & 0xff);
    }
    return out;
}

struct Sample {
    const char *name;
    const char *marker; // The last of these is where the audio starts, or a little before it.
    int length;
    int skip;
    File *(*open)(IOStream *);
};

template <typename T> static File *open_as(IOStream *s) { return new T(s); }

static const Sample SAMPLES[] = {
    {"VORBIS_OGG", "OggS", 4, 60, open_as<Ogg::Vorbis::File>},
    {"OPUS_OPUS", "OggS", 4, 60, open_as<Ogg::Opus::File>},
    {"SPEEX_SPX", "OggS", 4, 60, open_as<Ogg::Speex::File>},
    {"FLAC_OGA", "OggS", 4, 60, open_as<Ogg::FLAC::File>},
    {"AAC_M4A", "mdat", 4, 90, open_as<MP4::File>},
    {"ALAC_M4A", "mdat", 4, 90, open_as<MP4::File>},
    {"FRAGMENTS_M4A", "mdat", 4, 90, open_as<MP4::File>},
    {"PCM_AIFF", "SSND", 4, 90, open_as<RIFF::AIFF::File>},
    {"WMA_WMA", "\x36\x26\xB2\x75", 4, 90, open_as<ASF::File>},
    {"WAVPACK_WV", "wvpk", 4, 90, open_as<WavPack::File>},
    {"TTA_TTA", "TTA1", 4, 90, open_as<TrueAudio::File>},
    {"OPUS_MKA", "\x1F\x43\xB6\x75", 4, 20, open_as<Matroska::File>},
    {"FLAC_MKA", "\x1F\x43\xB6\x75", 4, 20, open_as<Matroska::File>},
    {"SILENCE_APE", "MAC ", 4, 90, open_as<APE::File>},
    {"SV7_MPC", "MP+", 3, 90, open_as<MPC::File>},
    {"SV8_MPC", "MPCK", 4, 90, open_as<MPC::File>},
    {"NOISE_DSF", "data", 4, 90, open_as<DSF::File>},
    {"NOISE_DFF", "SLFTSRGT", 8, 90, open_as<DSDIFF::File>},
};

int main(int argc, char **argv)
{
    FILE *f = argc == 2 ? fopen(argv[1], "rb") : nullptr;
    if (!f) {
        printf("usage: layout_check_test tests/files.jai\n");
        return 2;
    }
    std::string source;
    char buffer[4096];
    for (size_t n; (n = fread(buffer, 1, sizeof buffer, f)) > 0;) source.append(buffer, n);
    fclose(f);
    size_t carriage;
    while ((carriage = source.find('\r')) != std::string::npos) source.erase(carriage, 1);

    int failures = 0, seen = 0;
    auto wrong = [&](const char *name, const char *what) {
        printf("layout_check_test: %s: %s\n", name, what);
        failures++;
    };
    for (const Sample &s : SAMPLES) {
        std::string data = load(source, s.name);
        size_t at = data.rfind(std::string(s.marker, (size_t) s.length));
        if (data.empty() || at == std::string::npos) {
            wrong(s.name, "not found");
            continue;
        }
        at += (size_t) s.skip;
        for (int damage = 0; damage < 4; damage++) {
            EditStream stream(data.data(), data.size());
            std::unique_ptr<File> before(s.open(&stream));
            auto *riff_before = dynamic_cast<RIFF::File *>(before.get());
            RiffShape riff = riff_before ? RiffAccess::shape(riff_before) : RiffShape();
            if (damage == 1) {
                stream.seek((offset_t) at);
                stream.writeBlock(ByteVector(1, (char) ~data[at]));
            }
            if (damage == 2) stream.removeBlock((offset_t) at, 1);
            if (damage == 3) stream.insert(ByteVector(1, 'x'), (offset_t) at, 0);
            stream.seek(0);
            std::unique_ptr<File> after(s.open(&stream));
            std::string problem = check_layout(&stream, after.get(), riff);
            if (damage == 0 && !problem.empty()) wrong(s.name, ("something wrong with the file as it is: " + problem).c_str());
            if (damage == 1 && problem.empty()) wrong(s.name, "a changed byte of audio wasn't seen");
            if (damage == 2 && problem.empty()) wrong(s.name, "a missing byte of audio wasn't seen");
            if (damage == 3 && problem.empty()) wrong(s.name, "a byte put into the audio wasn't seen");
            seen += damage && !problem.empty();
        }
    }
    // A FLAC, with an ID3v2 tag and zeros before it, whose audio isn't what it was
    {
        std::string data = std::string("ID3\x04\0\0\0\0\0\x0a", 10) + std::string(10 + 3000, '\0') + "fLaC";
        data += std::string("\x80\0\0\x22", 4) + std::string(34, '\1') + std::string(500, '\xAB');
        EditStream stream(data.data(), data.size());
        Compared same{{&stream, true}, {&stream, false}, Kept(&stream)};
        if (!check_flac(same).empty()) wrong("FLAC", "something wrong with the file as it is");
        stream.seek((offset_t) data.size() - 100);
        stream.writeBlock(ByteVector(1, 'x'));
        if (check_flac({{&stream, true}, {&stream, false}, Kept(&stream)}).empty()) wrong("FLAC", "a changed byte behind tags and zeros wasn't seen");
    }
    // A size that means "unknown" in an element that has been written anew
    {
        std::string data = load(source, "OPUS_MKA");
        size_t tag = data.find("\x73\x73", data.rfind("\x12\x54\xC3\x67")) + 2;
        bool wide = !((unsigned char) data[tag] & 0x80);
        EditStream stream(data.data(), data.size());
        stream.seek((offset_t) tag);
        stream.writeBlock(wide ? ByteVector("\x7F\xFF", 2) : ByteVector("\xFF", 1));
        if (check_matroska({{&stream, true}, {&stream, false}, Kept(&stream)}).empty()) wrong("OPUS_MKA", "an unknown size wasn't seen");
    }
    // Positions that the file gives of itself, when what they lead to has moved
    for (const char *name : {"AAC_M4A", "FRAGMENTS_M4A"}) {
        std::string data = load(source, name);
        EditStream stream(data.data(), data.size());
        size_t first = data.find("moov") + 4;
        std::string box("\0\0\0\x0c" "free" "\0\0\0\0", 12);
        stream.insert(ByteVector(box.data(), (unsigned int) box.size()), (offset_t) first, 0);
        stream.seek((offset_t) first - 8); // moov's own size
        unsigned int size = stream.readBlock(4).toUInt(0U);
        stream.seek((offset_t) first - 8);
        stream.writeBlock(ByteVector::fromUInt(size + 12));
        Compared c{{&stream, true}, {&stream, false}, Kept(&stream)};
        if (check_mp4(c).empty()) wrong(name, "positions that are wrong weren't seen");
    }
    {
        std::string data = load(source, "OPUS_MKA");
        size_t place = data.find("\x53\xAC", data.find("\x11\x4D\x9B\x74")) + 3; // Where SeekHead says that something is
        EditStream stream(data.data(), data.size());
        stream.seek((offset_t) place);
        stream.writeBlock(ByteVector(1, (char) (data[place] + 1)));
        if (check_matroska({{&stream, true}, {&stream, false}, Kept(&stream)}).empty()) wrong("OPUS_MKA", "a wrong index wasn't seen");
    }
    // An Ogg page with other audio in it, and a checksum that's right
    {
        std::string data = load(source, "OPUS_OPUS");
        size_t page = data.rfind("OggS");
        EditStream stream(data.data(), data.size());
        stream.seek((offset_t) page + 60);
        stream.writeBlock(ByteVector(1, (char) ~data[page + 60]));
        stream.seek((offset_t) page);
        ByteVector sum = ByteVector::fromUInt(ogg_checksum(stream.readBlock(data.size() - page)), false);
        stream.seek((offset_t) page + 22);
        stream.writeBlock(sum);
        if (check_ogg({{&stream, true}, {&stream, false}, Kept(&stream)}) != AUDIO_LOST) wrong("OPUS_OPUS", "changed audio with a right checksum wasn't seen");
    }
    auto compared = [](EditStream &stream) { return Compared{{&stream, true}, {&stream, false}, Kept(&stream)}; };
    // An encrypted MP4's table of positions (saio), which nobody corrects
    {
        auto box = [](const std::string &type, const std::string &contents) {
            ByteVector size = ByteVector::fromUInt((unsigned int) contents.size() + 8);
            return std::string(size.data(), 4) + type + contents;
        };
        std::string place(4, '\0');
        for (int round = 0; round < 2; round++) { // The second time with the right position
            std::string moov = box("moov", box("trak", box("mdia", box("minf", box("stbl", box("saio", std::string("\0\0\0\0\0\0\0\1", 8) + place))))));
            ByteVector at = ByteVector::fromUInt((unsigned int) moov.size() + 8);
            place.assign(at.data(), 4);
            if (!round) continue;
            std::string data = moov + box("mdat", std::string(300, '\xAB'));
            EditStream stream(data.data(), data.size());
            if (!check_mp4(compared(stream)).empty()) wrong("saio", "something wrong with the file as it is");
            stream.insert(ByteVector("\0\0\0\x0c" "free" "\0\0\0\0", 12), 8, 0);
            stream.seek(0);
            stream.writeBlock(ByteVector::fromUInt((unsigned int) moov.size() + 12));
            if (check_mp4(compared(stream)) != NOT_FOUND) wrong("saio", "a position that's wrong wasn't seen");
        }
    }
    // Ogg: a page with a wrong number and a right checksum, a page with a wrong checksum, and other header packets
    for (int damage = 0; damage < 3; damage++) {
        std::string data = load(source, "VORBIS_OGG");
        size_t page = damage == 2 ? data.find("OggS", 4) : data.rfind("OggS"), next = data.find("OggS", page + 4);
        if (next == std::string::npos) next = data.size();
        EditStream stream(data.data(), data.size());
        if (damage == 2) {
            size_t comments = data.find("\x03vorbis", page), setup = data.find("\x05vorbis", page);
            for (size_t at : {comments + 12, setup + 30}) {
                stream.seek((offset_t) at);
                stream.writeBlock(ByteVector(1, (char) ~data[at]));
            }
        } else {
            stream.seek((offset_t) page + (damage ? 22 : 18));
            stream.writeBlock(ByteVector(1, (char) (data[page + (damage ? 22 : 18)] + 1)));
        }
        if (damage != 1) {
            stream.seek((offset_t) page);
            ByteVector sum = ByteVector::fromUInt(ogg_checksum(stream.readBlock(next - page)), false);
            stream.seek((offset_t) page + 22);
            stream.writeBlock(sum);
        }
        std::string problem = check_ogg(compared(stream));
        if (damage == 0 && problem != BROKEN) wrong("VORBIS_OGG", "a wrong page number wasn't seen");
        if (damage == 1 && problem != BROKEN) wrong("VORBIS_OGG", "a wrong checksum wasn't seen");
        if (damage == 2 && problem != AUDIO_LOST) wrong("VORBIS_OGG", "other header packets weren't seen");
    }
    // FLAC: the block that says how the audio is coded
    {
        std::string data = std::string("fLaC\x80\0\0\x22", 8) + std::string(34, '\1') + std::string(500, '\xAB');
        EditStream stream(data.data(), data.size());
        stream.seek(20);
        stream.writeBlock(ByteVector(1, 'x'));
        if (check_flac(compared(stream)).empty()) wrong("FLAC", "a changed STREAMINFO wasn't seen");
    }
    if (failures) return 1;
    printf("layout_check_test: %d ways to damage audio in %d files, all seen\n", seen, (int) (sizeof SAMPLES / sizeof *SAMPLES));
    return 0;
}
