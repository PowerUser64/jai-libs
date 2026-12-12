// Encoding and decoding, checked against what's known independently of libopus: a sine's frequency and level, the
// delay the encoder reports, packet sizes the bitrate implies, the TOC table of RFC 6716, and the range coder's
// final state, which encoder and decoder must agree on.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "opus";

// A 1 kHz sine at every frame size, through CELT at 48 kHz: it comes out at the same frequency and level, after
// exactly the encoder's lookahead.
sine_survives_every_frame_size :: (t: *Test) {
    for ms: float64.[2.5, 5, 10, 20, 40, 60, 80, 100, 120] {
        e, error := open_opus_encoder(48000, 1, .AUDIO, .{bitrate = 96000});
        defer close(*e);
        require(!error.kind, error_text(error));
        d := open_opus_decoder(48000, 1);
        defer close(*d);
        frame := frame_samples(ms, 48000);
        input := sine(1000, 0.5, 48000, 48000);
        defer array_free(input);
        packets, decoded := round_trip(*e, *d, input, frame);
        defer { free_all(*packets); array_free(decoded); }

        delay := lookahead(e);
        expect_equal(delay, 312, tprint("% ms", ms)); // 2.5 ms of MDCT overlap plus 4 ms of delay compensation
        for packets {
            info, info_error := packet_info(it);
            expect(!info_error.kind && info.samples == frame, tprint("% ms: packet of % samples", ms, info.samples));
        }
        // Skip the first 20 ms, where the codec settles.
        aligned := array_view(decoded, delay + 960, decoded.count - delay - 1920);
        want := array_view(input, 960, aligned.count);
        expect_near(zero_crossing_frequency(aligned, 48000), 1000, 0.05);
        expect_near(db(amplitude_at(aligned, 1000, 48000)), db(0.5), 0.5);
        snr := snr_db(want, aligned);
        if !assert_that(snr, greater_than(20)) print("% ms frames: SNR % dB\n", ms, snr);
        // Off by one sample of delay is about 6 dB worse at 1 kHz; off by 24, much worse.
        assert_that(snr_db(want, array_view(decoded, delay + 960 + 24, aligned.count)), less_than(5));
    }
} @test

// The decoder's output lags by exactly the lookahead, measured by cross-correlation of noise, at each rate and for
// each application.
delay_is_the_reported_lookahead :: (t: *Test) {
    Case :: struct { rate: int; application: Opus_Application; expected: int; }
    // Lookahead is 2.5 ms of overlap, plus 4 ms except for RESTRICTED_LOWDELAY.
    for Case.[.{48000, .AUDIO, 312}, .{48000, .RESTRICTED_LOWDELAY, 120}, .{16000, .VOIP, 104}, .{24000, .AUDIO, 156}, .{8000, .VOIP, 52}] {
        e, error := open_opus_encoder(it.rate, 1, it.application, .{bitrate = 64000});
        defer close(*e);
        require(!error.kind, error_text(error));
        d := open_opus_decoder(it.rate, 1);
        defer close(*d);
        expect_equal(lookahead(e), it.expected, tprint("%", it));
        // Noise below 3 kHz, which every bandwidth keeps: a running average of white noise.
        white := noise(0.5, it.rate);
        defer array_free(white);
        input := NewArray(white.count, float32);
        defer array_free(input);
        width := it.rate / 4000;
        for i: width..white.count - 1 for k: 0..width - 1 input[i] += white[i - k] / width;
        packets, decoded := round_trip(*e, *d, input, it.rate / 50);
        defer { free_all(*packets); array_free(decoded); }
        lag := best_lag(array_view(input, it.rate / 10, it.rate / 2), array_view(decoded, it.rate / 10, decoded.count - it.rate / 10), 600 * it.rate / 48000);
        expect_equal(lag, it.expected, tprint("%: measured lag", it));
    }
} @test

