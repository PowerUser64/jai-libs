// TagLib: reading and writing audio metadata. Titles, artists, any other tag through the property map, embedded
// pictures and audio properties, in ID3v1 and ID3v2 (MP3, WAV, AIFF), Vorbis comments (Ogg, FLAC, Opus, Speex), MP4,
// APE, RIFF INFO, ASF, Matroska and more, from files on disk or bytes in memory.
//
// ```jai
// // A WAV file: half a second of 8 kHz 8-bit mono, as a 44-byte header and 4000 samples.
// wav: [44 + 4000] u8;
// header :: u8.[0x52,0x49,0x46,0x46, 0xC4,0x0F,0,0, 0x57,0x41,0x56,0x45, 0x66,0x6D,0x74,0x20, 16,0,0,0, 1,0, 1,0,
//               0x40,0x1F,0,0, 0x40,0x1F,0,0, 1,0, 8,0, 0x64,0x61,0x74,0x61, 0xA0,0x0F,0,0];
// memcpy(wav.data, header.data, header.count);
//
// file, error := open_tag_memory(wav);
// defer close(*file);
// assert(error.kind == .NONE && file.format == .WAV);
// assert(set_title(*file, "Café").kind == .NONE);
// assert(set_property(*file, "ARTIST", "Ann", "Bo").kind == .NONE);
// assert(save(*file).kind == .NONE);
//
// t := tags(file);
// defer free_tags(*t);
// assert(t.title == "Café" && t.artist == "Ann / Bo");
// audio := audio_properties(file);
// assert(audio.length_ms == 500 && audio.sample_rate == 8000 && audio.channels == 1);
// ```
//
// Memory: TagLib allocates its own state with C++ `new`, not `context.allocator`, and [close] frees it. Everything this
// module returns is a copy from `context.allocator`, in one allocation per call, so `,, temp` works on any call.
//
// The raw C API, this binding's shim over TagLib's C++, stays out of plain imports. To reach it, write
// `C :: #import "taglib/c";`, which is the module this one uses, so `file.handle` passes straight to it.

#import "Basic";
#import "String";

#load "raw.jai";

// What went wrong, for callers who branch on it.
Taglib_Error_Kind :: enum u8 {
    NONE;
    NOT_OPEN; // A zero or closed [Taglib_File]
    NOT_FOUND; // No file at that path
    PERMISSION_DENIED; // The file is there, but this program may not read it
    UNSUPPORTED_FORMAT; // Not a format TagLib reads
    INVALID_FILE; // A format TagLib reads, but damaged or truncated
    READ_ONLY; // Saving a file this program may read but not write, or a Shorten file, which TagLib can't write
    REJECTED; // The format can't hold that property or picture, or all of the pictures, or something is too large for it
    NOT_AVAILABLE; // No such data here, such as audio properties for a file opened with `.NONE`
    IO; // Reading or writing failed otherwise, as on a full disk, or the path is a folder
    INVALID_ARGUMENT; // An empty key, a negative number, a string holding a zero byte
    OUT_OF_MEMORY;
    OTHER; // A C++ exception of another kind, caught inside the archive
}

// An error from this module. `kind` is what to branch on. `message` is in temporary storage. Errors never need freeing.
Taglib_Error :: struct {
    kind: Taglib_Error_Kind;
    message: string;
}

