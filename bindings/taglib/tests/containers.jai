// Readers for the formats that formats.jai tests, written from their specifications and without TagLib. Each takes a
// whole file apart into its audio and its tags, and checks on the way what another program would stumble over: sizes,
// checksums, page numbers, and the places in the file that the file itself gives.
//
//   Ogg            RFC 3533, with the comments of Vorbis I, RFC 7845 (Opus), RFC 9639 (FLAC) and the Speex manual
//   MP4            ISO/IEC 14496-12, with iTunes' ilst
//   ASF            Microsoft's Advanced Systems Format specification, 01.20.03
//   APEv2          wiki.hydrogenaud.io's APEv2 specification, at the end of Monkey's Audio, Musepack and WavPack files
//   AIFF, TrueAudio, DSF, DSDIFF   an ID3v2 tag, each in its own place
//   Matroska       RFC 9559

// The names in `texts` are those of TagLib's property map, whatever the format calls them.
Contents :: struct {
    audio: [..] u8; // Everything that's played, and what's needed to play it, without the places that may change
    texts: [..] Named_Text;
    pictures: [..] [] u8;
}

Named_Text :: struct {
    name: string;
    value: string;
}

texts_named :: (c: Contents, name: string) -> [] string {
    values: [..] string;
    for c.texts if it.name == name array_add(*values, it.value);
    return values;
}

read_contents :: (t: *Test, format: Taglib_Format, b: [] u8) -> Contents, ok: bool {
    c: Contents;
    ok := false;
    if format == {
        case .OGG_VORBIS; ok = read_ogg(t, b, 3, 7, *c);
        case .OGG_OPUS; ok = read_ogg(t, b, 2, 8, *c);
        case .OGG_SPEEX; ok = read_ogg(t, b, 2, 0, *c);
        case .OGG_FLAC; ok = read_ogg(t, b, 0, 4, *c);
        case .MP4; ok = read_mp4(t, b, *c);
        case .ASF; ok = read_asf(t, b, *c);
        case .APE; #through;
        case .MPC; #through;
        case .WAVPACK; ok = read_ape_tagged(t, b, *c);
        case .TRUE_AUDIO; ok = read_true_audio(t, b, *c);
        case .AIFF; ok = read_aiff(t, b, *c);
        case .DSF; ok = read_dsf(t, b, *c);
        case .DSDIFF; ok = read_dsdiff(t, b, *c);
        case .MATROSKA; ok = read_matroska(t, b, *c);
        case; expect(false, tprint("no reader for %", format));
    }
    return c, ok;
}

add_text :: (c: *Contents, name: string, value: string) {
    if name array_add(*c.texts, .{name, value});
}

get_le64 :: (b: [] u8, at: int) -> int { return get_le32(b, at) | (get_le32(b, at + 4) << 32); }
get_be64 :: (b: [] u8, at: int) -> int { return (get_be32(b, at) << 32) | get_be32(b, at + 4); }

from_base64 :: (text: string) -> [] u8 {
    out: [..] u8;
    bits, count := 0;
    for text {
        value := -1;
        if it >= #char "A" && it <= #char "Z" value = cast(int) it - #char "A";
        else if it >= #char "a" && it <= #char "z" value = cast(int) it - #char "a" + 26;
        else if it >= #char "0" && it <= #char "9" value = cast(int) it - #char "0" + 52;
        else if it == #char "+" value = 62;
        else if it == #char "/" value = 63;
        if value < 0 continue; // A line's end, or padding
        bits = ((bits << 6) | value) & 0xFFFFFF;
        count += 6;
        if count >= 8 {
            count -= 8;
            put_u8(*out, (bits >> count) & 0xFF);
        }
    }
    return out;
}

// The names of `pairs`, which holds a format's name and then TagLib's, one after the other.
our_name :: (pairs: [] string, name: string) -> string {
    i := 0;
    while i < pairs.count {
        if pairs[i] == name return pairs[i + 1];
        i += 2;
    }
    return "";
}

// ---- Ogg ------------------------------------------------------------------------------------------------------------

