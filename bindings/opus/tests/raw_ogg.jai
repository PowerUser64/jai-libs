// The raw module's Ogg structs have C's `long` in them, which is 32 bits on Windows and 64 elsewhere. Up to 1.6.1 the module had Linux's layouts everywhere.
#import "Basic";
#import "Extensions/Testing";
#import "opus";
Raw :: #import "opus/c";

// Sizes and offsets from clang, for x86_64-pc-windows-msvc, and for x86_64-unknown-linux-gnu and aarch64-apple-darwin, which agree.
#if OS == .WINDOWS {
    #assert size_of(Raw.C_Long) == 4;
    #assert size_of(Raw.oggpack_buffer) == 32 && size_of(Raw.ogg_page) == 32 && size_of(Raw.ogg_stream_state) == 376 && size_of(Raw.ogg_packet) == 40;
} else {
    #assert size_of(Raw.C_Long) == 8;
    #assert size_of(Raw.oggpack_buffer) == 40 && size_of(Raw.ogg_page) == 32 && size_of(Raw.ogg_stream_state) == 408 && size_of(Raw.ogg_packet) == 48;
}

raw_ogg_layouts_match_c :: (t: *Test) {
    at :: (base: *$T, field: *void) -> int { return cast(int) field - cast(int) base; }
    expected: [14] int;
    #if OS == .WINDOWS expected = .[8, 24, 16, 24, 24, 56, 352, 356, 360, 8, 12, 16, 24, 32];
    else               expected = .[16, 32, 16, 24, 32, 80, 376, 384, 392, 8, 16, 24, 32, 40];
    b: Raw.oggpack_buffer;
    p: Raw.ogg_page;
    s: Raw.ogg_stream_state;
    k: Raw.ogg_packet;
    got := int.[at(*b, *b.buffer), at(*b, *b.storage), at(*p, *p.body), at(*p, *p.body_len), at(*s, *s.lacing_vals), at(*s, *s.header), at(*s, *s.serialno), at(*s, *s.pageno),
        at(*s, *s.packetno), at(*k, *k.bytes), at(*k, *k.b_o_s), at(*k, *k.e_o_s), at(*k, *k.granulepos), at(*k, *k.packetno)];
    for got expect_equal(it, expected[it_index], tprint("field %", it_index));
} @test

Raw_Packets :: struct { count, wrong_length, out_of_order, last_marked: int; number: s64 = -1; }

// opusfile hands each packet to a callback, so C fills the struct and we read it. Opus's own count of a packet's samples needs its exact length.
raw_decode_callback_reads_packets :: (t: *Test) {
    SECOND :: 48000;
    input: [SECOND] float32;
    for * input it.* = 0.25 * cast(float32) ((it_index % 100) - 50) / 50;
    bytes, error := encode_ogg_opus(input, 48000, 1);
    require(!error.kind, error_text(error));
    defer array_free(bytes);

    code: s32;
    file := Raw.op_open_memory(bytes.data, xx bytes.count, *code);
    require(file != null, tprint("op_open_memory: %", code));
    defer Raw.op_free(file);
    seen: Raw_Packets;
    on_packet: Raw.op_decode_cb_func = (user: *void, decoder: *Raw.OpusMSDecoder, pcm: *void, packet: *Raw.ogg_packet, samples: s32, channels: s32, format: s32, link: s32) -> s32 #c_call {
        seen := cast(*Raw_Packets) user;
        seen.count += 1;
        if packet.bytes <= 0 || packet.bytes > 4000 || Raw.opus_packet_get_nb_samples(packet.packet, cast,no_check(s32) packet.bytes, 48000) != samples seen.wrong_length += 1;
        if seen.number >= 0 && packet.packetno != seen.number + 1 seen.out_of_order += 1;
        seen.number = packet.packetno;
        if packet.e_o_s seen.last_marked += 1;
        return Raw.OP_DEC_USE_DEFAULT;
    };
    Raw.op_set_decode_callback(file, on_packet, *seen);
    out: [5760 * 2] float32;
    total := 0;
    while true {
        read := Raw.op_read_float(file, out.data, out.count, null);
        if read <= 0 { expect_equal(read, 0); break; }
        total += read;
    }
    expect_equal(total, SECOND);
    expect(seen.count >= 50, tprint("% packets", seen.count));
    expect_equal(seen.wrong_length, 0);
    expect_equal(seen.out_of_order, 0);
    expect_equal(seen.last_marked, 1);
} @test