// The error as one line, in temporary storage: "no error", or "NOT_FOUND: taglib.open_tag_file: no such file: x.mp3".
//
// ```jai
// #import "String";
// assert(error_text(Taglib_Error.{}) == "no error");
// file, error := open_tag_file("there is no such file.mp3");
// defer close(*file);
// assert(error.kind == .NOT_FOUND);
// assert(begins_with(error_text(error), "NOT_FOUND: taglib.open_tag_file: "));
// ```
error_text :: (error: Taglib_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// The container or codec, from the file's contents. The name's extension counts only where they don't say.
Taglib_Format :: enum u8 {
    UNKNOWN;
    MPEG; // MP3, MP2 and AAC in ADTS, with ID3v2, ID3v1 and APE tags
    FLAC; // Vorbis comments, with ID3v2 or ID3v1 read too
    OGG_VORBIS;
    OGG_OPUS;
    OGG_SPEEX;
    OGG_FLAC;
    MP4; // M4A, M4B, MP4 and other ISO media files, with iTunes-style atoms
    ASF; // WMA
    APE; // Monkey's Audio
    MPC; // Musepack
    WAVPACK;
    TRUE_AUDIO;
    WAV; // RIFF INFO and ID3v2
    AIFF; // ID3v2
    DSF;
    DSDIFF;
    SHORTEN; // Read only
    MATROSKA; // MKA, MKV and WebM
}

// How carefully to read audio properties when opening. `.NONE` skips them, so [audio_properties] fails; `.FAST`
// guesses from headers where it can; `.ACCURATE` may scan the whole file, for variable bit rates without a header.
Taglib_Read_Style :: enum s32 {
    NONE :: 0;
    FAST :: 1;
    AVERAGE :: 2;
    ACCURATE :: 3;
}

// An open file: open one with [open_tag_file] or [open_tag_memory], read and change it with the procedures here, write
// the changes with [save], and [close] it. Changes stay in memory until [save]. The fields are for reading.
//
// A zero or closed file gives `.NOT_OPEN` errors rather than crashing. Don't share one between threads; separate
// files may be used on separate threads.
Taglib_File :: struct {
    handle: *C.taglib_shim_file;
    format: Taglib_Format;
    read_only: bool; // Opened for reading only, as the file can't be written: [save] will fail with `.READ_ONLY`
    in_memory: bool; // Opened with [open_tag_memory], so [save] changes the copy that [bytes] returns
}

// Opens a file by path, which is UTF-8 on every platform, Windows included. The contents decide the format, so a file with
// the wrong extension is opened as what it is, or not at all. The file is opened for writing too where that's allowed, and otherwise for
// reading only, which `file.read_only` says. Pair it with [close], which is safe even when this fails.
//
// Fails with `.NOT_FOUND`, `.PERMISSION_DENIED`, `.UNSUPPORTED_FORMAT`, `.INVALID_FILE` for a damaged file, or `.IO`.
//
// ```jai,no_run
// file, error := open_tag_file("song.mp3");
// defer close(*file);
// if error.kind == .NOT_FOUND print("no song.mp3 here\n");
// ```
open_tag_file :: (path: string, audio := Taglib_Read_Style.AVERAGE) -> Taglib_File, Taglib_Error {
    handle: *C.taglib_shim_file;
    code := C.taglib_shim_open_path(path.data, path.count, cast(s32) audio, *handle);
    if code return .{}, shim_error("open_tag_file", code);
    return wrap(handle, false), .{};
} @Opens

// Opens bytes in memory as a file, by its contents alone. TagLib works on a copy, so `data` may change or go away
// afterwards; [save] changes the copy, and [bytes] returns it. Pair it with [close], which is safe even when this fails.
//
// Fails with `.UNSUPPORTED_FORMAT` or, for a damaged file, `.INVALID_FILE`.
//
// ```jai
// file, error := open_tag_memory(cast([] u8) "plain text, which isn't audio");
// defer close(*file);
// assert(error.kind == .UNSUPPORTED_FORMAT);
// ```
open_tag_memory :: (data: [] u8, audio := Taglib_Read_Style.AVERAGE) -> Taglib_File, Taglib_Error {
    handle: *C.taglib_shim_file;
    code := C.taglib_shim_open_memory(data.data, data.count, cast(s32) audio, *handle);
    if code return .{}, shim_error("open_tag_memory", code);
    return wrap(handle, true), .{};
} @Opens

// Frees what a [Taglib_File] holds, and zeroes it, without saving. Safe twice, and on a zero or failed value.
close :: (file: *Taglib_File) {
    if file.handle C.taglib_shim_close(file.handle);
    file.* = .{};
}

// Writes the changes made since opening, or since the last save, to the file, or to the in-memory copy for one opened
// with [open_tag_memory]. Which tags get written depends on the format: an MP3 gets ID3v2.4, keeping any ID3v1 or APE
// tag already there in step; a WAV gets both RIFF INFO and ID3v2.
//
// Either it succeeds, or it fails and the file is as it was:
// - `.READ_ONLY`: the file could only be opened for reading.
// - `.REJECTED`: something has no room in this format, such as a picture over 16 MB in a FLAC. `message` says what.
// - `.INVALID_FILE`: a WAV or AIFF that tags can't be added to, as it doesn't say how long its audio is, or ends with
//   something that isn't a chunk.
// - `.IO`: there's no room on the disk, writing failed in another way, something else has changed or replaced the file
//   since it was opened, or TagLib would have broken it.
//
// The changes are still in `file` after a failure, so `save` can be called again, once there's room or with a shorter text.
// If the file has changed, it has to be opened again.
//
// Two things can still break a file: a crash or a power cut while it's being written, and a disk that fails and then won't
// take back what was there. `message` says "THE FILE MAY BE DAMAGED" then.
save :: (file: *Taglib_File) -> Taglib_Error {
    if !file.handle return not_open("save");
    return check("save", C.taglib_shim_save(file.handle));
}

// For a file opened with [open_tag_memory]: its bytes as they are now, with whatever [save] wrote, copied from
// `context.allocator`. Fails with `.NOT_AVAILABLE` for a file opened by path, where the file on disk has them.
bytes :: (file: Taglib_File) -> [] u8, Taglib_Error {
    if !file.handle return .{}, not_open("bytes");
    data: *u8;
    count: s64;
    code := C.taglib_shim_memory_data(file.handle, *data, *count);
    if code return .{}, shim_error("bytes", code);
    result := NewArray(count, u8, false);
    memcpy(result.data, data, count);
    return result, .{};
} @UseResult

// ---- The basic tag ------------------------------------------------------------------------------------------------

// The fields every format has, in whichever of the file's tags has them. Text is UTF-8, and "" when unset; numbers
// are 0 when unset. Release it with [free_tags].
Taglib_Tags :: struct {
    title: string;
    artist: string; // Several artists come joined, as "Ann / Bo", or in MP4 "Ann, Bo"; [property] gives them apart
    album: string;
    comment: string;
    genre: string;
    year: int;
    track: int;
    allocator: Allocator;
}

// Frees a [Taglib_Tags] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_tags :: (tags: *Taglib_Tags) {
    if !tags.allocator.proc return;
    push_allocator(tags.allocator);
    free(tags.title.data); // One allocation holds all five strings, starting with the title.
    tags.* = .{};
}