// Stereo: each channel keeps its own tone, so the channels aren't swapped or mixed.
stereo_keeps_channels_apart :: (t: *Test) {
    e, _ := open_opus_encoder(48000, 2, .AUDIO, .{bitrate = 128000});
    defer close(*e);
    d := open_opus_decoder(48000, 2);
    defer close(*d);
    left := sine(500, 0.4, 48000, 48000);
    right := sine(1500, 0.4, 48000, 48000);
    defer { array_free(left); array_free(right); }
    input := NewArray(96000, float32);
    defer array_free(input);
    for 0..47999 { input[2 * it] = left[it]; input[2 * it + 1] = right[it]; }
    packets, decoded := round_trip(*e, *d, input, 960);
    defer { free_all(*packets); array_free(decoded); }
    l := channel(decoded, 2, 0);
    r := channel(decoded, 2, 1);
    defer { array_free(l); array_free(r); }
    l2 := array_view(l, 2000, 40000);
    r2 := array_view(r, 2000, 40000);
    expect_near(db(amplitude_at(l2, 500, 48000)), db(0.4), 0.5);
    expect_near(db(amplitude_at(r2, 1500, 48000)), db(0.4), 0.5);
    if !assert_that(amplitude_at(l2, 1500, 48000), less_than(0.01)) print("right's tone leaked into the left\n");
    if !assert_that(amplitude_at(r2, 500, 48000), less_than(0.01)) print("left's tone leaked into the right\n");
} @test

// Speech settings: SILK at 16 kHz keeps a 200 Hz buzz's level, and every frame the decoder calls voiced reports its
// pitch as 200 Hz.
voip_mode_uses_silk :: (t: *Test) {
    e, error := open_opus_encoder(16000, 1, .VOIP, .{bitrate = 16000, signal = .VOICE});
    defer close(*e);
    require(!error.kind, error_text(error));
    d := open_opus_decoder(16000, 1);
    defer close(*d);
    // A buzz with a 200 Hz fundamental, as voiced speech has.
    input := NewArray(32000, float32);
    defer array_free(input);
    for i: 0..input.count - 1 for h: 1..10 input[i] += cast(float32) (0.3 / h * sin(TAU64 * 200 * h * i / 16000));
    decoded: [..] float32;
    defer array_free(decoded);
    voiced := 0;
    out: [320] float32;
    for 0..input.count / 320 - 1 {
        packet := encode(*e, array_view(input, it * 320, 320));
        defer array_free(packet);
        info, _ := packet_info(packet);
        expect(info.mode == .SILK, tprint("mode %", info.mode));
        expect(info.bandwidth <= .WIDEBAND, tprint("bandwidth %", info.bandwidth));
        n := decode(*d, packet, out);
        array_add(*decoded, ..array_view(out, 0, n));
        pitch := pitch_hz(d);
        if pitch {
            voiced += 1;
            expect_near(pitch, 200, 2);
        }
    }
    expect(voiced >= 10, tprint("only % frames voiced", voiced));
    tail := array_view(decoded, 4000, 16000);
    expect_near(db(amplitude_at(tail, 200, 16000)), db(0.3), 1.5);
} @test

// Without VBR, every packet has the size the bitrate gives: 64 kbit/s for 20 ms is 160 bytes.
cbr_packets_have_a_fixed_size :: (t: *Test) {
    e, _ := open_opus_encoder(48000, 2, .AUDIO, .{bitrate = 64000, vbr = false});
    defer close(*e);
    d := open_opus_decoder(48000, 2);
    defer close(*d);
    input := noise(0.3, 96000);
    defer array_free(input);
    packets, decoded := round_trip(*e, *d, input, 960);
    defer { free_all(*packets); array_free(decoded); }
    for packets expect_equal(it.count, 160);
    expect_equal(bitrate(e), 64000);
} @test

// With VBR, the average stays near the target, and a higher target gives more bytes.
vbr_averages_the_bitrate :: (t: *Test) {
    total :: (rate: int) -> int {
        e, _ := open_opus_encoder(48000, 1, .AUDIO, .{bitrate = rate});
        defer close(*e);
        d := open_opus_decoder(48000, 1);
        defer close(*d);
        // A tone in noise: music-like, so the encoder has a use for the bits at every rate.
        input := sine(440, 0.3, 48000, 48000 * 3);
        hiss := noise(0.03, 48000 * 3);
        defer { array_free(input); array_free(hiss); }
        for * input it.* += hiss[it_index];
        packets, decoded := round_trip(*e, *d, input, 960);
        defer { free_all(*packets); array_free(decoded); }
        sum := 0;
        for packets sum += it.count;
        return sum;
    }
    for rate: int.[24000, 64000, 128000] {
        bytes := total(rate);
        kbps := bytes * 8 / 3.0 / 1000;
        if !assert_that(abs(kbps - rate / 1000.0), less_than(rate / 1000.0 * 0.15)) print("asked for % bit/s, got % kbit/s\n", rate, kbps);
    }
} @test