ogg_crc :: (page: [] u8) -> int {
    crc := 0;
    for page {
        byte := cast(int) it;
        if it_index >= 22 && it_index < 26 byte = 0; // The checksum itself
        crc ^= byte << 24;
        for 1..8 {
            crc <<= 1;
            if crc & 0x1_0000_0000 crc ^= 0x1_04C1_1DB7;
        }
    }
    return crc;
}

// `headers` packets come before the audio, the second of them being the comments after `prefix` bytes. FLAC has as many
// as it says in the packets themselves.
read_ogg :: (t: *Test, b: [] u8, headers: int, prefix: int, c: *Contents) -> bool {
    packets: [..] [] u8;
    packet: [..] u8;
    granules: [..] int; // Of every page, with how many packets had ended by its end
    at, page := 0;
    while at < b.count {
        if !expect(at + 27 <= b.count && text_at(b, at, 4) == "OggS" && b[at + 4] == 0, tprint("no Ogg page at %", at)) return false;
        segments := cast(int) b[at + 26];
        size := 27 + segments;
        for 0..segments - 1 size += b[at + 27 + it];
        if !expect(at + size <= b.count, "an Ogg page runs past the file") return false;
        if !expect_equal(ogg_crc(view(b, at, size)), get_le32(b, at + 22), tprint("checksum of page %", page)) return false;
        if !expect_equal(get_le32(b, at + 18), page, "page number") return false;
        expect_equal(b[at + 5] & 1 != 0, packet.count > 0, tprint("page % goes on with a packet", page));
        expect_equal(b[at + 5] & 2 != 0, page == 0, "first page");
        expect_equal(b[at + 5] & 4 != 0, at + size == b.count, "last page");
        data := at + 27 + segments;
        for 0..segments - 1 {
            n := cast(int) b[at + 27 + it];
            put_bytes(*packet, view(b, data, n));
            data += n;
            if n < 255 {
                array_add(*packets, packet);
                next: [..] u8;
                packet = next;
            }
        }
        array_add(*granules, packets.count, get_le64(b, at + 6));
        at += size;
        page += 1;
    }
    if !expect(packet.count == 0 && packets.count > 2, "Ogg packets") return false;

    comments := view(packets[1], prefix, packets[1].count - prefix);
    first_audio := headers;
    put_bytes(*c.audio, packets[0]);
    if headers == 0 {
        // FLAC: the metadata blocks, one to a packet. The last one has its top bit set.
        first_audio = 1;
        while true {
            if !expect(first_audio < packets.count, "FLAC metadata doesn't end") return false;
            block := packets[first_audio];
            first_audio += 1;
            if block[0] & 0x7F == 4 comments = view(block, prefix, block.count - prefix);
            if block[0] & 0x80 break;
        }
    } else {
        for 2..headers - 1 put_bytes(*c.audio, packets[it]);
    }
    for first_audio..packets.count - 1 {
        put_le32(*c.audio, packets[it].count);
        put_bytes(*c.audio, packets[it]);
    }
    i := 0;
    while i < granules.count {
        if granules[i] > first_audio put_le32(*c.audio, granules[i + 1]);
        i += 2;
    }

    _, list := read_vorbis_comment(t, comments);
    for list {
        found, name, value := split_from_left(it, #char "=");
        if !expect(found, tprint("comment without a name: %", it)) return false;
        name = to_upper_copy(name);
        if name == "METADATA_BLOCK_PICTURE" {
            p := from_base64(value);
            size_at := 8 + get_be32(p, 4);
            size_at += 4 + get_be32(p, size_at) + 16;
            size := get_be32(p, size_at);
            if !expect_equal(size_at + 4 + size, p.count, "picture size") return false;
            array_add(*c.pictures, view(p, size_at + 4, size));
        } else {
            add_text(c, name, value);
        }
    }
    return true;
}

// ---- MP4 ------------------------------------------------------------------------------------------------------------

Chunk :: struct {
    id: string;
    data: [] u8;
    at: int; // Where `data` starts in the file
}

read_boxes :: (t: *Test, b: [] u8, from: int, to: int) -> [..] Chunk, ok: bool {
    list: [..] Chunk;
    at := from;
    while at < to {
        if !expect(at + 8 <= to, "half a box") return list, false;
        size := get_be32(b, at);
        if !expect(size >= 8 && at + size <= to, tprint("box % of % bytes doesn't fit", text_at(b, at + 4, 4), size)) return list, false;
        array_add(*list, .{text_at(b, at + 4, 4), view(b, at + 8, size - 8), at + 8});
        at += size;
    }
    return list, true;
}

// The box at the end of a path of box names, or one without data.
find_box :: (t: *Test, b: [] u8, path: [] string) -> Chunk {
    here := Chunk.{"", b, 0};
    for name: path {
        // "meta" has 4 bytes before its boxes.
        skip := ifx here.id == "meta" then 4 else 0;
        list, ok := read_boxes(t, b, here.at + skip, here.at + here.data.count);
        if !ok return .{};
        found := false;
        for box: list if box.id == name { here = box; found = true; break; }
        if !found return .{};
    }
    return here;
}

MP4_NAMES :: string.["\xA9nam", "TITLE", "\xA9ART", "ARTIST", "\xA9alb", "ALBUM", "\xA9gen", "GENRE", "\xA9wrt", "COMPOSER", "\xA9day", "DATE"];

read_mp4 :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    top, ok := read_boxes(t, b, 0, b.count);
    if !ok return false;

    // The samples, through the tables that say where they are.
    sizes := find_box(t, b, .["moov", "trak", "mdia", "minf", "stbl", "stsz"]).data;
    places := find_box(t, b, .["moov", "trak", "mdia", "minf", "stbl", "stco"]).data;
    runs := find_box(t, b, .["moov", "trak", "mdia", "minf", "stbl", "stsc"]).data;
    put_bytes(*c.audio, find_box(t, b, .["moov", "trak", "mdia", "minf", "stbl", "stsd"]).data);
    if !expect(sizes.count >= 12 && places.count >= 8 && runs.count >= 8, "no sample tables") return false;
    sample := 0;
    for chunk: 0..get_be32(places, 4) - 1 {
        in_chunk := 0;
        for 0..get_be32(runs, 4) - 1 if get_be32(runs, 8 + it * 12) <= chunk + 1 in_chunk = get_be32(runs, 12 + it * 12);
        at := get_be32(places, 8 + chunk * 4);
        for 1..in_chunk {
            size := get_be32(sizes, 4);
            if !size size = get_be32(sizes, 12 + sample * 4);
            if !expect(at + size <= b.count, "a sample is past the end") return false;
            put_bytes(*c.audio, view(b, at, size));
            at += size;
            sample += 1;
        }
    }
    expect_equal(sample, get_be32(sizes, 8), "samples");

    // And those in fragments.
    for moof: top {
        if moof.id == "mfra" && !check_fragment_index(t, b, moof) return false;
        if moof.id != "moof" continue;
        parts := read_boxes(t, b, moof.at, moof.at + moof.data.count);
        for traf: parts if traf.id == "traf" {
            base := moof.at - 8;
            default_size := 0;
            for box: read_boxes(t, b, traf.at, traf.at + traf.data.count) {
                flags := get_be32(box.data, 0) & 0xFFFFFF;
                if box.id == "tfhd" {
                    at := 8;
                    if flags & 1 { base = get_be64(box.data, at); at += 8; }
                    if flags & 2 at += 4;
                    if flags & 8 at += 4;
                    if flags & 16 default_size = get_be32(box.data, at);
                } else if box.id == "trun" {
                    at := 8;
                    place := base;
                    if flags & 1 { place += get_be32(box.data, at); at += 4; }
                    if flags & 4 at += 4;
                    for 1..get_be32(box.data, 4) {
                        size := default_size;
                        if flags & 0x100 at += 4;
                        if flags & 0x200 { size = get_be32(box.data, at); at += 4; }
                        if flags & 0x400 at += 4;
                        if flags & 0x800 at += 4;
                        if !expect(place + size <= b.count, "a fragment's sample is past the end") return false;
                        put_bytes(*c.audio, view(b, place, size));
                        place += size;
                    }
                }
            }
        }
    }

    ilst := find_box(t, b, .["moov", "udta", "meta", "ilst"]);
    items := read_boxes(t, b, ilst.at, ilst.at + ilst.data.count);
    for item: items {
        values := read_boxes(t, b, item.at, item.at + item.data.count);
        for values if it.id == "data" {
            value := view(it.data, 8, it.data.count - 8);
            if item.id == "covr" array_add(*c.pictures, value);
            else if item.id == "trkn" add_text(c, "TRACKNUMBER", tprint("%", get_be16(value, 2)));
            else add_text(c, our_name(MP4_NAMES, item.id), cast(string) value);
        }
    }
    return true;
}