// Reads the basic tag. The strings come from `context.allocator`, in one allocation; release them with [free_tags].
//
// ```jai,no_run
// file := open_tag_file("song.mp3");
// defer close(*file);
// t := tags(file);
// defer free_tags(*t);
// print("% by %, track %\n", t.title, t.artist, t.track);
// ```
tags :: (file: Taglib_File) -> Taglib_Tags, Taglib_Error {
    if !file.handle return .{}, not_open("tags");
    texts: [5] string;
    total := 0;
    for 0..4 {
        data: *u8;
        count: s64;
        code := C.taglib_shim_tag_text(file.handle, cast(s32) it, *data, *count);
        if code return .{}, shim_error("tags", code);
        texts[it] = copy_string(to_string(data, count),, temp);
        total += count;
    }
    year, track: u32;
    code := C.taglib_shim_tag_number(file.handle, TAG_YEAR, *year);
    if !code code = C.taglib_shim_tag_number(file.handle, TAG_TRACK, *track);
    if code return .{}, shim_error("tags", code);

    t: Taglib_Tags;
    t.allocator = context.allocator;
    at := cast(*u8) alloc(max(total, 1)); // One block; the title starts it, so free_tags finds it
    take :: (s: string) -> string #expand {
        memcpy(at, s.data, s.count);
        result := string.{s.count, at};
        at += s.count;
        return result;
    }
    t.title = take(texts[0]);
    t.artist = take(texts[1]);
    t.album = take(texts[2]);
    t.comment = take(texts[3]);
    t.genre = take(texts[4]);
    t.year = year;
    t.track = track;
    return t, .{};
} @UseResult