// Encoder and decoder agree on the range coder's final state for every packet: they saw the same bits.
final_ranges_agree :: (t: *Test) {
    e, _ := open_opus_encoder(48000, 2);
    defer close(*e);
    d := open_opus_decoder(48000, 2);
    defer close(*d);
    input := noise(0.3, 48000);
    defer array_free(input);
    out: [5760 * 2] float32;
    for 0..24 {
        packet, error := encode(*e, array_view(input, it * 1920, 1920));
        defer array_free(packet);
        require(!error.kind);
        _, decode_error := decode(*d, packet, out);
        require(!decode_error.kind);
        expect_equal(final_range(d), final_range(e));
        // A flipped bit changes it, or fails.
        packet[1] ^= 0x10; // range-coded: CELT's raw bits, read from the far end, wouldn't change it
        d2 := open_opus_decoder(48000, 2);
        defer close(*d2);
        _, broken := decode(*d2, packet, out);
        expect(broken.kind != .NONE || final_range(d2) != final_range(e), "a damaged packet gave the same final range");
    }
} @test

// DTX: silence turns into packets of a byte or two, and the encoder says it's in DTX.
dtx_shrinks_silence :: (t: *Test) {
    e, _ := open_opus_encoder(16000, 1, .VOIP, .{dtx = true});
    defer close(*e);
    silence: [320] float32;
    small := 0;
    for 1..100 {
        packet, error := encode(*e, silence);
        defer array_free(packet);
        require(!error.kind);
        if packet.count <= 2 small += 1;
    }
    expect(small > 80, tprint("% of 100 silent packets were 2 bytes or less", small));
    expect(in_dtx(e));

    // Without DTX, silence still costs packets of normal framing.
    plain, _ := open_opus_encoder(16000, 1, .VOIP);
    defer close(*plain);
    for 1..10 { packet := encode(*plain, silence); array_free(packet); }
    expect(!in_dtx(plain));
} @test

// Packet loss concealment: a lost packet in a steady tone is filled with something close to it, far closer than
// silence would be, and of the right length.
plc_fills_a_lost_packet :: (t: *Test) {
    e, _ := open_opus_encoder(48000, 1, .AUDIO, .{bitrate = 64000});
    defer close(*e);
    d := open_opus_decoder(48000, 1);
    defer close(*d);
    input := sine(440, 0.5, 48000, 48000);
    defer array_free(input);
    delay := lookahead(e);
    decoded: [..] float32;
    defer array_free(decoded);
    LOST :: 25;
    out: [960] float32;
    for 0..48000 / 960 - 1 {
        packet := encode(*e, array_view(input, it * 960, 960));
        defer array_free(packet);
        n: int;
        error: Opus_Error;
        if it == LOST n, error = conceal(*d, out);
        else          n, error = decode(*d, packet, out);
        require(!error.kind, error_text(error));
        expect_equal(n, 960);
        array_add(*decoded, ..out);
    }
    expect_equal(last_packet_duration(d), 960);
    // The lost packet's output, against the original it stands in for.
    lost := array_view(decoded, LOST * 960, 960);
    want := array_view(input, LOST * 960 - delay, 960);
    concealed_error := rms_difference(want, lost);
    if !assert_that(concealed_error, less_than(0.5 * rms(want))) print("concealment is off by % rms, against % for silence\n", concealed_error, rms(want));
    if !assert_that(rms(lost), greater_than(0.5 * rms(want))) print("the concealed packet is nearly silent\n");
} @test

rms_difference :: (a: [] float32, b: [] float32) -> float64 {
    sum: float64;
    for 0..a.count - 1 sum += (a[it] - b[it]) * (a[it] - b[it]);
    return sqrt(sum / a.count);
}

