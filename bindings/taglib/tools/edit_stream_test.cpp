// Tests edit_stream.h: random edits against a plain string, on a real file, with every single write made to fail in
// turn. tools/build_libs.jai compiles and runs this whenever it builds the archive, with a folder for its file:
//   edit_stream_test <folder>
#define EDIT_STREAM_TEST
#define EDIT_STREAM_CHUNK 61 // So that a move of a few hundred bytes takes many steps
#include "edit_stream.h"

#include <cstdio>
#include <cstdlib>
#include <random>

using TagLib::ByteVector;

static std::mt19937 generator(20261211);
static int64_t below(int64_t n) { return n <= 0 ? 0 : (int64_t) (generator() % (uint64_t) n); }

static std::string some_bytes(int64_t count)
{
    std::string s((size_t) count, '\0');
    for (char &c : s) c = (char) generator();
    return s;
}

static void check(bool ok, const char *what, int round)
{
    if (ok) return;
    printf("edit_stream_test: round %d: %s\n", round, what);
    exit(1);
}

static void write_file(const std::string &path, const std::string &data)
{
    FILE *f = fopen(path.c_str(), "wb");
    if (!f || fwrite(data.data(), 1, data.size(), f) != data.size() || fclose(f) != 0) {
        printf("edit_stream_test: can't write %s\n", path.c_str());
        exit(1);
    }
}

static std::string read_file(const std::string &path)
{
    std::string data;
    char buffer[4096];
    FILE *f = fopen(path.c_str(), "rb");
    if (!f) return "no file";
    for (size_t n; (n = fread(buffer, 1, sizeof buffer, f)) > 0;) data.append(buffer, n);
    fclose(f);
    return data;
}

static ByteVector bytes(const std::string &s) { return ByteVector(s.data(), (unsigned int) s.size()); }

// One edit, to the stream and to the string that it should equal.
static void edit(EditStream &stream, std::string &model)
{
    int64_t size = (int64_t) model.size();
    int64_t at = below(size + 1);
    switch (below(6)) {
    case 0:
    case 1: { // A tag that grows or shrinks
        int64_t old = below(std::min<int64_t>(size - at, 300) + 1);
        std::string data = some_bytes(below(3) ? below(300) : old);
        stream.insert(bytes(data), at, (size_t) old);
        model.replace((size_t) at, (size_t) old, data);
        break;
    }
    case 2: {
        int64_t count = below(200) + 1;
        stream.removeBlock(at, (size_t) count);
        if (at < size) model.erase((size_t) at, (size_t) count);
        break;
    }
    case 3: { // Numbers written one after another, as MP4's tables and Ogg's pages are
        stream.seek(at);
        for (int i = (int) below(20); i >= 0; i--) {
            std::string data = some_bytes(4);
            stream.writeBlock(bytes(data));
            if (model.size() < (size_t) at + 4) model.resize((size_t) at + 4);
            model.replace((size_t) at, 4, data);
            at += 4;
        }
        break;
    }
    case 4: {
        int64_t to = below(8) ? size - below(std::min<int64_t>(size, 100) + 1) : size + below(50);
        stream.truncate(to);
        model.resize((size_t) to);
        break;
    }
    default: { // Past the end
        std::string data = some_bytes(below(100) + 1);
        int64_t gap = below(3) ? 0 : below(50);
        stream.seek(gap, TagLib::IOStream::End);
        stream.writeBlock(bytes(data));
        model.resize(model.size() + (size_t) gap);
        model += data;
    }
    }
}

static void check_reads(EditStream &stream, const std::string &model, int round)
{
    check(stream.length() == (TagLib::offset_t) model.size(), "wrong length", round);
    for (int i = 0; i < 4; i++) {
        int64_t at = below((int64_t) model.size() + 10);
        size_t count = (size_t) below(i ? 100 : 100000);
        stream.seek(at);
        std::string want = (size_t) at < model.size() ? model.substr((size_t) at, count) : "";
        ByteVector got = stream.readBlock(count);
        check(std::string(got.data(), got.size()) == want, "read something else than was written", round);
        check(stream.tell() == at + (int64_t) want.size(), "wrong position after reading", round);
    }
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        printf("usage: edit_stream_test <folder>\n");
        return 2;
    }
    std::string path = std::string(argv[1]) + "/edit_stream_test.bin";