// Sets the title in every tag the file has, or would be given by [save]. "" clears it.
set_title :: (file: *Taglib_File, text: string) -> Taglib_Error { return set_text(file, "set_title", 0, text); }
// Sets the artist. "" clears it. Use [set_property] with "ARTIST" for several.
set_artist :: (file: *Taglib_File, text: string) -> Taglib_Error { return set_text(file, "set_artist", 1, text); }
// Sets the album. "" clears it.
set_album :: (file: *Taglib_File, text: string) -> Taglib_Error { return set_text(file, "set_album", 2, text); }
// Sets the comment. "" clears it.
set_comment :: (file: *Taglib_File, text: string) -> Taglib_Error { return set_text(file, "set_comment", 3, text); }
// Sets the genre, as text: "Jazz", not ID3v1's number. "" clears it.
set_genre :: (file: *Taglib_File, text: string) -> Taglib_Error { return set_text(file, "set_genre", 4, text); }

// Sets the year, from 0, which clears it, to 4294967295.
set_year :: (file: *Taglib_File, year: int) -> Taglib_Error { return set_number(file, "set_year", TAG_YEAR, year); }
// Sets the track number, from 0, which clears it, to 4294967295.
set_track :: (file: *Taglib_File, track: int) -> Taglib_Error { return set_number(file, "set_track", TAG_TRACK, track); }

// Sets all seven fields of the basic tag at once from `tags`, as the `set_` procedures above would.
set_tags :: (file: *Taglib_File, tags: Taglib_Tags) -> Taglib_Error {
    error := set_title(file, tags.title);
    if !error.kind error = set_artist(file, tags.artist);
    if !error.kind error = set_album(file, tags.album);
    if !error.kind error = set_comment(file, tags.comment);
    if !error.kind error = set_genre(file, tags.genre);
    if !error.kind error = set_year(file, tags.year);
    if !error.kind error = set_track(file, tags.track);
    return error;
}

// ---- The property map ---------------------------------------------------------------------------------------------

// One entry of a property map: a key and its values. Keys are upper case, such as "TITLE", "ARTIST", "ALBUMARTIST",
// "TRACKNUMBER", "DATE", "COMPOSER", "LYRICS" or "MUSICBRAINZ_TRACKID"; TagLib maps them to each format's own frames
// and atoms. A key may have several values.
Taglib_Property :: struct {
    key: string;
    values: [] string;
}

// A file's property map, from [properties]. Loop over it with `for`, or index `entries`. Release it with
// [free_properties].
Taglib_Properties :: struct {
    entries: [] Taglib_Property;
    allocator: Allocator;
}

// `for map` gives each [Taglib_Property] in turn as `it`, with `it_index`; it lives as long as the map. This needs a
// plain `#import "taglib"`, or a `using` of it.
for_expansion :: (map: Taglib_Properties, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "taglib.properties: a property map goes forward, by value";
    for index: 0..map.entries.count - 1 {
        it := map.entries[index];
        it_index := index;
        #scope_bind(iterators)(it, it_index);
        #insert,scope(body_scope) body;
    }
}

// Frees a [Taglib_Properties] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_properties :: (map: *Taglib_Properties) {
    if !map.allocator.proc return;
    push_allocator(map.allocator);
    free(map.entries.data);
    map.* = .{};
}