// In-band FEC: with it on, a lost packet is rebuilt from the next one far better than concealment manages.
fec_rebuilds_a_lost_packet :: (t: *Test) {
    RATE :: 16000;
    FRAME :: 320;
    // A buzz with a pitch that glides, which concealment can only guess at.
    input := NewArray(RATE * 2, float32);
    defer array_free(input);
    phase: float64;
    for * input {
        hz := 150 + 100 * sin(TAU64 * it_index / (RATE * 0.37));
        phase += TAU64 * hz / RATE;
        for h: 1..6 it.* += cast(float32) (0.25 / h * sin(h * phase));
    }

    // FEC data is opportunistic: the encoder leaves it out where it judges a frame cheap to conceal. So the packet lost
    // is the first after a second whose successor carries it.
    run :: (input: [] float32, use_fec: bool) -> error: float64, had_fec: bool {
        e, error := open_opus_encoder(RATE, 1, .VOIP, .{bitrate = 24000, inband_fec = true, packet_loss_percent = 20, signal = .VOICE});
        defer close(*e);
        assert(!error.kind, "%", error_text(error));
        d := open_opus_decoder(RATE, 1);
        defer close(*d);
        packets: [..] [] u8;
        defer free_all(*packets);
        for 0..input.count / FRAME - 1 array_add(*packets, encode(*e, array_view(input, it * FRAME, FRAME)));
        delay := lookahead(e);
        LOST := 50;
        while LOST < packets.count - 2 && !packet_info(packets[LOST + 1]).has_fec LOST += 1;
        out: [FRAME] float32;
        rebuilt: [FRAME] float32;
        for packets {
            if it_index == LOST {
                n: int;
                failure: Opus_Error;
                if use_fec n, failure = decode_fec(*d, packets[LOST + 1], rebuilt);
                else       n, failure = conceal(*d, rebuilt);
                assert(!failure.kind && n == FRAME, "%", error_text(failure));
            } else {
                n, decode_error := decode(*d, it, out);
                assert(!decode_error.kind && n == FRAME);
            }
        }
        info, _ := packet_info(packets[LOST + 1]);
        return rms_difference(array_view(input, LOST * FRAME - delay, FRAME), rebuilt) / rms(array_view(input, LOST * FRAME - delay, FRAME)), info.has_fec;
    }
    fec_error, had_fec := run(input, true);
    plc_error := run(input, false);
    expect(had_fec, "the packet after the lost one carries no FEC data");
    if !assert_that(fec_error, less_than(0.7 * plc_error)) print("FEC's relative error %, concealment's %\n", fec_error, plc_error);
} @test

// The TOC table of RFC 6716, section 3.1: configurations 0-11 SILK, 12-15 hybrid, 16-31 CELT, with their bandwidths
// and frame sizes, and the frame-count codes.
packet_info_reads_the_toc :: (t: *Test) {
    Case :: struct { toc: u8; extra: [] u8; mode: Opus_Mode; bandwidth: Opus_Bandwidth; channels: int; frames: int; frame: int; }
    cases := Case.[
        .{(0 << 3),            .[],       .SILK,   .NARROWBAND,    1, 1, 480},   // config 0: SILK NB 10 ms
        .{(3 << 3),            .[],       .SILK,   .NARROWBAND,    1, 1, 2880},  // config 3: SILK NB 60 ms
        .{(9 << 3) | 4,        .[],       .SILK,   .WIDEBAND,      2, 1, 960},   // config 9: SILK WB 20 ms, stereo
        .{(13 << 3),           .[],       .HYBRID, .SUPERWIDEBAND, 1, 1, 960},   // config 13: hybrid SWB 20 ms
        .{(15 << 3) | 1,       .[0, 0],   .HYBRID, .FULLBAND,      1, 2, 960},   // config 15, code 1: two equal frames
        .{(16 << 3),           .[],       .CELT,   .NARROWBAND,    1, 1, 120},   // config 16: CELT NB 2.5 ms
        .{(31 << 3) | 4,       .[],       .CELT,   .FULLBAND,      2, 1, 960},   // config 31: CELT FB 20 ms, stereo
        .{(28 << 3) | 3,       .[3],      .CELT,   .FULLBAND,      1, 3, 120},   // config 28, code 3: three CBR frames
    ];
    for cases {
        packet: [..] u8;
        packet.allocator = temp;
        array_add(*packet, it.toc);
        array_add(*packet, ..it.extra);
        info, error := packet_info(packet);
        expect(!error.kind, tprint("toc %: %", it.toc, error_text(error)));
        expect(info.mode == it.mode && info.bandwidth == it.bandwidth, tprint("toc %: % %", it.toc, info.mode, info.bandwidth));
        expect_equal(info.channels, it.channels);
        expect_equal(info.frames, it.frames);
        expect_equal(info.frame_samples, it.frame);
        expect_equal(info.samples, it.frame * it.frames);
    }
    // Code 3 claiming 49 frames is over the limit of 120 ms.
    _, error := packet_info(u8.[(16 << 3) | 3, 49]);
    expect(error.kind == .INVALID_PACKET, error_text(error));
    _, error = packet_info(.[]);
    expect(error.kind == .INVALID_PACKET);
} @test

