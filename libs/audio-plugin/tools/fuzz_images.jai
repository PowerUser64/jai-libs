// Fuzzes the image reader (gui/png.jai, gui/inflate.jai, gui/qoi.jai): the files of tests/images changed at random,
// bytes flipped, cut, repeated and dropped, half of them with their chunks' CRCs made right again so the changes reach
// the inflater and the filters, and streams of random bytes behind a valid header. Each must give an error or an image
// of the size its header says, and hold no more memory at once than that header's image needs: its pixels, the
// filtered data (twice, for the doubling of a growing array), and the file (twice) with 64 KB over. A failure prints the
// file that caused it and stops. Run it in the sandbox:
//
//     jacket run tools/fuzz_images.jai -- [iterations] [seed]
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Random";
#import "audio-plugin";
#import "audio-plugin/gui";

main :: () {
    args := get_command_line_arguments();
    iterations := 200000;
    seed: u64 = 1;
    if args.count > 1 iterations = string_to_int(args[1]);
    if args.count > 2 seed = cast(u64) string_to_int(args[2]);
    random_seed(seed);
    folder := tprint("%../tests/images", #filepath);
    seeds: [..] [] u8;
    files := file_list(folder);
    for files if ends_with(it, ".png") {
        bytes, ok := read_entire_file(it);
        if ok array_add(*seeds, cast([] u8) bytes);
    }
    // A QOI seed too.
    {
        c := make_canvas(9, 5);
        for * c.pixels it.* = cast(u32) ((it_index * 2654435761) & 0xFFFFFF);
        array_add(*seeds, encode_qoi(c));
    }
    print("% seed files, % iterations, seed %\n", seeds.count, iterations, seed);

    counting: Counting;
    counting_allocator := Allocator.{counting_proc, *counting};
    errors, images, largest_peak := 0;
    start := current_time_monotonic();
    for i: 1..iterations {
        source := seeds[rnd() % cast(u64) seeds.count];
        data := mutate(source);
        counting.now, counting.peak = 0, 0;
        image: Image;
        error: string;
        {
            push_allocator(counting_allocator);
            image, error = load_image(data);
            free_image(*image);
        }
        // What the header asks for, if it's a PNG whose IHDR reads: the bound on memory.
        bound := 2 * data.count + 65536;
        w, h, bits := png_header(data);
        if w && h {
            rows := 0;
            for p: 0..6 {
                if !((data.count > 28 && data[28] == 1) || p == 0) continue;
                pw, ph := adam7_size(p, w, h, data.count > 28 && data[28] == 1);
                if pw && ph rows += ph * (1 + (pw * bits + 7) / 8);
            }
            bound += 4 * w * h + 2 * rows;
        } else if data.count >= 14 && data[0] == #char "q" {
            qw := cast(int) (((cast(u32) data[4]) << 24) | ((cast(u32) data[5]) << 16) | ((cast(u32) data[6]) << 8) | data[7]);
            qh := cast(int) (((cast(u32) data[8]) << 24) | ((cast(u32) data[9]) << 16) | ((cast(u32) data[10]) << 8) | data[11]);
            if qw <= 0x7FFFFFFF && qh <= 0x7FFFFFFF && qw * qh <= MAX_IMAGE_PIXELS bound += 4 * qw * qh;
        }
        if counting.peak > bound || counting.now != 0 {
            write_entire_file("fuzz_failure.bin", cast(string) data);
            print("iteration %: peak % bytes over the bound %, % still held (%): written to fuzz_failure.bin\n", i, counting.peak, bound, counting.now, error);
            exit(1);
        }
        largest_peak = max(largest_peak, counting.peak);
        if error errors += 1; else images += 1;
        array_free(data);
        reset_temporary_storage();
    }
    seconds := to_float64_seconds(current_time_monotonic() - start);
    print("% errors, % images, the largest peak % bytes, in % s\n", errors, images, largest_peak, seconds);
}

rnd :: () -> u64 { return cast,no_check(u64) random_get(); }

Counting :: struct { now: s64; peak: s64; }