// Reads every property the file has, from all its tags. It comes from `context.allocator` in one allocation; release
// it with [free_properties].
//
// ```jai,no_run
// file := open_tag_file("song.flac");
// defer close(*file);
// map := properties(file);
// defer free_properties(*map);
// for map print("%: %\n", it.key, it.values);
// ```
properties :: (file: Taglib_File) -> Taglib_Properties, Taglib_Error {
    if !file.handle return .{}, not_open("properties");
    raw: *C.taglib_shim_properties;
    code := C.taglib_shim_properties_read(file.handle, *raw);
    if code return .{}, shim_error("properties", code);
    defer C.taglib_shim_properties_free(raw);
    return copy_properties(raw), .{};
} @UseResult

// The values of one property, or none. Keys are case-insensitive. The strings and the array come from
// `context.allocator` in one allocation, so `array_free(values)` releases them all.
//
// ```jai,no_run
// file := open_tag_file("song.mp3");
// defer close(*file);
// artists := property(file, "ARTIST");
// defer array_free(artists);
// ```
property :: (file: Taglib_File, key: string) -> [] string, Taglib_Error {
    if !file.handle return .{}, not_open("property");
    map, error := properties(file,, temp);
    if error.kind return .{}, error;
    wanted := to_upper_copy(key,, temp);
    for map if it.key == wanted return copy_strings(it.values), .{};
    return .{}, .{};
} @UseResult

// Sets one property to `values`, replacing what it had and keeping the other keys. No values removes the key. Keys are
// case-insensitive. Fails with `.REJECTED` if the format has nowhere to keep that key, as with some keys in ID3v1 or
// RIFF INFO alone.
//
// ```jai,no_run
// file := open_tag_file("song.ogg");
// defer close(*file);
// set_property(*file, "ARTIST", "Ann", "Bo");
// composers := string.["Clara", "Dmitri"];
// set_property(*file, "COMPOSER", ..composers);
// save(*file);
// ```
set_property :: (file: *Taglib_File, key: string, values: ..string) -> Taglib_Error {
    if !file.handle return not_open("set_property");
    pointers := NewArray(values.count, *u8,, temp);
    lengths := NewArray(values.count, s64,, temp);
    for values {
        pointers[it_index] = it.data;
        lengths[it_index] = it.count;
    }
    return check("set_property", C.taglib_shim_set_property(file.handle, key.data, key.count, pointers.data, lengths.data, values.count));
}

// Removes one property. Keys are case-insensitive. Removing a key that isn't there is fine.
remove_property :: (file: *Taglib_File, key: string) -> Taglib_Error {
    if !file.handle return not_open("remove_property");
    return check("remove_property", C.taglib_shim_set_property(file.handle, key.data, key.count, null, null, 0));
}

// Replaces the whole property map with `entries`: keys not listed are removed. A key listed twice gets the values of
// both. Fails with `.REJECTED` and the keys in the message if the format couldn't keep some; the rest are set.
//
// ```jai,no_run
// file := open_tag_file("song.m4a");
// defer close(*file);
// set_properties(*file, .[.{"TITLE", .["Song"]}, .{"ARTIST", .["Ann", "Bo"]}]);
// save(*file);
// ```
set_properties :: (file: *Taglib_File, entries: [] Taglib_Property) -> Taglib_Error {
    if !file.handle return not_open("set_properties");
    map := C.taglib_shim_properties_new();
    if !map return .{.OUT_OF_MEMORY, "taglib.set_properties: out of memory"};
    defer C.taglib_shim_properties_free(map);
    for entry: entries {
        for entry.values {
            code := C.taglib_shim_properties_add(map, entry.key.data, entry.key.count, it.data, it.count);
            if code return shim_error("set_properties", code);
        }
    }
    rejected: *C.taglib_shim_properties;
    code := C.taglib_shim_properties_write(file.handle, map, *rejected);
    if rejected C.taglib_shim_properties_free(rejected);
    return check("set_properties", code);
}

// ---- Pictures -----------------------------------------------------------------------------------------------------