// The index at the end of a fragmented file: each of its places must be a "moof".
check_fragment_index :: (t: *Test, b: [] u8, mfra: Chunk) -> bool {
    for read_boxes(t, b, mfra.at, mfra.at + mfra.data.count) if it.id == "tfra" {
        d := it.data;
        wide := ifx d[0] == 1 then 8 else 4;
        sizes := get_be32(d, 8);
        entry := 2 * wide + ((sizes >> 4) & 3) + ((sizes >> 2) & 3) + (sizes & 3) + 3;
        for i: 0..get_be32(d, 12) - 1 {
            at := 16 + i * entry + wide;
            place := ifx wide == 8 then get_be64(d, at) else get_be32(d, at);
            if !expect(place + 8 <= b.count && text_at(b, place + 4, 4) == "moof", tprint("the index says % for fragment %, which isn't one", place, i)) return false;
        }
    }
    return true;
}

// ---- ASF ------------------------------------------------------------------------------------------------------------

ASF_HEADER :: u8.[0x30, 0x26, 0xB2, 0x75];
ASF_DATA :: u8.[0x36, 0x26, 0xB2, 0x75];
ASF_DESCRIPTION :: u8.[0x33, 0x26, 0xB2, 0x75];
ASF_EXTENDED :: u8.[0x40, 0xA4, 0xD0, 0xD2];
ASF_EXTENSION :: u8.[0xB5, 0x03, 0xBF, 0x5F];
ASF_LIBRARY :: u8.[0x94, 0x1C, 0x23, 0x44]; // Where a name's second value goes, and what's over 64 KB
ASF_STREAM :: u8.[0x91, 0x07, 0xDC, 0xB7];
ASF_NAMES :: string.["WM/AlbumTitle", "ALBUM", "WM/Genre", "GENRE", "WM/Composer", "COMPOSER", "WM/Year", "DATE", "WM/TrackNumber", "TRACKNUMBER", "Author", "ARTIST"];

