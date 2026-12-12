// The stream TagLib reads and writes through in this binding, in place of its own FileStream and ByteVectorStream.
//
// TagLib's FileStream writes straight into the file and doesn't look at whether a write worked. With a full disk, a tag
// that grows pushed the audio along, lost its end, and save() still said that all was well. Here TagLib's changes are
// only noted, as a list of pieces: stretches of the file as it is, and new bytes between them. `commit` then puts them
// into the file, in this order:
//   1. The room that the file grows by is written with zeros. If that fails, the file is cut back, and is as it was.
//   2. What moves is moved, what's new is written, and every write is checked. If one fails, all of it is undone.
// After a failed commit, `rollback` forgets the changes, so that the next save starts from what's in the file.
//
// The file is changed in place, so its links, owner, permissions and attributes stay. The price: if the computer stops
// while a file is being written, that file can be left broken, as with TagLib's own stream.
#pragma once

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

#include "tbytevector.h"
#include "tiostream.h"

#ifdef _WIN32
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  ifndef NOMINMAX
#    define NOMINMAX
#  endif
#  include <windows.h>
#else
#  include <fcntl.h>
#  include <sys/stat.h>
#  include <unistd.h>
#endif

// For edit_stream_test.cpp, which moves little at a time and makes writes fail.
#ifndef EDIT_STREAM_CHUNK
#  define EDIT_STREAM_CHUNK (256 * 1024)
#endif
#ifdef EDIT_STREAM_TEST
static int64_t writes_until_failure = -1; // -1: none fails. Counts down, and the one at 0 writes half and then fails.
static int64_t failures_in_a_row = 1;     // How many fail then, those of the undo among them
static bool sizes_fail = false;           // Setting the file's size fails as well, as when the drive is gone
static bool reads_fail = false;
static int64_t syncs_until_failure = -1;
static bool interrupted = false;          // Every other read and write is interrupted by a signal before it does anything.
#  ifndef _WIN32
static bool interrupt()
{
    static bool now = false;
    now = interrupted && !now;
    if (now) errno = EINTR;
    return now;
}
#    define pread(...) (interrupt() ? -1 : ::pread(__VA_ARGS__))
#    define pwrite(...) (interrupt() ? -1 : ::pwrite(__VA_ARGS__))
#  endif
#endif

namespace {

// A file by its handle, read and written at given places, with every failure reported.
class RawFile
{
public:
#ifdef _WIN32
    using Path = std::wstring;
    using Code = DWORD;
#else
    using Path = std::string;
    using Code = int;
#endif
    // Two of these differ if something else wrote to the file in between.
    struct Stamp {
        int64_t size = 0;
        int64_t seconds = 0;
        int64_t fraction = 0;
        uint64_t device = 0;
        uint64_t node = 0;
        bool operator==(const Stamp &o) const
        {
            return size == o.size && seconds == o.seconds && fraction == o.fraction && device == o.device && node == o.node;
        }
    };

    RawFile() = default;
    RawFile(const RawFile &) = delete;
    RawFile &operator=(const RawFile &) = delete;
    ~RawFile() { close(); }

    Code error = 0; // Of the last call that failed
    bool read_only = false;

    std::string error_text() const
    {
#ifdef _WIN32
        if (error == ERROR_DISK_FULL || error == ERROR_HANDLE_DISK_FULL) return "there is not enough space on the disk";
        return "Windows error " + std::to_string(error);
#else
        return strerror(error);
#endif
    }

#ifdef _WIN32
    bool is_open() const { return handle != INVALID_HANDLE_VALUE; }