// Two 20 ms packets merge into one 40 ms packet that decodes to the same samples, and split back again.
merges_and_splits_packets :: (t: *Test) {
    e, _ := open_opus_encoder(48000, 1);
    defer close(*e);
    input := sine(700, 0.4, 48000, 960 * 4);
    defer array_free(input);
    packets: [4] [] u8;
    for * packets it.* = encode(*e, array_view(input, it_index * 960, 960));
    defer for packets array_free(it);

    merged, error := merge_packets(packets);
    defer array_free(merged);
    require(!error.kind, error_text(error));
    info, _ := packet_info(merged);
    expect_equal(info.frames, 4);
    expect_equal(info.samples, 3840);

    separate := open_opus_decoder(48000, 1);
    defer close(*separate);
    together := open_opus_decoder(48000, 1);
    defer close(*together);
    a: [3840] float32;
    for packets decode(*separate, it, array_view(a, it_index * 960, 960));
    b: [3840] float32;
    n := decode(*together, merged, b);
    expect_equal(n, 3840);
    same := true;
    for 0..3839 if a[it] != b[it] same = false;
    expect(same, "the merged packet decodes differently");

    parts, split_error := split_packet(merged);
    defer free_packets(parts);
    require(!split_error.kind);
    expect_equal(parts.count, 4);
    for parts {
        part_info, _ := packet_info(it);
        expect_equal(part_info.samples, 960);
    }

    // Different frame sizes don't merge.
    e10, _ := open_opus_encoder(48000, 1);
    defer close(*e10);
    short := encode(*e10, array_view(input, 0, 480));
    defer array_free(short);
    _, mixed := merge_packets(.[packets[0], short]);
    expect(mixed.kind == .INVALID_PACKET, error_text(mixed));

    padded, pad_error := pad_packet(packets[0], 400);
    defer array_free(padded);
    expect(!pad_error.kind && padded.count == 400);
    unpadded := unpad_packet(padded);
    defer array_free(unpadded);
    expect_equal(unpadded.count, packets[0].count);
    _, too_small := pad_packet(packets[0], 1);
    expect(too_small.kind == .BAD_ARG);
} @test

// 5.1 through a surround encoder: each channel's own tone comes out on the same channel.
surround_keeps_each_channel :: (t: *Test) {
    CHANNELS :: 6;
    // Vorbis order: FL C FR RL RR LFE. The LFE channel only carries low frequencies.
    tones := float64.[400, 600, 800, 1000, 1200, 60];
    e, error := open_surround_encoder(48000, CHANNELS, 1, .AUDIO, .{bitrate = 256000});
    defer close(*e);
    require(!error.kind, error_text(error));
    expect_equal(e.streams, 4);           // C, LFE and the two coupled pairs, as RFC 7845's family 1 has it
    expect_equal(e.coupled_streams, 2);
    d, decoder_error := open_multistream_decoder(48000, CHANNELS, e.streams, e.coupled_streams, array_view(e.mapping, 0, CHANNELS));
    defer close(*d);
    require(!decoder_error.kind, error_text(decoder_error));

    input := NewArray(48000 * CHANNELS, float32);
    defer array_free(input);
    for i: 0..47999 for c: 0..CHANNELS - 1 input[i * CHANNELS + c] = cast(float32) (0.3 * sin(TAU64 * tones[c] * i / 48000));
    decoded: [..] float32;
    defer array_free(decoded);
    out := NewArray(960 * CHANNELS, float32,, temp);
    for 0..49 {
        packet, encode_error := encode(*e, array_view(input, it * 960 * CHANNELS, 960 * CHANNELS));
        defer array_free(packet);
        require(!encode_error.kind, error_text(encode_error));
        n, decode_error := decode(*d, packet, out);
        require(!decode_error.kind && n == 960, error_text(decode_error));
        array_add(*decoded, ..out);
    }
    for c: 0..CHANNELS - 1 {
        x := channel(decoded, CHANNELS, c);
        defer array_free(x);
        tail := array_view(x, 4800, 38400);
        expect_near(db(amplitude_at(tail, tones[c], 48000)), db(0.3), 1, );
        for other: tones if !(other == tones[c]) && other > 100 && c != 5
            if !assert_that(amplitude_at(tail, other, 48000), less_than(0.03)) print("channel % has % Hz in it\n", c, other);
    }
} @test