// What a picture shows: ID3v2's list, which FLAC, Ogg, MP4 and ASF share.
Taglib_Picture_Type :: enum s32 {
    OTHER :: 0;
    FILE_ICON :: 1; // 32 by 32 pixels, PNG
    OTHER_FILE_ICON :: 2;
    FRONT_COVER :: 3;
    BACK_COVER :: 4;
    LEAFLET_PAGE :: 5;
    MEDIA :: 6; // The label side of a CD, say
    LEAD_ARTIST :: 7;
    ARTIST :: 8;
    CONDUCTOR :: 9;
    BAND :: 10;
    COMPOSER :: 11;
    LYRICIST :: 12;
    RECORDING_LOCATION :: 13;
    DURING_RECORDING :: 14;
    DURING_PERFORMANCE :: 15;
    MOVIE_SCREEN_CAPTURE :: 16;
    COLORED_FISH :: 17;
    ILLUSTRATION :: 18;
    BAND_LOGO :: 19;
    PUBLISHER_LOGO :: 20;
}

// An embedded picture: the image file's bytes, as found, with its MIME type, such as "image/jpeg".
Taglib_Picture :: struct {
    data: [] u8;
    mime_type: string;
    description: string;
    picture_type := Taglib_Picture_Type.FRONT_COVER;
}

// Reads every embedded picture. The array and everything in it come from `context.allocator` in one allocation, so
// `array_free(pictures)` releases it all.
//
// ```jai,no_run
// #import "File";
// file := open_tag_file("song.mp3");
// defer close(*file);
// found := pictures(file);
// defer array_free(found);
// for found if it.picture_type == .FRONT_COVER write_entire_file("cover.jpg", it.data.data, it.data.count);
// ```
pictures :: (file: Taglib_File) -> [] Taglib_Picture, Taglib_Error {
    if !file.handle return .{}, not_open("pictures");
    raw: *C.taglib_shim_pictures;
    code := C.taglib_shim_pictures_read(file.handle, *raw);
    if code return .{}, shim_error("pictures", code);
    defer C.taglib_shim_pictures_free(raw);

    count := C.taglib_shim_pictures_count(raw);
    views := NewArray(count, Taglib_Picture,, temp);
    total := count * size_of(Taglib_Picture);
    for *views {
        data, mime, description: *u8;
        data_count, mime_count, description_count: s64;
        type: s32;
        C.taglib_shim_pictures_get(raw, it_index, *data, *data_count, *mime, *mime_count, *description, *description_count, *type);
        it.data = .{data_count, data};
        it.mime_type = to_string(mime, mime_count);
        it.description = to_string(description, description_count);
        it.picture_type = cast(Taglib_Picture_Type) type;
        total += data_count + mime_count + description_count;
    }
    if !count return .{}, .{};
    block := cast(*u8) alloc(total);
    result: [] Taglib_Picture;
    result.data = cast(*Taglib_Picture) block;
    result.count = count;
    at := block + count * size_of(Taglib_Picture);
    for views {
        p := *result[it_index];
        p.* = it;
        memcpy(at, it.data.data, it.data.count);
        p.data.data = at;
        at += it.data.count;
        memcpy(at, it.mime_type.data, it.mime_type.count);
        p.mime_type.data = at;
        at += it.mime_type.count;
        memcpy(at, it.description.data, it.description.count);
        p.description.data = at;
        at += it.description.count;
    }
    return result, .{};
} @UseResult

// Replaces all of the file's pictures with `pictures`. An empty list removes them all. MP4 keeps only the images, without
// their types and descriptions, and APE tags (Monkey's Audio, Musepack and WavPack) have no MIME types. Fails with
// `.REJECTED` for a format that has nowhere to keep pictures, or can't keep all of these: an APE tag has room for one of
// each type, and keeps that one.
set_pictures :: (file: *Taglib_File, pictures: [] Taglib_Picture) -> Taglib_Error {
    if !file.handle return not_open("set_pictures");
    list := C.taglib_shim_pictures_new();
    if !list return .{.OUT_OF_MEMORY, "taglib.set_pictures: out of memory"};
    defer C.taglib_shim_pictures_free(list);
    for pictures {
        code := C.taglib_shim_pictures_add(list, it.data.data, it.data.count, it.mime_type.data, it.mime_type.count,
                                           it.description.data, it.description.count, cast(s32) it.picture_type);
        if code return shim_error("set_pictures", code);
    }
    return check("set_pictures", C.taglib_shim_pictures_write(file.handle, list));
}