// The heap, counting what's held. Each block carries its size in 16 bytes before it.
counting_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    c := cast(*Counting) data;
    heap: #Context;
    h := heap.allocator;
    if mode == {
        case .ALLOCATE;
            p := cast(*s64) h.proc(.ALLOCATE, size + 16, 0, null, h.data);
            if !p return null;
            p.* = size;
            c.now += size;
            c.peak = max(c.peak, c.now);
            return (cast(*u8) p) + 16;
        case .RESIZE;
            q := counting_proc(.ALLOCATE, size, 0, null, data);
            if old_memory {
                memcpy(q, old_memory, min(size, old_size));
                counting_proc(.FREE, 0, 0, old_memory, data);
            }
            return q;
        case .FREE;
            if !old_memory return null;
            p := cast(*s64) ((cast(*u8) old_memory) - 16);
            c.now -= p.*;
            h.proc(.FREE, 0, 0, p, h.data);
            return null;
    }
    return h.proc(mode, size, old_size, old_memory, h.data);
}

mutate :: (source: [] u8) -> [] u8 {
    out: [..] u8;
    array_add(*out, ..source);
    n := 1 + rnd() % 8;
    for 1..n {
        if !out.count break;
        at := cast(int) (rnd() % cast(u64) out.count);
        kind := rnd() % 6;
        if kind == {
            case 0; out[at] ^= cast,trunc(u8) (1 << (rnd() % 8));
            case 1; out[at] = cast,trunc(u8) rnd();
            case 2; out.count = at;                                             // cut
            case 3; array_ordered_remove_by_index(*out, at);                    // drop a byte
            case 4; array_insert_at(*out, cast,trunc(u8) rnd(), at);           // add one
            case 5;                                                             // random bytes after the header
                if out.count > 41 for 41..out.count - 1 if rnd() % 4 == 0 out[it] = cast,trunc(u8) rnd();
        }
    }
    if rnd() % 2 fix_all_crcs(out);
    return out;
}

fix_all_crcs :: (png: [] u8) {
    at := 8;
    while at + 12 <= png.count {
        len := cast(int) (((cast(u32) png[at]) << 24) | ((cast(u32) png[at + 1]) << 16) | ((cast(u32) png[at + 2]) << 8) | png[at + 3]);
        if len < 0 || at + 12 + len > png.count return;
        c: u32 = 0xFFFFFFFF;
        for at + 4..at + 8 + len - 1 {
            c ^= png[it];
            for 0..7 c = ifx c & 1 then (c >> 1) ^ 0xEDB88320 else c >> 1;
        }
        c ^= 0xFFFFFFFF;
        for 0..3 png[at + 8 + len + it] = cast(u8) ((c >> (24 - 8 * it)) & 0xFF);
        at += 12 + len;
    }
}

// Width, height and bits a pixel from a PNG's IHDR, or zeros.
png_header :: (d: [] u8) -> int, int, int {
    if d.count < 29 || d[0] != 0x89 || d[12] != #char "I" || d[13] != #char "H" return 0, 0, 0;
    w := cast(int) (((cast(u32) d[16]) << 24) | ((cast(u32) d[17]) << 16) | ((cast(u32) d[18]) << 8) | d[19]);
    h := cast(int) (((cast(u32) d[20]) << 24) | ((cast(u32) d[21]) << 16) | ((cast(u32) d[22]) << 8) | d[23]);
    if w > 0x7FFFFFFF || h > 0x7FFFFFFF || w * h > MAX_IMAGE_PIXELS return 0, 0, 0;
    channels := 1;
    if d[25] == 2 channels = 3; else if d[25] == 4 channels = 2; else if d[25] == 6 channels = 4;
    return w, h, channels * d[24];
}

adam7_size :: (p: int, w: int, h: int, interlaced: bool) -> int, int {
    if !interlaced return w, h;
    X0 :: int.[0, 4, 0, 2, 0, 1, 0]; Y0 :: int.[0, 0, 4, 0, 2, 0, 1];
    DX :: int.[8, 8, 4, 4, 2, 2, 1]; DY :: int.[8, 8, 8, 4, 4, 2, 2];
    pw := ifx w > X0[p] then (w - X0[p] + DX[p] - 1) / DX[p] else 0;
    ph := ifx h > Y0[p] then (h - Y0[p] + DY[p] - 1) / DY[p] else 0;
    return pw, ph;
}