errors_are_clear :: (t: *Test) {
    _, error := open_opus_encoder(44100, 2);
    expect(error.kind == .BAD_ARG && contains(error.message, "44100"), error_text(error));
    _, error = open_opus_encoder(48000, 3);
    expect(error.kind == .BAD_ARG, error_text(error));
    _, error = open_opus_decoder(22050, 1);
    expect(error.kind == .BAD_ARG, error_text(error));
    _, error = open_opus_encoder(48000, 1, options = .{complexity = 11});
    expect(error.kind == .BAD_ARG && contains(error.message, "complexity"), error_text(error));

    e, _ := open_opus_encoder(48000, 1);
    defer close(*e);
    odd: [1000] float32;
    _, error = encode(*e, odd);
    expect(error.kind == .BAD_ARG && contains(error.message, "1000"), error_text(error));
    frame: [960] float32;
    tiny: [1] u8;
    _, error = encode(*e, frame, tiny);
    expect(error.kind == .BUFFER_TOO_SMALL, error_text(error));
    expect(set_bitrate(*e, 1).kind == .NONE); // clamped by opus, not refused
    expect(set_complexity(*e, -3).kind == .BAD_ARG);

    d := open_opus_decoder(48000, 1);
    defer close(*d);
    out: [960] float32;
    _, error = decode(*d, u8.[(16 << 3) | 3, 49], out);
    expect(error.kind == .INVALID_PACKET, error_text(error));
    packet := encode(*e, frame);
    defer array_free(packet);
    small: [100] float32;
    _, error = decode(*d, packet, small);
    expect(error.kind == .BUFFER_TOO_SMALL, error_text(error));
    _, error = conceal(*d, small);
    expect(error.kind == .BAD_ARG, error_text(error));
    expect(error_text(Opus_Error.{}) == "no error");
} @test

zero_values_fail_clearly :: (t: *Test) {
    e: Opus_Encoder;
    frame: [960] float32;
    _, error := encode(*e, frame);
    expect(error.kind == .NOT_OPEN, error_text(error));
    expect(set_bitrate(*e, 64000).kind == .NOT_OPEN);
    expect(reset(*e).kind == .NOT_OPEN);
    close(*e);
    close(*e);

    d: Opus_Decoder;
    _, error = decode(*d, u8.[0], frame);
    expect(error.kind == .NOT_OPEN, error_text(error));
    _, error = conceal(*d, frame);
    expect(error.kind == .NOT_OPEN);
    close(*d);

    m: Opus_Multistream_Encoder;
    _, error = encode(*m, frame);
    expect(error.kind == .NOT_OPEN);
    close(*m);
    md: Opus_Multistream_Decoder;
    close(*md);

    // Closing twice after a real open.
    real, _ := open_opus_encoder();
    close(*real);
    close(*real);
    expect(real.handle == null);
} @test

s16_matches_float :: (t: *Test) {
    e1, _ := open_opus_encoder(48000, 1, options = .{bitrate = 64000});
    defer close(*e1);
    e2, _ := open_opus_encoder(48000, 1, options = .{bitrate = 64000});
    defer close(*e2);
    floats := sine(1000, 0.5, 48000, 960);
    defer array_free(floats);
    ints: [960] s16;
    for floats ints[it_index] = cast(s16) (it * 32768);
    for * floats it.* = ints[it_index] / 32768.0;  // the same values exactly
    a := encode(*e1, floats);
    b := encode(*e2, ints);
    defer { array_free(a); array_free(b); }
    expect_equal(a.count, b.count);

    d := open_opus_decoder(48000, 1);
    defer close(*d);
    out: [960] s16;
    n := decode(*d, a, out);
    expect_equal(n, 960);
} @test

version_and_reset :: (t: *Test) {
    expect(begins_with(opus_version(), "libopus 1.6.1"), opus_version());
    e, _ := open_opus_encoder(48000, 1);
    defer close(*e);
    frame := sine(500, 0.5, 48000, 960);
    defer array_free(frame);
    first := encode(*e, frame);
    defer array_free(first);
    second := encode(*e, frame);
    defer array_free(second);
    expect(reset(*e).kind == .NONE);
    again := encode(*e, frame);
    defer array_free(again);
    // After a reset the encoder starts as new, so the first packet comes out the same.
    same := first.count == again.count;
    if same for first if again[it_index] != it same = false;
    expect(same, "the packet after reset() differs from the first");
} @test