    // For writing as well if that's allowed. Others may read the file meanwhile, and not write to it.
    bool open(const Path &path)
    {
        handle = CreateFileW(path.c_str(), GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
        read_only = !is_open();
        if (read_only) handle = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
        return is_open() || failed();
    }

    void close()
    {
        if (is_open()) CloseHandle(handle);
        handle = INVALID_HANDLE_VALUE;
    }

    bool stamp(Stamp *out)
    {
        LARGE_INTEGER size;
        if (!GetFileSizeEx(handle, &size)) return failed();
        *out = Stamp{size.QuadPart, 0, 0, 0, 0}; // Nothing else can write to it meanwhile, and the time is set late
        return true;
    }

    // Whether this file is still the one at `path`. Windows lets nobody delete or rename it while it's open here.
    bool is_at(const Path &) { return true; }

    bool set_size(int64_t size)
    {
        LARGE_INTEGER to;
        to.QuadPart = size;
        return (SetFilePointerEx(handle, to, nullptr, FILE_BEGIN) && SetEndOfFile(handle)) || failed();
    }

    bool sync() { return FlushFileBuffers(handle) || failed(); }
#else
    bool is_open() const { return fd >= 0; }

    // For writing as well if that's allowed.
    bool open(const Path &path)
    {
        fd = ::open(path.c_str(), O_RDWR | O_CLOEXEC);
        read_only = !is_open();
        if (read_only) fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
        return is_open() || failed();
    }

    void close()
    {
        if (is_open()) ::close(fd);
        fd = -1;
    }

    bool stamp(Stamp *out)
    {
        struct stat info;
        if (fstat(fd, &info) != 0) return failed();
        *out = stamp_of(info);
        return true;
    }

    // Whether this file is still the one at `path`. Many programs save by putting a new file in the old one's place, and
    // what's written to the old one then is gone when it's closed.
    bool is_at(const Path &path)
    {
        struct stat here, there;
        return fstat(fd, &here) == 0 && ::stat(path.c_str(), &there) == 0 && here.st_dev == there.st_dev && here.st_ino == there.st_ino;
    }

    bool set_size(int64_t size)
    {
        int r;
        do r = ftruncate(fd, size); while (r != 0 && errno == EINTR);
        return r == 0 || failed();
    }

    // Some file systems have no fsync, which isn't a failed write.
    bool sync() { return fsync(fd) == 0 || errno == EINVAL || errno == ENOTSUP || errno == ENOSYS || failed(); }
#endif

    // Reads up to `count` bytes, fewer only at the end of the file. -1 if reading failed.
    int64_t read_at(int64_t at, char *to, int64_t count)
    {
        int64_t done = 0;
        while (done < count) {
            int64_t n = transfer(false, at + done, to + done, count - done);
            if (n < 0) return -1;
            if (n == 0) break;
            done += n;
        }
        return done;
    }

    bool write_at(int64_t at, const char *from, int64_t count)
    {
        while (count > 0) {
            int64_t n = transfer(true, at, const_cast<char *>(from), count);
            if (n <= 0) return false;
            at += n;
            from += n;
            count -= n;
        }
        return true;
    }

private:
#ifndef _WIN32
    static Stamp stamp_of(const struct stat &info)
    {
#  ifdef __APPLE__
        return Stamp{info.st_size, info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, (uint64_t) info.st_dev, (uint64_t) info.st_ino};
#  else
        return Stamp{info.st_size, info.st_mtim.tv_sec, info.st_mtim.tv_nsec, (uint64_t) info.st_dev, (uint64_t) info.st_ino};
#  endif
    }
#endif

    bool failed()
    {
#ifdef _WIN32
        error = GetLastError();
#else
        error = errno;
#endif
        return false;
    }

    int64_t transfer(bool write, int64_t at, char *data, int64_t count)
    {
        count = std::min<int64_t>(count, 1 << 30);
#ifdef EDIT_STREAM_TEST
        if (!write && reads_fail) {
            error = 5;
            return -1;
        }
        static int64_t still_failing = 0;
        if (write && writes_until_failure >= 0 && writes_until_failure-- == 0) still_failing = failures_in_a_row;
        else if (writes_until_failure >= 0) still_failing = 0;
        if (write && still_failing > 0) {
            int64_t after = still_failing - 1;
            still_failing = 0;
            if (count > 1) transfer(true, at, data, count / 2);
            still_failing = after;
#  ifdef _WIN32
            error = ERROR_DISK_FULL;
#  else
            error = ENOSPC;
#  endif
            return -1;
        }
#endif
#ifdef _WIN32
        OVERLAPPED place = {};
        place.Offset = (DWORD) (at & 0xffffffff);
        place.OffsetHigh = (DWORD) (at >> 32);
        DWORD n = 0;
        BOOL ok = write ? WriteFile(handle, data, (DWORD) count, &n, &place) : ReadFile(handle, data, (DWORD) count, &n, &place);
        if (!ok) {
            if (!write && GetLastError() == ERROR_HANDLE_EOF) return 0;
            failed();
            return -1;
        }
        if (write && n == 0) error = ERROR_DISK_FULL;
        return n;
#else
        ssize_t n;
        do n = write ? pwrite(fd, data, (size_t) count, at) : pread(fd, data, (size_t) count, at); while (n < 0 && errno == EINTR);
        if (n < 0) failed();
        if (n == 0 && write) error = ENOSPC;
        return n;
#endif
    }

#ifdef _WIN32
    HANDLE handle = INVALID_HANDLE_VALUE;
#else
    int fd = -1;
#endif
};

class EditStream : public TagLib::IOStream
{
public:
    // Over bytes in memory.
    EditStream(const char *data, size_t count) : memory(data, count), in_memory(true), size(count) { reset(); }