#ifdef _WIN32
    RawFile::Path native(path.begin(), path.end()); // ASCII
#else
    RawFile::Path native = path;
#endif
    int64_t failures = 0;
    std::string why;
    for (int round = 0; round < 400; round++) {
        std::string original = some_bytes(below(10) ? below(3000) : 0);
        write_file(path, original);
        EditStream stream(native);
        EditStream memory(original.data(), original.size());
        check(stream.isOpen() && !stream.readOnly(), "can't open the file for writing", round);
        std::string model = original;
        for (int save = 0; save < 2; save++) {
            std::string before = model;
            for (int i = (int) below(5); i >= 0; i--) {
                auto state = generator;
                std::string twin = model;
                edit(stream, model);
                generator = state; // The same edit again
                edit(memory, twin);
                check(twin == model, "the test isn't repeatable", round);
            }
            check_reads(stream, model, round);
            check_reads(memory, model, round);

            // Every write fails once, and the file has to be as before. Then it works.
            for (int64_t n = 0;; n++) {
                writes_until_failure = n;
                bool ok = stream.commit(&why);
                bool failed = writes_until_failure < 0;
                writes_until_failure = -1;
                if (!failed) {
                    check(ok, why.c_str(), round);
                    break;
                }
                failures++;
                check(!ok, "a failed write was taken for success", round);
                check(read_file(path) == before, "the file isn't as it was before a failed save", round);
                check(stream.length() == (TagLib::offset_t) model.size(), "a failed save lost the changes", round);
            }
            check(read_file(path) == model, "the file doesn't hold what was written", round);
            check_reads(stream, model, round);
            check(memory.commit(&why) && memory.memory == model, "the bytes in memory don't hold what was written", round);
        }
    }

    // The undo's own writes fail as well: one of them, some, or all that follow, with the file's size or without. Then the
    // error says whether the file is damaged, and tells the truth. It's never success, and nothing more is written.
    int64_t damaged = 0, undone = 0;
    for (int round = 0; round < 300; round++) {
        std::string original = some_bytes(below(1500) + 200);
        std::string model = original;
        auto edits = generator;
        for (int64_t n = 0;; n++) {
            generator = edits;
            write_file(path, original);
            EditStream stream(native);
            model = original;
            for (int i = (int) below(4); i >= 0; i--) edit(stream, model);
            failures_in_a_row = round % 3 == 0 ? 2 : round % 3 == 1 ? 5 : INT64_MAX;
            sizes_fail = round % 2 == 1;
            writes_until_failure = n;
            bool ok = stream.commit(&why);
            bool failed = writes_until_failure < 0;
            writes_until_failure = -1;
            if (!failed) {
                sizes_fail = false;
                check(ok ? read_file(path) == model : !why.empty(), "a save without a failed write", round);
                break;
            }
            check(!ok, "a failed write was taken for success", round);
            if (n == 0 && model.size() > original.size() && !sizes_fail)
                check(read_file(path) == original, "something was written over before there was room to grow", round);
            std::string now = read_file(path);
            bool says_damaged = why.find("DAMAGED") != std::string::npos;
            bool says_zeros = why.find("with zeros after it") != std::string::npos;
            if (says_damaged) {
                damaged++;
            } else if (says_zeros) {
                check(now.compare(0, original.size(), original) == 0 && now.find_first_not_of('\0', original.size()) == std::string::npos,
                      "the error says that only zeros were added, and that's wrong", round);
            } else {
                undone++;
                check(why.find("the file is as it was") != std::string::npos && now == original,
                      "the error says that the file is as it was, and it isn't", round);
            }
            sizes_fail = false;
            failures_in_a_row = 0; // The failures are over.
            writes_until_failure = 0;
            if (says_damaged || says_zeros)
                check(!stream.commit(&why) && writes_until_failure == 0 && read_file(path) == now, "wrote to a file that it had damaged", round);
            writes_until_failure = -1;
        }
    }
    failures_in_a_row = 1;
    check(damaged > 100 && undone > 100, "the undo wasn't tested", -1);

    // A change by something else isn't written over.
    write_file(path, "0123456789");
