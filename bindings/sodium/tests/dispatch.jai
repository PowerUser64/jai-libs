// libsodium picks SIMD code at run time. If the archive were built without the HAVE_*INTRIN_H defines, the fast
// code would compile to nothing and every CPU would silently get the portable code, which passes every correctness
// test. These tests check that the fast paths exist, agree with the portable code, and are the ones chosen.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sodium";
#scope_file
C :: #import "sodium/c";
#scope_export


// libsodium's table of ChaCha20 functions (crypto_stream/chacha20/stream_chacha20.h): one table per implementation,
// with `crypto_stream_chacha20` calling through whichever `sodium_init` picked.
Chacha20_Implementation :: struct {
    stream: (c: *u8, clen: u64, n: *u8, k: *u8) -> s32 #c_call;
    stream_ietf_ext: (c: *u8, clen: u64, n: *u8, k: *u8) -> s32 #c_call;
    stream_xor_ic: (c: *u8, m: *u8, mlen: u64, n: *u8, ic: u64, k: *u8) -> s32 #c_call;
    stream_ietf_ext_xor_ic: (c: *u8, m: *u8, mlen: u64, n: *u8, ic: u32, k: *u8) -> s32 #c_call;
}

#if CPU == .X64 {
    // Named here, and not as C.sodium_lib: the official compiler stops with an internal error on data from a library under another name.
    #if OS == .LINUX        sodium_archive :: #library,no_dll "../lib/linux-x64/libsodium";
    else #if OS == .MACOS   sodium_archive :: #library,no_dll "../lib/macos-x64/libsodium";
    else                    sodium_archive :: #library,no_dll "../lib/windows-x64/sodium";
    chacha20_ref: Chacha20_Implementation #elsewhere sodium_archive "crypto_stream_chacha20_ref_implementation";
    chacha20_avx2: Chacha20_Implementation #elsewhere sodium_archive "crypto_stream_chacha20_dolbeau_avx2_implementation";
    chacha20_ssse3: Chacha20_Implementation #elsewhere sodium_archive "crypto_stream_chacha20_dolbeau_ssse3_implementation";
}

Chacha20_Stream :: #type (c: *u8, clen: u64, n: *u8, k: *u8) -> s32 #c_call;

// The fastest of `rounds` timings of each of `fs` filling its own buffer. The functions take turns within each round,
// so a change in the CPU's clock speed partway through affects them all alike rather than favouring whichever ran in
// a fast stretch.
fastest_of_each :: (fs: [3] Chacha20_Stream, buffers: [3] [] u8, rounds := 15) -> [3] float64 {
    nonce: [8] u8;
    key: [32] u8;
    best: [3] float64 = .[1.0e9, 1.0e9, 1.0e9];
    for 1..rounds {
        for f, index: fs {
            start := seconds_since_init();
            f(buffers[index].data, cast(u64) buffers[index].count, nonce.data, key.data);
            best[index] = min(best[index], seconds_since_init() - start); // no NaN: the clock
        }
    }
    return best;
}

dispatch_uses_the_cpus_simd :: (t: *Test) {
    #if CPU != .X64 {
        skip(t, "the ChaCha20 SIMD implementations are x64 only; AES-GCM's choice on arm64 is checked below");
    } else {
        features := sodium_cpu_features();
        if !features.avx2 && !features.ssse3 {
            skip(t, "this CPU has neither AVX2 nor SSSE3, so libsodium rightly uses portable ChaCha20 code");
            return;
        }
        push_allocator(temp);
        size :: 8 * 1024 * 1024;
        dispatched := NewArray(size, u8);
        portable := NewArray(size, u8);
        simd := NewArray(size, u8);

        fast := chacha20_ssse3;
        if features.avx2 fast = chacha20_avx2;
        name := ifx features.avx2 then "AVX2" else "SSSE3";
        times := fastest_of_each(.[C.crypto_stream_chacha20, chacha20_ref.stream, fast.stream], .[dispatched, portable, simd]);
        t_dispatched, t_portable, t_simd := times[0], times[1], times[2];

        // All three give the same keystream.
        expect(constant_time_equal(dispatched, portable), "portable and dispatched ChaCha20 disagree");
        expect(constant_time_equal(simd, portable), tprint("% and portable ChaCha20 disagree", name));

        // The chosen one runs at the SIMD code's speed, well clear of the portable code's. On this machine's AVX2
        // the portable code takes several times as long; 1.5 leaves room for a noisy shared runner.
        log("ChaCha20 over 8 MiB: dispatched %ms, % %ms, portable %ms", t_dispatched * 1000, name, t_simd * 1000, t_portable * 1000);
        if !assert_that(t_portable, greater_than(1.5 * t_dispatched)) print("dispatched ChaCha20 (%s) isn't clearly faster than the portable code (%s): the % path wasn't chosen\n", t_dispatched, t_portable, name);
        if !assert_that(t_dispatched, less_than(1.3 * t_simd)) print("dispatched ChaCha20 (%s) is slower than the % code (%s)\n", t_dispatched, name, t_simd);
    }
} @test

// AES-256-GCM is offered only when the CPU has the instructions for it, so whether libsodium offers it shows whether
// its hardware AES path was built and detected.
aes_gcm_follows_the_cpu :: (t: *Test) {
    features := sodium_cpu_features();
    available := C.crypto_aead_aes256gcm_is_available() == 1;
    #if CPU == .X64 expect_equal(available, features.aesni && features.pclmul);
    else expect_equal(available, features.armcrypto);
    if !available {
        skip(t, "this CPU has no AES instructions, so libsodium rightly offers no AES-GCM");
        return;
    }
    // Then it works: the encryption of 16 zero bytes under a zero key and nonce, NIST's GCM test case 2 for AES-256
    // (from "The Galois/Counter Mode of Operation", test case 14).
    key: [32] u8;
    nonce: [12] u8;
    message: [16] u8;
    sealed: [32] u8;
    written: u64;
    expect_equal(C.crypto_aead_aes256gcm_encrypt(sealed.data, *written, message.data, 16, null, 0, null, nonce.data, key.data), 0);
    expect_equal(encode_hex(sealed,, temp), "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919");
} @test

// What this host offers, for the logs: CI's runners differ.
cpu_features_are_consistent :: (t: *Test) {
    f := sodium_cpu_features();
    log("CPU features: %", f);
    #if CPU == .X64 {
        expect(f.sse2, "every x64 CPU has SSE2");
        expect(!f.neon && !f.armcrypto);
        if f.avx2 expect(f.avx);
        if f.avx512f expect(f.avx2);
    } else {
        expect(f.neon, "every AArch64 CPU libsodium runs on has NEON");
        expect(!f.sse2 && !f.avx2);
    }
} @test