    // Over a file. `is_open` says whether it worked, and `file.error` why not.
    explicit EditStream(const RawFile::Path &path) : path(path)
    {
        if (!file.open(path) || !file.stamp(&stamp)) return;
        size = stamp.size;
        opened = true;
        reset();
    }

    RawFile file;
    std::string memory;      // What's being edited, for bytes in memory, as of the last commit
    bool name_hidden = false; // So that TagLib goes by the contents alone

    // ---- What TagLib calls

    TagLib::FileName name() const override
    {
#ifdef _WIN32
        return TagLib::FileName(name_hidden ? L"" : path.c_str());
#else
        return name_hidden ? "" : path.c_str();
#endif
    }

    TagLib::ByteVector readBlock(size_t count) override
    {
        int64_t n = std::min<int64_t>((int64_t) std::min<size_t>(count, UINT32_MAX), length() - position);
        if (n <= 0 || position < 0) return TagLib::ByteVector();
        TagLib::ByteVector result((unsigned int) n, 0);
        n = read_logical(position, result.data(), n);
        result.resize((unsigned int) n);
        position += n;
        return result;
    }

    void writeBlock(const TagLib::ByteVector &data) override
    {
        if (readOnly() || position < 0) return;
        int64_t old = std::clamp<int64_t>(length() - position, 0, data.size());
        replace(position, old, data.data(), data.size());
        position += data.size();
    }

    void insert(const TagLib::ByteVector &data, TagLib::offset_t start, size_t replaced) override
    {
        if (readOnly() || start < 0) return;
        int64_t old = std::min<int64_t>((int64_t) std::min<size_t>(replaced, INT64_MAX), std::max<int64_t>(length() - start, 0));
        replace(start, old, data.data(), data.size());
        position = start + data.size();
    }

    void removeBlock(TagLib::offset_t start, size_t count) override
    {
        if (readOnly() || start < 0 || start >= length()) return;
        replace(start, (int64_t) std::min<uint64_t>(count, (uint64_t) (length() - start)), nullptr, 0);
        position = start;
    }

    void truncate(TagLib::offset_t to) override
    {
        if (readOnly() || to < 0) return;
        if (to < length()) replace(to, length() - to, nullptr, 0);
        else if (to > length()) replace(to, 0, nullptr, 0);
    }

    void seek(TagLib::offset_t offset, Position p = Beginning) override
    {
        int64_t to = offset + (p == Current ? position : p == End ? length() : 0);
        if (to >= 0) position = to;
    }

    bool readOnly() const override { return !in_memory && (!opened || file.read_only); }
    bool isOpen() const override { return in_memory || opened; }
    TagLib::offset_t tell() const override { return position; }
    TagLib::offset_t length() override { return pieces.empty() ? 0 : pieces.back().end(); }

    // ---- What the shim calls

    // Whether reading the file ever failed. TagLib takes that for the end of the file, so it mustn't save.
    bool read_failed = false;

    // A stretch of what was there at the last commit, `source`, that is at `start` now.
    struct Stretch {
        int64_t source;
        int64_t start;
        int64_t length;
    };