// Adds a picture after those already there.
//
// ```jai,no_run
// #import "File";
// file := open_tag_file("song.flac");
// defer close(*file);
// jpeg := read_entire_file("cover.jpg");
// add_picture(*file, .{data = cast([] u8) jpeg, mime_type = "image/jpeg", picture_type = .FRONT_COVER});
// save(*file);
// ```
add_picture :: (file: *Taglib_File, picture: Taglib_Picture) -> Taglib_Error {
    if !file.handle return not_open("add_picture");
    existing, error := pictures(file,, temp);
    if error.kind return error;
    all := NewArray(existing.count + 1, Taglib_Picture,, temp);
    memcpy(all.data, existing.data, existing.count * size_of(Taglib_Picture));
    all[existing.count] = picture;
    return set_pictures(file, all);
}

// Removes every picture.
remove_pictures :: (file: *Taglib_File) -> Taglib_Error {
    if !file.handle return not_open("remove_pictures");
    return set_pictures(file, .[]);
}

// Removes the pictures of one type, such as `.FRONT_COVER`, and keeps the others.
remove_pictures :: (file: *Taglib_File, picture_type: Taglib_Picture_Type) -> Taglib_Error {
    if !file.handle return not_open("remove_pictures");
    existing, error := pictures(file,, temp);
    if error.kind return error;
    kept: [..] Taglib_Picture;
    kept.allocator = temp;
    for existing if it.picture_type != picture_type array_add(*kept, it);
    return set_pictures(file, kept);
}

// ---- Audio properties ---------------------------------------------------------------------------------------------

// What TagLib read about the audio itself. Nothing in it needs freeing.
Taglib_Audio_Properties :: struct {
    length_ms: int;
    bitrate_kbps: int; // Average, for variable bit rates
    sample_rate: int; // Hz
    channels: int;
    bits_per_sample: int; // For FLAC, WAV, AIFF, MP4 (ALAC), APE, WavPack and TrueAudio; 0 elsewhere
}

// Reads the audio properties, which TagLib reads when the file is opened, as carefully as its `audio` argument said.
// Fails with `.NOT_AVAILABLE` for a file opened with `.NONE`.
//
// ```jai,no_run
// file := open_tag_file("song.flac");
// defer close(*file);
// audio := audio_properties(file);
// print("% s at % Hz\n", audio.length_ms / 1000.0, audio.sample_rate);
// ```
audio_properties :: (file: Taglib_File) -> Taglib_Audio_Properties, Taglib_Error {
    if !file.handle return .{}, not_open("audio_properties");
    length_ms, bitrate, sample_rate, channels, bits: s32;
    code := C.taglib_shim_audio_properties(file.handle, *length_ms, *bitrate, *sample_rate, *channels, *bits);
    if code return .{}, shim_error("audio_properties", code);
    return .{length_ms, bitrate, sample_rate, channels, bits}, .{};
} @UseResult

// The version of TagLib inside, such as "2.3.2", in temporary storage.
taglib_version :: () -> string {
    major, minor, patch: s32;
    C.taglib_shim_version(*major, *minor, *patch);
    return tprint("%.%.%", major, minor, patch);
} @UseResult

#scope_file

TAG_YEAR :: 0;
TAG_TRACK :: 1;

wrap :: (handle: *C.taglib_shim_file, in_memory: bool) -> Taglib_File {
    f: Taglib_File;
    f.handle = handle;
    f.format = cast(Taglib_Format) C.taglib_shim_format(handle);
    f.read_only = C.taglib_shim_read_only(handle) != 0;
    f.in_memory = in_memory;
    return f;
}