#ifndef _WIN32 // Where nothing else can open the file for writing meanwhile
    {
        EditStream stream(native);
        stream.insert(ByteVector("tag"), 0, 0);
        write_file(path, "0123456789, and more");
        check(!stream.commit(&why) && read_file(path) == "0123456789, and more", "wrote over somebody else's change", -1);
    }
    {
        // One that leaves the size as it is. The time is set, as two changes can come within one tick of the clock.
        write_file(path, "0123456789");
        EditStream stream(native);
        stream.insert(ByteVector("tag"), 0, 0);
        write_file(path, "9876543210");
        struct timespec times[2] = {{1000000000, 0}, {1000000000, 0}};
        check(utimensat(AT_FDCWD, path.c_str(), times, 0) == 0, "can't set a file's time", -1);
        check(!stream.commit(&why) && read_file(path) == "9876543210", "wrote over a change that kept the size", -1);
    }
    {
        // Another file in its place, as many programs save
        write_file(path, "0123456789");
        EditStream stream(native);
        stream.insert(ByteVector("tag"), 0, 0);
        write_file(path + ".new", "new contents");
        check(rename((path + ".new").c_str(), path.c_str()) == 0, "can't rename a file", -1);
        check(!stream.commit(&why) && read_file(path) == "new contents", "took a replaced file for its own", -1);
        check(why.find("replaced") != std::string::npos, why.c_str(), -1);
    }
#endif
    // Signals interrupt reading and writing, and it still works.
    for (int round = 0; round < 50; round++) {
        std::string model = some_bytes(2000);
        write_file(path, model);
        interrupted = true;
        {
            EditStream stream(native);
            for (int i = 0; i < 4; i++) edit(stream, model);
            check_reads(stream, model, round);
            check(stream.commit(&why), "an interrupted write was taken for a failure", round);
        }
        interrupted = false;
        check(read_file(path) == model, "an interrupted save wrote something else", round);
    }
    // The system says only at the end that something wasn't written.
    {
        write_file(path, "0123456789");
        EditStream stream(native);
        stream.insert(ByteVector("a tag"), 0, 3);
        syncs_until_failure = 0;
        check(!stream.commit(&why) && read_file(path) == "0123456789", "a failed fsync was taken for success", -1);
        syncs_until_failure = -1;
        check(stream.commit(&why) && read_file(path) == "a tag3456789", "no save after a failed fsync", -1);
    }
    // TagLib takes a read that fails for the end of the file, so nothing may be written after one.
    {
        write_file(path, "0123456789");
        EditStream stream(native);
        reads_fail = true;
        check(stream.readBlock(5).isEmpty(), "a read should have failed", -1);
        reads_fail = false;
        stream.insert(ByteVector("a tag"), 0, 0);
        check(!stream.commit(&why) && read_file(path) == "0123456789", "wrote after a failed read", -1);
        stream.rollback();
        stream.insert(ByteVector("a tag"), 0, 0);
        check(stream.commit(&why) && read_file(path) == "a tag0123456789", "no save after a failed read and a rollback", -1);
    }
    // Forgetting the changes
    {
        std::string original = some_bytes(3000), model = original;
        write_file(path, original);
        EditStream stream(native);
        for (int i = 0; i < 20; i++) edit(stream, model);
        stream.rollback();
        check_reads(stream, original, -1);
    }
    // Nothing to save: nothing is written.
    {
        EditStream stream(native);
        writes_until_failure = 0;
        check(stream.commit(&why) && writes_until_failure == 0, "wrote without a change", -1);
        writes_until_failure = -1;
    }
    remove(path.c_str());
    printf("edit_stream_test: 800 saves and %lld failed writes, all as they should be; with the undo failing too, %lld files damaged and %lld not, as the errors say\n",
           (long long) failures, (long long) damaged, (long long) undone);
    return 0;
}