    // All of them, in order.
    std::vector<Stretch> kept() const
    {
        std::vector<Stretch> result;
        for (const Piece &p : pieces) {
            if (p.source < 0) continue;
            if (!result.empty() && result.back().source + result.back().length == p.source && result.back().start + result.back().length == p.start)
                result.back().length += p.length;
            else
                result.push_back({p.source, p.start, p.length});
        }
        return result;
    }

    int64_t old_length() const { return size; }
    int64_t read_old(int64_t at, char *to, int64_t count)
    {
        if (!in_memory) return read_file(at, to, count);
        memcpy(to, memory.data() + at, (size_t) count);
        return count;
    }
    int64_t read_new(int64_t at, char *to, int64_t count) { return read_logical(at, to, count); }

    // Forgets every change since the last commit.
    void rollback()
    {
        reset();
        position = 0;
        read_failed = false;
    }

    // False if the file isn't what it was at the last commit, or isn't at its path any more, or if an earlier commit damaged it.
    bool can_commit(std::string *why)
    {
        if (in_memory) return true;
        if (unusable) return explain(why, "an earlier save failed and couldn't be undone, so nothing was written; open the file again");
        RawFile::Stamp now;
        if (!file.stamp(&now)) return explain(why, file.error_text());
        if (!(now == stamp)) return explain(why, "the file has changed since it was opened, so nothing was written; open it again");
        if (!file.is_at(path)) return explain(why, "the file has been moved, deleted or replaced since it was opened, so nothing was written; open it again");
        return true;
    }

    // Puts the changes into the file, or says why that failed. See the top of this file.
    bool commit(std::string *why)
    {
        if (!can_commit(why)) return false;
        if (read_failed) return explain(why, "reading the file failed: " + read_error());
        int64_t new_size = length();
        if (pieces.empty() ? size == 0 : pieces.size() == 1 && pieces[0].source == 0 && new_size == size) return true;
        if (in_memory) {
            std::string result((size_t) new_size, '\0');
            read_logical(0, &result[0], new_size);
            memory.swap(result);
            size = new_size;
            reset();
            return true;
        }

        // What's about to be overwritten and isn't anywhere in the new contents: kept, to be able to undo.
        std::vector<std::pair<int64_t, std::string>> lost;
        int64_t at = 0;
        auto keep = [&](int64_t until) {
            if (until <= at) return true;
            std::string bytes((size_t) (until - at), '\0');
            if (file.read_at(at, &bytes[0], until - at) != until - at) return false;
            lost.emplace_back(at, std::move(bytes));
            return true;
        };
        for (const Piece &p : pieces) {
            if (p.source < 0) continue;
            if (!keep(p.source)) return explain(why, "reading the file failed: " + read_error());
            at = p.source + p.length;
        }
        if (!keep(size)) return explain(why, "reading the file failed: " + read_error());

        // Everything that needs memory comes before the first write, as running out of it later would leave half a save.
        std::vector<Move> moves;
        size_t steps = 0;
        for (const Piece &p : pieces)
            if (p.source >= 0 && p.source != p.start) steps += (size_t) ((p.length + CHUNK - 1) / CHUNK);
        moves.reserve(steps);

        // The room it grows by, before anything that's there is touched. Zeros, as a size alone needn't reserve any.
        std::string buffer((size_t) CHUNK, '\0');
        for (int64_t to = size; to < new_size; to += CHUNK) {
            if (file.write_at(to, buffer.data(), std::min<int64_t>(CHUNK, new_size - to))) continue;
            RawFile::Code code = file.error;
            bool back = set_size(size);
            file.error = code;
            unusable = !back;
            file.stamp(&stamp);
            return explain(why, file.error_text() + (back ? "; the file is as it was" : "; the file is as it was, with zeros after it"));
        }

        if (write_pieces(&moves, &buffer) && (new_size >= size || set_size(new_size)) && sync()) {
            size = new_size;
            file.stamp(&stamp);
            reset();
            return true;
        }
        RawFile::Code code = file.error;
        bool back = undo(moves, lost, &buffer);
        unusable = !back;
        file.error = code;
        file.stamp(&stamp);
        return explain(why, file.error_text() + (back ? "; the file is as it was" : "; and putting it back failed too, so THE FILE MAY BE DAMAGED"));
    }

private:
    static constexpr int64_t CHUNK = EDIT_STREAM_CHUNK;
    static constexpr int64_t BLOCK = 16 * 1024;