asf_text :: (data: [] u8) -> string {
    end := data.count;
    while end >= 2 && data[end - 1] == 0 && data[end - 2] == 0 end -= 2;
    return utf16_to_utf8(view(data, 0, end), false);
}

add_asf_attribute :: (t: *Test, c: *Contents, name: string, type: int, value: [] u8) -> bool {
    if name == "WM/Picture" {
        size := get_le32(value, 1);
        if !expect(size < value.count, "picture size") return false;
        array_add(*c.pictures, view(value, value.count - size, size));
    } else if type == 0 {
        add_text(c, our_name(ASF_NAMES, name), asf_text(value));
    }
    return true;
}

read_asf :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    is :: (data: [] u8, at: int, id: [] u8) -> bool { return memcmp(data.data + at, id.data, 4) == 0; }
    if !expect(b.count > 30 && is(b, 0, ASF_HEADER), "no ASF header") return false;
    header_size := get_le64(b, 16);
    if !expect(header_size + 24 <= b.count && is(b, header_size, ASF_DATA), "the data doesn't come after the header") return false;
    put_bytes(*c.audio, view(b, header_size, b.count - header_size));
    at := 30;
    objects := 0;
    while at < header_size {
        size := get_le64(b, at + 16);
        if !expect(size >= 24 && at + size <= header_size, "an ASF object doesn't fit") return false;
        d := view(b, at + 24, size - 24);
        if is(b, at, ASF_STREAM) put_bytes(*c.audio, d);
        if is(b, at, ASF_DESCRIPTION) {
            title, author := get_le16(d, 0), get_le16(d, 2);
            if title > 2 add_text(c, "TITLE", asf_text(view(d, 10, title)));
            if author > 2 add_text(c, "ARTIST", asf_text(view(d, 10 + title, author)));
        }
        if is(b, at, ASF_EXTENDED) {
            p := 2;
            for 1..get_le16(d, 0) {
                name_size := get_le16(d, p);
                name := asf_text(view(d, p + 2, name_size));
                p += 2 + name_size;
                type, value_size := get_le16(d, p), get_le16(d, p + 2);
                value := view(d, p + 4, value_size);
                p += 4 + value_size;
                if !add_asf_attribute(t, c, name, type, value) return false;
            }
            if !expect_equal(p, d.count, "extended content description size") return false;
        }
        if is(b, at, ASF_EXTENSION) {
            if !expect_equal(get_le32(d, 18), d.count - 22, "header extension size") return false;
            inner := 22;
            while inner < d.count {
                inner_size := get_le64(d, inner + 16);
                if !expect(inner_size >= 24 && inner + inner_size <= d.count, "an object in the header extension doesn't fit") return false;
                if is(d, inner, ASF_LIBRARY) {
                    p := inner + 26;
                    for 1..get_le16(d, inner + 24) {
                        name_size, type, value_size := get_le16(d, p + 4), get_le16(d, p + 6), get_le32(d, p + 8);
                        if !expect(p + 12 + name_size + value_size <= inner + inner_size, "a metadata record doesn't fit") return false;
                        name := asf_text(view(d, p + 12, name_size));
                        if !add_asf_attribute(t, c, name, type, view(d, p + 12 + name_size, value_size)) return false;
                        p += 12 + name_size + value_size;
                    }
                }
                inner += inner_size;
            }
        }
        at += size;
        objects += 1;
    }
    expect_equal(at, header_size, "ASF header size");
    expect_equal(objects, get_le32(b, 24), "ASF header's objects");
    return true;
}