not_open :: (procedure: string) -> Taglib_Error {
    return .{.NOT_OPEN, tprint("taglib.%: this Taglib_File isn't open; get one from open_tag_file or open_tag_memory", procedure)};
}

// The shim's codes, by number, as kinds.
KINDS :: Taglib_Error_Kind.[
    .NONE, .NOT_FOUND, .PERMISSION_DENIED, .UNSUPPORTED_FORMAT, .INVALID_FILE, .READ_ONLY, .REJECTED, .IO,
    .INVALID_ARGUMENT, .OUT_OF_MEMORY, .NOT_AVAILABLE, .OTHER,
];

shim_error :: (procedure: string, code: s32) -> Taglib_Error {
    length: s64;
    text := C.taglib_shim_last_message(*length);
    kind := ifx code >= 0 && code < KINDS.count then KINDS[code] else .OTHER;
    return .{kind, tprint("taglib.%: %", procedure, to_string(text, length))};
}

check :: (procedure: string, code: s32) -> Taglib_Error {
    if !code return .{};
    return shim_error(procedure, code);
}

set_text :: (file: *Taglib_File, procedure: string, field: s32, text: string) -> Taglib_Error {
    if !file.handle return not_open(procedure);
    return check(procedure, C.taglib_shim_set_tag_text(file.handle, field, text.data, text.count));
}

set_number :: (file: *Taglib_File, procedure: string, field: s32, value: int) -> Taglib_Error {
    if !file.handle return not_open(procedure);
    if value < 0 || value > 0xffff_ffff return .{.INVALID_ARGUMENT, tprint("taglib.%: % is out of range, 0 to 4294967295", procedure, value)};
    return check(procedure, C.taglib_shim_set_tag_number(file.handle, field, cast(u32) value));
}

// The strings and the array holding them, in one allocation from `context.allocator`.
copy_strings :: (strings: [] string) -> [] string {
    if !strings.count return .{};
    total := strings.count * size_of(string);
    for strings total += it.count;
    block := cast(*u8) alloc(total);
    result: [] string;
    result.data = cast(*string) block;
    result.count = strings.count;
    at := block + strings.count * size_of(string);
    for strings {
        memcpy(at, it.data, it.count);
        result[it_index] = .{it.count, at};
        at += it.count;
    }
    return result;
}

// A copy of the shim's map in one allocation from `context.allocator`: the entries, then every value's string header,
// then the text.
copy_properties :: (raw: *C.taglib_shim_properties) -> Taglib_Properties {
    result: Taglib_Properties;
    result.allocator = context.allocator;
    count := C.taglib_shim_properties_count(raw);
    if !count return result;
    values := 0;
    text := 0;
    for i: 0..count - 1 {
        length: s64;
        C.taglib_shim_properties_key(raw, i, *length);
        text += length;
        n := C.taglib_shim_properties_value_count(raw, i);
        values += n;
        for j: 0..n - 1 {
            C.taglib_shim_properties_value(raw, i, j, *length);
            text += length;
        }
    }
    block := cast(*u8) alloc(count * size_of(Taglib_Property) + values * size_of(string) + text);
    result.entries.data = cast(*Taglib_Property) block;
    result.entries.count = count;
    headers := cast(*string) (block + count * size_of(Taglib_Property));
    at := block + count * size_of(Taglib_Property) + values * size_of(string);
    put :: (data: *u8, length: s64) -> string #expand {
        memcpy(at, data, length);
        s := string.{length, at};
        at += length;
        return s;
    }
    for i: 0..count - 1 {
        e := *result.entries[i];
        length: s64;
        key := C.taglib_shim_properties_key(raw, i, *length);
        e.key = put(key, length);
        n := C.taglib_shim_properties_value_count(raw, i);
        e.values = .{n, headers};
        for j: 0..n - 1 {
            value := C.taglib_shim_properties_value(raw, i, j, *length);
            headers[j] = put(value, length);
        }
        headers += n;
    }
    return result;
}