    // A stretch of the contents: from `source` in what was there at the last commit, or if that's -1, `data`.
    struct Piece {
        int64_t start = 0;
        int64_t length = 0;
        int64_t source = -1;
        std::string data;
        int64_t end() const { return start + length; }
    };

    struct Move {
        int64_t from;
        int64_t to;
        int64_t count;
    };

    RawFile::Path path;
    bool opened = false;
    bool in_memory = false;
    bool unusable = false;     // The file isn't what `pieces` takes it for.
    bool half_a_move = false;  // Part of a move was written, and what it was written over couldn't be put back.
    int64_t size = 0;     // At the last commit
    RawFile::Stamp stamp; // Of the file, at the last commit
    int64_t position = 0;
    std::vector<Piece> pieces;
    std::string block; // What's in the file from block_start on. TagLib reads in small steps, back and forth.
    int64_t block_start = -1;

    // A read that comes back short without an error: the file ended early.
    std::string read_error() const { return file.error ? file.error_text() : "it's shorter than when it was opened"; }

    static bool explain(std::string *why, const std::string &text)
    {
        *why = text;
        return false;
    }

    void reset()
    {
        pieces.clear();
        if (size > 0) {
            Piece p;
            p.length = size;
            p.source = 0;
            pieces.push_back(std::move(p));
        }
        block_start = -1;
    }

    // The piece that holds `at`, or pieces.size().
    size_t find(int64_t at) const
    {
        return (size_t) (std::upper_bound(pieces.begin(), pieces.end(), at, [](int64_t v, const Piece &p) { return v < p.end(); }) - pieces.begin());
    }

    // Makes a piece begin at `at`, and returns its index.
    size_t split(int64_t at)
    {
        size_t i = find(at);
        if (i == pieces.size() || pieces[i].start == at) return i;
        Piece right;
        int64_t left = at - pieces[i].start;
        right.start = at;
        right.length = pieces[i].length - left;
        if (pieces[i].source >= 0) {
            right.source = pieces[i].source + left;
        } else {
            right.data = pieces[i].data.substr((size_t) left);
            pieces[i].data.resize((size_t) left);
        }
        pieces[i].length = left;
        pieces.insert(pieces.begin() + (ptrdiff_t) i + 1, std::move(right));
        return i + 1;
    }

    // Puts `count` bytes where `old` are now. Past the end, zeros come between.
    void replace(int64_t at, int64_t old, const char *data, int64_t count)
    {
        if (at > length()) {
            std::string zeros((size_t) (at - length()), '\0');
            replace(length(), 0, zeros.data(), (int64_t) zeros.size());
        }
        if (old == 0 && count == 0) return;
        if (old == count) {
            size_t i = find(at);
            if (pieces[i].source < 0 && at + count <= pieces[i].end()) {
                memcpy(&pieces[i].data[(size_t) (at - pieces[i].start)], data, (size_t) count);
                return;
            }
        }
        size_t first = split(at);
        size_t last = split(at + old);
        pieces.erase(pieces.begin() + (ptrdiff_t) first, pieces.begin() + (ptrdiff_t) last);
        if (count > 0) {
            // Joined to new bytes before it, so that thousands of small writes in a row don't become as many pieces.
            if (first > 0 && pieces[first - 1].source < 0) {
                pieces[first - 1].data.append(data, (size_t) count);
                pieces[first - 1].length += count;
            } else {
                Piece p;
                p.start = at;
                p.length = count;
                p.data.assign(data, (size_t) count);
                pieces.insert(pieces.begin() + (ptrdiff_t) first, std::move(p));
                first++;
            }
        }
        if (old != count)
            for (size_t i = first; i < pieces.size(); i++) pieces[i].start += count - old;
    }