// ---- APEv2 ----------------------------------------------------------------------------------------------------------

APE_NAMES :: string.["TITLE", "TITLE", "ARTIST", "ARTIST", "ALBUM", "ALBUM", "GENRE", "GENRE", "COMPOSER", "COMPOSER", "YEAR", "DATE", "TRACK", "TRACKNUMBER"];

read_ape_tagged :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    end := b.count;
    if end >= 128 && text_at(b, end - 128, 3) == "TAG" end -= 128; // ID3v1
    if end < 32 || text_at(b, end - 32, 8) != "APETAGEX" {
        put_bytes(*c.audio, view(b, 0, end));
        return true;
    }
    footer := end - 32;
    expect_equal(get_le32(b, footer + 8), 2000, "APE tag version");
    size, count := get_le32(b, footer + 12), get_le32(b, footer + 16);
    at := end - size;
    start := at;
    if get_le32(b, footer + 20) & 0x8000_0000 {
        start -= 32;
        if !expect(start >= 0 && text_at(b, start, 8) == "APETAGEX", "no APE header") return false;
        expect_equal(view(b, start + 8, 12), view(b, footer + 8, 12), "APE header and footer");
    }
    if !expect(start >= 0, "APE tag size") return false;
    put_bytes(*c.audio, view(b, 0, start));
    for 1..count {
        value_size, flags := get_le32(b, at), get_le32(b, at + 4);
        key, _, found := split_terminated(view(b, at + 8, footer - at - 8), 1);
        if !expect(found && at + 9 + key.count + value_size <= footer, "an APE item doesn't fit") return false;
        value := view(b, at + 9 + key.count, value_size);
        at += 9 + key.count + value_size;
        if (flags >> 1) & 3 == 1 {
            _, picture := split_terminated(value, 1); // The description comes first.
            array_add(*c.pictures, picture);
            continue;
        }
        while true {
            part, rest, more := split_terminated(value, 1);
            add_text(c, our_name(APE_NAMES, to_upper_copy(cast(string) key)), cast(string) part);
            if !more break;
            value = rest;
        }
    }
    return expect_equal(at, footer, "APE tag size");
}

// ---- Formats with an ID3v2 tag --------------------------------------------------------------------------------------