    int64_t read_logical(int64_t at, char *to, int64_t count)
    {
        int64_t done = 0;
        for (size_t i = find(at); i < pieces.size() && done < count; i++) {
            const Piece &p = pieces[i];
            int64_t skip = at + done - p.start;
            int64_t n = std::min(count - done, p.length - skip);
            if (p.source < 0) memcpy(to + done, p.data.data() + skip, (size_t) n);
            else if (in_memory) memcpy(to + done, memory.data() + p.source + skip, (size_t) n);
            else n = read_file(p.source + skip, to + done, n);
            if (n <= 0) break;
            done += n;
        }
        return done;
    }

    // From the file, or what's kept of it. Returns less than `count` only if reading failed.
    int64_t read_file(int64_t at, char *to, int64_t count)
    {
        int64_t done = 0;
        while (done < count) {
            int64_t n;
            if (count - done >= BLOCK) {
                n = file.read_at(at + done, to + done, count - done);
            } else {
                int64_t start = (at + done) / BLOCK * BLOCK;
                if (start != block_start) {
                    block.resize((size_t) BLOCK);
                    n = file.read_at(start, &block[0], BLOCK);
                    block.resize((size_t) std::max<int64_t>(n, 0));
                    block_start = n < 0 ? -1 : start;
                }
                int64_t skip = at + done - start;
                n = std::min<int64_t>(count - done, (int64_t) block.size() - skip);
                if (n > 0) memcpy(to + done, block.data() + skip, (size_t) n);
            }
            if (n <= 0) {
                read_failed = true;
                break;
            }
            done += n;
        }
        return done;
    }

    // Moves the stretches that were in the file, then writes the new ones between. Those going towards the end go
    // first, the last one first, and then those going towards the start, the first one first. So nothing is written
    // over before it has been moved: they keep their order, and don't overlap.
    bool write_pieces(std::vector<Move> *moves, std::string *buffer)
    {
        for (size_t i = pieces.size(); i-- > 0;) {
            const Piece &p = pieces[i];
            if (p.source < 0 || p.start <= p.source) continue;
            for (int64_t left = p.length; left > 0;) {
                int64_t n = std::min(left, CHUNK);
                left -= n;
                if (!move({p.source + left, p.start + left, n}, moves, buffer)) return false;
            }
        }
        for (const Piece &p : pieces) {
            if (p.source < 0 || p.start >= p.source) continue;
            for (int64_t done = 0; done < p.length;) {
                int64_t n = std::min(p.length - done, CHUNK);
                if (!move({p.source + done, p.start + done, n}, moves, buffer)) return false;
                done += n;
            }
        }
        for (const Piece &p : pieces)
            if (p.source < 0 && !file.write_at(p.start, p.data.data(), p.length)) return false;
        return true;
    }

    bool move(Move m, std::vector<Move> *moves, std::string *buffer)
    {
        if (file.read_at(m.from, &(*buffer)[0], m.count) != m.count) return false;
        if (file.write_at(m.to, buffer->data(), m.count)) {
            moves->push_back(m);
            return true;
        }
        // Part of it may have been written, over part of what was to be moved.
        RawFile::Code code = file.error;
        half_a_move = !file.write_at(m.from, buffer->data(), m.count);
        file.error = code;
        return false;
    }

    // Moves everything back, the last first, and puts back what was written over.
    bool undo(const std::vector<Move> &moves, const std::vector<std::pair<int64_t, std::string>> &lost, std::string *buffer)
    {
        bool ok = !half_a_move;
        for (size_t i = moves.size(); i-- > 0;) {
            const Move &m = moves[i];
            ok = file.read_at(m.to, &(*buffer)[0], m.count) == m.count && file.write_at(m.from, buffer->data(), m.count) && ok;
        }
        for (const auto &[at, bytes] : lost) ok = file.write_at(at, bytes.data(), (int64_t) bytes.size()) && ok;
        return set_size(size) && sync() && ok;
    }

    bool sync()
    {
#ifdef EDIT_STREAM_TEST
        if (syncs_until_failure >= 0 && syncs_until_failure-- == 0) return false;
#endif
        return file.sync();
    }

    bool set_size(int64_t to)
    {
#ifdef EDIT_STREAM_TEST
        if (sizes_fail) return false;
#endif
        return file.set_size(to);
    }
};

} // namespace