ID3_NAMES :: string.["TIT2", "TITLE", "TPE1", "ARTIST", "TALB", "ALBUM", "TCON", "GENRE", "TCOM", "COMPOSER", "TDRC", "DATE", "TRCK", "TRACKNUMBER"];

// Returns where the tag ends in `b`.
add_id3 :: (t: *Test, b: [] u8, c: *Contents) -> end: int, ok: bool {
    frames, end, ok := read_id3v24(t, b);
    if !ok return 0, false;
    for frames {
        if it.id == "APIC" {
            rest := view(it.body, 1, it.body.count - 1);
            _, after_mime, has_mime := split_terminated(rest, 1);
            if !expect(has_mime, "APIC") return 0, false;
            width := ifx it.body[0] == 1 || it.body[0] == 2 then 2 else 1;
            _, picture := split_terminated(view(after_mime, 1, after_mime.count - 1), width);
            array_add(*c.pictures, picture);
            continue;
        }
        name := our_name(ID3_NAMES, it.id);
        if !name continue;
        _, values := text_frame_values(it);
        for value: values add_text(c, name, value);
    }
    return end, true;
}

read_true_audio :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    start, end := 0, b.count;
    if text_at(b, 0, 3) == "ID3" {
        ok: bool;
        start, ok = add_id3(t, b, c);
        if !ok return false;
    }
    if text_at(b, end - 128, 3) == "TAG" end -= 128;
    put_bytes(*c.audio, view(b, start, end - start));
    return expect(text_at(b, start, 4) == "TTA1", "the audio doesn't come after the tag");
}

read_aiff :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    if !expect(text_at(b, 0, 4) == "FORM" && text_at(b, 8, 4) == "AIFF", "no AIFF") return false;
    if !expect_equal(get_be32(b, 4), b.count - 8, "FORM size") return false;
    at := 12;
    while at < b.count {
        size := get_be32(b, at + 4);
        if !expect(at + 8 + size <= b.count, tprint("chunk % runs past the file", text_at(b, at, 4))) return false;
        data := view(b, at + 8, size);
        if text_at(b, at, 4) == "ID3 " {
            _, ok := add_id3(t, data, c);
            if !ok return false;
        } else {
            put_bytes(*c.audio, view(b, at, 8 + size));
        }
        at += 8 + size + (size & 1);
    }
    return expect_equal(at, b.count, "chunks end with the file");
}

read_dsf :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    if !expect(text_at(b, 0, 4) == "DSD " && get_le64(b, 4) == 28, "no DSF") return false;
    expect_equal(get_le64(b, 12), b.count, "DSF's file size");
    tag := get_le64(b, 20);
    if tag {
        if !expect(tag < b.count, "DSF's tag is past the end") return false;
        _, ok := add_id3(t, view(b, tag, b.count - tag), c);
        if !ok return false;
    }
    put_bytes(*c.audio, view(b, 28, (ifx tag then tag else b.count) - 28));
    return true;
}

read_dsdiff :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    if !expect(text_at(b, 0, 4) == "FRM8" && text_at(b, 12, 4) == "DSD ", "no DSDIFF") return false;
    if !expect_equal(get_be64(b, 4), b.count - 12, "FRM8 size") return false;
    at := 16;
    while at < b.count {
        id := text_at(b, at, 4);
        size := get_be64(b, at + 4);
        if !expect(at + 12 + size <= b.count, tprint("chunk % runs past the file", id)) return false;
        if id == "ID3 " {
            _, ok := add_id3(t, view(b, at + 12, size), c);
            if !ok return false;
        } else if id != "DIIN" {
            put_bytes(*c.audio, view(b, at, 12 + size));
        }
        at += 12 + size + (size & 1);
    }
    return expect_equal(at, b.count, "chunks end with the file");
}

// ---- Matroska -------------------------------------------------------------------------------------------------------

Ebml :: struct {
    id: int;
    data: [] u8;
    at: int;    // Where the element starts in the file
    start: int; // And its data
}

read_ebml :: (t: *Test, b: [] u8, from: int, to: int) -> [..] Ebml, ok: bool {
    list: [..] Ebml;
    at := from;
    while at < to {
        e: Ebml;
        e.at = at;
        length := 1;
        while length < 5 && !(b[at] & (0x80 >> (length - 1))) length += 1;
        if !expect(length < 5 && at + length < to, tprint("no EBML ID at %", at)) return list, false;
        for 1..length { e.id = (e.id << 8) | b[at]; at += 1; }
        length = 1;
        while length < 9 && !(b[at] & (0x80 >> (length - 1))) length += 1;
        if !expect(length < 9 && at + length <= to, tprint("no EBML size at %", at)) return list, false;
        size := cast(int) b[at] & ((0x80 >> (length - 1)) - 1);
        at += 1;
        for 2..length { size = (size << 8) | b[at]; at += 1; }
        // All ones means that it isn't known, which TagLib has no reason to write.
        if !expect(size != (1 << (7 * length)) - 1, tprint("EBML element % has an unknown size", formatInt(e.id, base = 16))) return list, false;
        if !expect(at + size <= to, tprint("EBML element % runs past its parent", formatInt(e.id, base = 16))) return list, false;
        e.data = view(b, at, size);
        e.start = at;
        array_add(*list, e);
        at += size;
    }
    return list, true;
}

ebml_number :: (data: [] u8) -> int {
    n := 0;
    for data n = (n << 8) | it;
    return n;
}

read_matroska :: (t: *Test, b: [] u8, c: *Contents) -> bool {
    top, ok := read_ebml(t, b, 0, b.count);
    if !ok || !expect(top.count >= 2 && top[0].id == 0x1A45DFA3 && top[1].id == 0x18538067, "no Matroska segment") return false;
    segment := top[1];
    children, children_ok := read_ebml(t, b, segment.start, segment.start + segment.data.count);
    if !children_ok return false;
    inside :: (t: *Test, b: [] u8, e: Ebml) -> [..] Ebml { return read_ebml(t, b, e.start, e.start + e.data.count); }
    is_at :: (children: [] Ebml, place: int, id: int) -> bool {
        for children if it.at == place return it.id == id;
        return false;
    }
    for child: children {
        if child.id == {
            case 0x1654AE6B; put_bytes(*c.audio, child.data); // Tracks
            case 0x1F43B675; put_bytes(*c.audio, child.data); // A cluster
            case 0x114D9B74; // SeekHead
                for seek: inside(t, b, child) if seek.id == 0x4DBB {
                    id, place := 0;
                    for inside(t, b, seek) { if it.id == 0x53AB id = ebml_number(it.data); if it.id == 0x53AC place = ebml_number(it.data); }
                    if !expect(is_at(children, segment.start + place, id), tprint("SeekHead: % isn't at %", formatInt(id, base = 16), place)) return false;
                }
            case 0x1C53BB6B; // Cues
                for point: inside(t, b, child) if point.id == 0xBB for position: inside(t, b, point) if position.id == 0xB7 {
                    for inside(t, b, position) if it.id == 0xF1 {
                        if !expect(is_at(children, segment.start + ebml_number(it.data), 0x1F43B675), "a cue doesn't lead to a cluster") return false;
                    }
                }
            case 0x1254C367; // Tags
                for tag: inside(t, b, child) if tag.id == 0x7373 {
                    level := 50;
                    parts := inside(t, b, tag);
                    for part: parts if part.id == 0x63C0 for inside(t, b, part) if it.id == 0x68CA level = ebml_number(it.data);
                    for part: parts if part.id == 0x67C8 {
                        name, value := "";
                        for inside(t, b, part) { if it.id == 0x45A3 name = cast(string) it.data; if it.id == 0x4487 value = cast(string) it.data; }
                        if name == "TITLE" && level == 50 name = "ALBUM";
                        if name == "DATE_RECORDED" name = "DATE";
                        if name == "PART_NUMBER" name = "TRACKNUMBER";
                        add_text(c, name, value);
                    }
                }
            case 0x1941A469; // Attachments
                for file: inside(t, b, child) if file.id == 0x61A7 for inside(t, b, file) if it.id == 0x465C array_add(*c.pictures, it.data);
        }
    }
    return true;
}
