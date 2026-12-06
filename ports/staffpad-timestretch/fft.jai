// SPDX-License-Identifier: GPL-2.0-or-later
// A port of the real-transform path of PFFFT, as Audacity's StaffPad code uses it.
//
// PFFFT runs FFTPACK's real transform across four lanes and then combines the lanes. This keeps that structure and its
// exact order of operations, with `V4` standing in for an SSE or NEON register: there are no cross-lane shortcuts and
// no fused multiply-adds, so the rounding is the same as PFFFT's SSE build. Only radix 2 and 4 are here, because the
// stretcher only uses power-of-two sizes; PFFFT's radix 3 and 5, its complex transform and its convolution aren't.
//
// Copyright (c) 2013 Julien Pommier, (c) 2020 Hayati Ayguen. Based on FFTPACKv4 by Paul Swarztrauber, NCAR.
// Covered by the FFTPACK license reproduced in NOTICE.

#scope_module

// Four float32 lanes. Leave these operations free of anything but the plain per-lane arithmetic.
V4 :: struct {
    a, b, c, d: float32;
}

operator + :: inline (x: V4, y: V4) -> V4 #no_context {
    return .{ x.a + y.a, x.b + y.b, x.c + y.c, x.d + y.d };
}

operator - :: inline (x: V4, y: V4) -> V4 #no_context {
    return .{ x.a - y.a, x.b - y.b, x.c - y.c, x.d - y.d };
}

operator * :: inline (x: V4, y: V4) -> V4 #no_context {
    return .{ x.a * y.a, x.b * y.b, x.c * y.c, x.d * y.d };
}

scaled :: inline (f: float32, v: V4) -> V4 #no_context {
    return .{ f * v.a, f * v.b, f * v.c, f * v.d };
}

complex_multiply :: inline (ar: *V4, ai: *V4, br: V4, bi: V4) #no_context {
    tmp := ar.* * bi;
    ar.* = ar.* * br;
    ar.* = ar.* - ai.* * bi;
    ai.* = ai.* * br;
    ai.* = ai.* + tmp;
}

complex_multiply_conjugate :: inline (ar: *V4, ai: *V4, br: V4, bi: V4) #no_context {
    tmp := ar.* * bi;
    ar.* = ar.* * br;
    ar.* = ar.* + ai.* * bi;
    ai.* = ai.* * br;
    ai.* = ai.* - tmp;
}

splat :: inline (f: float32) -> V4 #no_context {
    return .{ f, f, f, f };
}

interleave :: inline (x: V4, y: V4) -> V4, V4 #no_context {
    return .{ x.a, y.a, x.b, y.b }, .{ x.c, y.c, x.d, y.d };
}

uninterleave :: inline (x: V4, y: V4) -> V4, V4 #no_context {
    return .{ x.a, x.c, y.a, y.c }, .{ x.b, x.d, y.b, y.d };
}

swap_high_low :: inline (x: V4, y: V4) -> V4 #no_context {
    return .{ y.a, y.b, x.c, x.d };
}

transpose :: inline (x0: *V4, x1: *V4, x2: *V4, x3: *V4) #no_context {
    a := x0.*;
    b := x1.*;
    c := x2.*;
    d := x3.*;
    x0.* = .{ a.a, b.a, c.a, d.a };
    x1.* = .{ a.b, b.b, c.b, d.b };
    x2.* = .{ a.c, b.c, c.c, d.c };
    x3.* = .{ a.d, b.d, c.d, d.d };
}

// A transform of one size. The scratch space means a plan can't be shared between threads.
Fft :: struct {
    size: int; // N, in real samples
    vectors: int; // N / 8: "Ncvec", the number of complex V4s
    finalize_twiddles: *V4;
    twiddles: *float32;
    scratch: *V4;
    factors: [16] s32; // FFTPACK's ifac: [N/4, factor count, factors...]
}

fft_scratch_bytes :: (size: int) -> int {
    vectors := size / 8;
    return size_of(V4) * (2 * vectors * 3 / 4) // finalize twiddles
         + size_of(float32) * 2 * vectors * 4 / 4 // twiddles
         + size_of(V4) * 2 * vectors; // scratch
}

// Plans a transform of `size`, a power of two of at least 32, using memory of `fft_scratch_bytes(size)` at `memory`.
fft_init :: (fft: *Fft, size: int, memory: *void) {
    PI_F :: cast(float32) 3.14159265358979323846;

    fft.size = size;
    fft.vectors = size / 8;
    n_vectors := fft.vectors;

    fft.finalize_twiddles = memory;
    fft.twiddles = cast(*float32) (fft.finalize_twiddles + 2 * n_vectors * 3 / 4);
    fft.scratch = cast(*V4) (fft.twiddles + 2 * n_vectors * 4 / 4);

    e := cast(*float32) fft.finalize_twiddles;
    for k: 0..n_vectors - 1 {
        i := k / 4;
        j := k % 4;
        for m: 0..2 {
            // Each step rounds to float32, as in `-2*(float)M_PI*(m+1)*k / N`.
            A: float32 = -2 * PI_F;
            A *= cast(float32) (m + 1);
            A *= cast(float32) k;
            A /= cast(float32) size;
            s, c := sin_cos(A);
            e[(2 * (i * 3 + m) + 0) * 4 + j] = c;
            e[(2 * (i * 3 + m) + 1) * 4 + j] = s;
        }
    }
    init_real_twiddles(size / 4, fft.twiddles, *fft.factors);
}

// In: N real samples. Out: N floats [DC, Nyquist, re1, im1, re2, im2, ...]. `input` and `output` must differ.
fft_forward :: (fft: *Fft, input: *float32, output: *float32) #no_context {
    transform(fft, cast(*V4) input, cast(*V4) output, true);
}

// The inverse of `fft_forward`, unnormalized: it scales by N. `input` and `output` may be the same.
fft_backward :: (fft: *Fft, input: *float32, output: *float32) #no_context {
    transform(fft, cast(*V4) input, cast(*V4) output, false);
}

#scope_file

init_real_twiddles :: (n: int, wa: *float32, ifac: *[16] s32) {
    PI_F :: cast(float32) 3.14159265358979323846;

    // decompose() with FFTPACK's trial order: 4s first, then a lone 2 moved to the front.
    nl := n;
    nf := 0;
    while nl % 4 == 0 {
        ifac.*[2 + nf] = 4;
        nf += 1;
        nl /= 4;
    }
    if nl == 2 {
        ib := nf + 1;
        while ib >= 2 {
            ifac.*[ib + 1] = ifac.*[ib];
            ib -= 1;
        }
        ifac.*[2] = 2;
        nf += 1;
    }
    ifac.*[0] = cast(s32) n;
    ifac.*[1] = cast(s32) nf;

    argh: float32 = (2 * PI_F) / (cast(float32) n);
    is := 0;
    l1 := 1;
    for k1: 1..nf - 1 {
        ip := cast(int) ifac.*[k1 + 1];
        ld := 0;
        l2 := l1 * ip;
        ido := n / l2;
        for j: 1..ip - 1 {
            i := is;
            fi := 0;
            ld += l1;
            argld := (cast(float32) ld) * argh;
            ii := 3;
            while ii <= ido {
                i += 2;
                fi += 1;
                s, c := sin_cos((cast(float32) fi) * argld);
                wa[i - 2] = c;
                wa[i - 1] = s;
                ii += 2;
            }
            is += ido;
        }
        l1 = l2;
    }
}

radf2 :: (ido: int, l1: int, cc: *V4, ch: *V4, wa1: *float32) #no_context {
    l1ido := l1 * ido;
    k := 0;
    while k < l1ido {
        a := cc[k];
        b := cc[k + l1ido];
        ch[2 * k] = a + b;
        ch[2 * (k + ido) - 1] = a - b;
        k += ido;
    }
    if ido < 2 return;
    if ido != 2 {
        k = 0;
        while k < l1ido {
            i := 2;
            while i < ido {
                tr2 := cc[i - 1 + k + l1ido];
                ti2 := cc[i + k + l1ido];
                br := cc[i - 1 + k];
                bi := cc[i + k];
                complex_multiply_conjugate(*tr2, *ti2, splat(wa1[i - 2]), splat(wa1[i - 1]));
                ch[i + 2 * k] = bi + ti2;
                ch[2 * (k + ido) - i] = ti2 - bi;
                ch[i - 1 + 2 * k] = br + tr2;
                ch[2 * (k + ido) - i - 1] = br - tr2;
                i += 2;
            }
            k += ido;
        }
        if ido % 2 == 1 return;
    }
    k = 0;
    while k < l1ido {
        ch[2 * k + ido] = scaled(-1.0, cc[ido - 1 + k + l1ido]);
        ch[2 * k + ido - 1] = cc[k + ido - 1];
        k += ido;
    }
}

radb2 :: (ido: int, l1: int, cc: *V4, ch: *V4, wa1: *float32) #no_context {
    l1ido := l1 * ido;
    k := 0;
    while k < l1ido {
        a := cc[2 * k];
        b := cc[2 * (k + ido) - 1];
        ch[k] = a + b;
        ch[k + l1ido] = a - b;
        k += ido;
    }
    if ido < 2 return;
    if ido != 2 {
        k = 0;
        while k < l1ido {
            i := 2;
            while i < ido {
                a := cc[i - 1 + 2 * k];
                b := cc[2 * (k + ido) - i - 1];
                c := cc[i + 0 + 2 * k];
                d := cc[2 * (k + ido) - i + 0];
                ch[i - 1 + k] = a + b;
                tr2 := a - b;
                ch[i + 0 + k] = c - d;
                ti2 := c + d;
                complex_multiply(*tr2, *ti2, splat(wa1[i - 2]), splat(wa1[i - 1]));
                ch[i - 1 + k + l1ido] = tr2;
                ch[i + 0 + k + l1ido] = ti2;
                i += 2;
            }
            k += ido;
        }
        if ido % 2 == 1 return;
    }
    k = 0;
    while k < l1ido {
        a := cc[2 * k + ido - 1];
        b := cc[2 * k + ido];
        ch[k + ido - 1] = a + a;
        ch[k + ido - 1 + l1ido] = scaled(-2.0, b);
        k += ido;
    }
}

radf4 :: (ido: int, l1: int, cc: *V4, ch: *V4, wa1: *float32, wa2: *float32, wa3: *float32) #no_context {
    MINUS_HSQT2 :: cast(float32) -0.7071067811865475;
    l1ido := l1 * ido;
    {
        c := cc;
        h := ch;
        c_end := cc + l1ido;
        while c < c_end {
            a0 := c[0];
            a1 := c[l1ido];
            a2 := c[2 * l1ido];
            a3 := c[3 * l1ido];
            tr1 := a1 + a3;
            tr2 := a0 + a2;
            h[2 * ido - 1] = a0 - a2;
            h[2 * ido] = a3 - a1;
            h[0] = tr1 + tr2;
            h[4 * ido - 1] = tr2 - tr1;
            c += ido;
            h += 4 * ido;
        }
    }
    if ido < 2 return;
    if ido != 2 {
        k := 0;
        while k < l1ido {
            pc := cc + 1 + k;
            i := 2;
            while i < ido {
                ic := ido - i;

                cr2 := pc[1 * l1ido + 0];
                ci2 := pc[1 * l1ido + 1];
                complex_multiply_conjugate(*cr2, *ci2, splat(wa1[i - 2]), splat(wa1[i - 1]));

                cr3 := pc[2 * l1ido + 0];
                ci3 := pc[2 * l1ido + 1];
                complex_multiply_conjugate(*cr3, *ci3, splat(wa2[i - 2]), splat(wa2[i - 1]));

                cr4 := pc[3 * l1ido];
                ci4 := pc[3 * l1ido + 1];
                complex_multiply_conjugate(*cr4, *ci4, splat(wa3[i - 2]), splat(wa3[i - 1]));

                tr1 := cr2 + cr4;
                tr4 := cr4 - cr2;
                tr2 := pc[0] + cr3;
                tr3 := pc[0] - cr3;
                ch[i - 1 + 4 * k] = tr1 + tr2;
                ch[ic - 1 + 4 * k + 3 * ido] = tr2 - tr1;
                ti1 := ci2 + ci4;
                ti4 := ci2 - ci4;
                ch[i - 1 + 4 * k + 2 * ido] = ti4 + tr3;
                ch[ic - 1 + 4 * k + 1 * ido] = tr3 - ti4;
                ti2 := pc[1] + ci3;
                ti3 := pc[1] - ci3;
                ch[i + 4 * k] = ti1 + ti2;
                ch[ic + 4 * k + 3 * ido] = ti1 - ti2;
                ch[i + 4 * k + 2 * ido] = tr4 + ti3;
                ch[ic + 4 * k + 1 * ido] = tr4 - ti3;

                i += 2;
                pc += 2;
            }
            k += ido;
        }
        if ido % 2 == 1 return;
    }
    k := 0;
    while k < l1ido {
        a := cc[ido - 1 + k + l1ido];
        b := cc[ido - 1 + k + 3 * l1ido];
        c := cc[ido - 1 + k];
        d := cc[ido - 1 + k + 2 * l1ido];
        ti1 := scaled(MINUS_HSQT2, a + b);
        tr1 := scaled(MINUS_HSQT2, b - a);
        ch[ido - 1 + 4 * k] = tr1 + c;
        ch[ido - 1 + 4 * k + 2 * ido] = c - tr1;
        ch[4 * k + 1 * ido] = ti1 - d;
        ch[4 * k + 3 * ido] = ti1 + d;
        k += ido;
    }
}

radb4 :: (ido: int, l1: int, cc: *V4, ch: *V4, wa1: *float32, wa2: *float32, wa3: *float32) #no_context {
    MINUS_SQRT2 :: cast(float32) -1.414213562373095;
    l1ido := l1 * ido;
    {
        c_ := cc;
        h := ch;
        h_end := ch + l1ido;
        while h < h_end {
            a := c_[0];
            b := c_[4 * ido - 1];
            c := c_[2 * ido];
            d := c_[2 * ido - 1];
            tr3 := scaled(2.0, d);
            tr2 := a + b;
            tr1 := a - b;
            tr4 := scaled(2.0, c);
            h[0 * l1ido] = tr2 + tr3;
            h[2 * l1ido] = tr2 - tr3;
            h[1 * l1ido] = tr1 - tr4;
            h[3 * l1ido] = tr1 + tr4;
            c_ += 4 * ido;
            h += ido;
        }
    }
    if ido < 2 return;
    if ido != 2 {
        k := 0;
        while k < l1ido {
            pc := cc - 1 + 4 * k;
            ph := ch + k + 1;
            i := 2;
            while i < ido {
                tr1 := pc[i] - pc[4 * ido - i];
                tr2 := pc[i] + pc[4 * ido - i];
                ti4 := pc[2 * ido + i] - pc[2 * ido - i];
                tr3 := pc[2 * ido + i] + pc[2 * ido - i];
                ph[0] = tr2 + tr3;
                cr3 := tr2 - tr3;

                ti3 := pc[2 * ido + i + 1] - pc[2 * ido - i + 1];
                tr4 := pc[2 * ido + i + 1] + pc[2 * ido - i + 1];
                cr2 := tr1 - tr4;
                cr4 := tr1 + tr4;

                ti1 := pc[i + 1] + pc[4 * ido - i + 1];
                ti2 := pc[i + 1] - pc[4 * ido - i + 1];

                ph[1] = ti2 + ti3;
                ph += l1ido;
                ci3 := ti2 - ti3;
                ci2 := ti1 + ti4;
                ci4 := ti1 - ti4;
                complex_multiply(*cr2, *ci2, splat(wa1[i - 2]), splat(wa1[i - 1]));
                ph[0] = cr2;
                ph[1] = ci2;
                ph += l1ido;
                complex_multiply(*cr3, *ci3, splat(wa2[i - 2]), splat(wa2[i - 1]));
                ph[0] = cr3;
                ph[1] = ci3;
                ph += l1ido;
                complex_multiply(*cr4, *ci4, splat(wa3[i - 2]), splat(wa3[i - 1]));
                ph[0] = cr4;
                ph[1] = ci4;
                ph = ph - 3 * l1ido + 2;
                i += 2;
            }
            k += ido;
        }
        if ido % 2 == 1 return;
    }
    k := 0;
    while k < l1ido {
        i0 := 4 * k + ido;
        c := cc[i0 - 1];
        d := cc[i0 + 2 * ido - 1];
        a := cc[i0 + 0];
        b := cc[i0 + 2 * ido + 0];
        tr1 := c - d;
        tr2 := c + d;
        ti1 := b + a;
        ti2 := b - a;
        ch[ido - 1 + k + 0 * l1ido] = tr2 + tr2;
        ch[ido - 1 + k + 1 * l1ido] = scaled(MINUS_SQRT2, ti1 - tr1);
        ch[ido - 1 + k + 2 * l1ido] = ti2 + ti2;
        ch[ido - 1 + k + 3 * l1ido] = scaled(MINUS_SQRT2, ti1 + tr1);
        k += ido;
    }
}

real_forward_passes :: (n: int, input: *V4, work1: *V4, work2: *V4, wa: *float32, ifac: *[16] s32) -> *V4 #no_context {
    in := input;
    out := ifx in == work2 then work1 else work2;
    nf := cast(int) ifac.*[1];
    l2 := n;
    iw := n - 1;
    for k1: 1..nf {
        kh := nf - k1;
        ip := cast(int) ifac.*[kh + 2];
        l1 := l2 / ip;
        ido := n / l2;
        iw -= (ip - 1) * ido;
        if ip == 4 {
            ix2 := iw + ido;
            ix3 := ix2 + ido;
            radf4(ido, l1, in, out, wa + iw, wa + ix2, wa + ix3);
        } else {
            radf2(ido, l1, in, out, wa + iw);
        }
        l2 = l1;
        if out == work2 {
            out = work1;
            in = work2;
        } else {
            out = work2;
            in = work1;
        }
    }
    return in;
}

real_backward_passes :: (n: int, input: *V4, work1: *V4, work2: *V4, wa: *float32, ifac: *[16] s32) -> *V4 #no_context {
    in := input;
    out := ifx in == work2 then work1 else work2;
    nf := cast(int) ifac.*[1];
    l1 := 1;
    iw := 0;
    for k1: 1..nf {
        ip := cast(int) ifac.*[k1 + 1];
        l2 := ip * l1;
        ido := n / l2;
        if ip == 4 {
            ix2 := iw + ido;
            ix3 := ix2 + ido;
            radb4(ido, l1, in, out, wa + iw, wa + ix2, wa + ix3);
        } else {
            radb2(ido, l1, in, out, wa + iw);
        }
        l1 = l2;
        iw += (ip - 1) * ido;
        if out == work2 {
            out = work1;
            in = work2;
        } else {
            out = work2;
            in = work1;
        }
    }
    return in;
}

// [0 0 1 2 3 4 5 6 7 8] -> [0 8 7 6 5 4 3 2 1]
reversed_copy :: (n: int, input: *V4, stride: int, output: *V4) #no_context {
    in := input;
    out := output;
    g0, g1 := interleave(in[0], in[1]);
    in += stride;
    out -= 1;
    out.* = swap_high_low(g0, g1);
    for k: 1..n - 1 {
        h0, h1 := interleave(in[0], in[1]);
        in += stride;
        out -= 1;
        out.* = swap_high_low(g1, h0);
        out -= 1;
        out.* = swap_high_low(h0, h1);
        g1 = h1;
    }
    out -= 1;
    out.* = swap_high_low(g1, g0);
}

unreversed_copy :: (n: int, input: *V4, output: *V4, stride: int) #no_context {
    in := input;
    out := output;
    g0 := in[0];
    g1 := g0;
    in += 1;
    for k: 1..n - 1 {
        h0 := in[0];
        h1 := in[1];
        in += 2;
        g1 = swap_high_low(g1, h0);
        h0 = swap_high_low(h0, h1);
        out[0], out[1] = uninterleave(h0, g1);
        out += stride;
        g1 = h1;
    }
    h0 := in[0];
    h1 := g0;
    g1 = swap_high_low(g1, h0);
    h0 = swap_high_low(h0, h1);
    out[0], out[1] = uninterleave(h0, g1);
}

reorder :: (fft: *Fft, in: *V4, out: *V4, forward: bool) #no_context {
    N := fft.size;
    dk := N / 32;
    if forward {
        for k: 0..dk - 1 {
            out[2 * (0 * dk + k) + 0], out[2 * (0 * dk + k) + 1] = interleave(in[k * 8 + 0], in[k * 8 + 1]);
            out[2 * (2 * dk + k) + 0], out[2 * (2 * dk + k) + 1] = interleave(in[k * 8 + 4], in[k * 8 + 5]);
        }
        reversed_copy(dk, in + 2, 8, out + N / 8);
        reversed_copy(dk, in + 6, 8, out + N / 4);
    } else {
        for k: 0..dk - 1 {
            out[k * 8 + 0], out[k * 8 + 1] = uninterleave(in[2 * (0 * dk + k) + 0], in[2 * (0 * dk + k) + 1]);
            out[k * 8 + 4], out[k * 8 + 5] = uninterleave(in[2 * (2 * dk + k) + 0], in[2 * (2 * dk + k) + 1]);
        }
        unreversed_copy(dk, in + N / 16, out + N / 4 - 6, -8);
        unreversed_copy(dk, in + 3 * N / 16, out + N / 4 - 2, -8);
    }
}

real_finalize_4x4 :: inline (in0: *V4, in1: *V4, in: *V4, e: *V4, out: *V4) #no_context {
    r0 := in0.*;
    i0 := in1.*;
    r1 := in[0];
    i1 := in[1];
    r2 := in[2];
    i2 := in[3];
    r3 := in[4];
    i3 := in[5];
    transpose(*r0, *r1, *r2, *r3);
    transpose(*i0, *i1, *i2, *i3);

    complex_multiply(*r1, *i1, e[0], e[1]);
    complex_multiply(*r2, *i2, e[2], e[3]);
    complex_multiply(*r3, *i3, e[4], e[5]);

    sr0 := r0 + r2;
    dr0 := r0 - r2;
    sr1 := r1 + r3;
    dr1 := r3 - r1;
    si0 := i0 + i2;
    di0 := i0 - i2;
    si1 := i1 + i3;
    di1 := i3 - i1;

    r0 = sr0 + sr1;
    r3 = sr0 - sr1;
    i0 = si0 + si1;
    i3 = si1 - si0;
    r1 = dr0 + di1;
    r2 = dr0 - di1;
    i1 = dr1 - di0;
    i2 = dr1 + di0;

    out[0] = r0;
    out[1] = i0;
    out[2] = r1;
    out[3] = i1;
    out[4] = r2;
    out[5] = i2;
    out[6] = r3;
    out[7] = i3;
}

real_finalize :: (vectors: int, in: *V4, out: *V4, e: *V4) #no_context {
    S :: (cast(float32) 1.41421356237309504880) / 2;
    dk := vectors / 4;
    save := in[7];
    zero: V4;
    cr := in[0];
    ci := in[vectors * 2 - 1];
    real_finalize_4x4(*zero, *zero, in + 1, e, out);

    xr0 := (cr.a + cr.c) + (cr.b + cr.d);
    out[0].a = xr0;
    xi0 := (cr.a + cr.c) - (cr.b + cr.d);
    out[1].a = xi0;
    xr2 := (cr.a - cr.c);
    out[4].a = xr2;
    xi2 := (cr.d - cr.b);
    out[5].a = xi2;
    xr1 := ci.a + S * (ci.b - ci.d);
    out[2].a = xr1;
    xi1 := -ci.c - S * (ci.b + ci.d);
    out[3].a = xi1;
    xr3 := ci.a - S * (ci.b - ci.d);
    out[6].a = xr3;
    xi3 := ci.c - S * (ci.b + ci.d);
    out[7].a = xi3;

    for k: 1..dk - 1 {
        save_next := in[8 * k + 7];
        real_finalize_4x4(*save, *in[8 * k + 0], in + 8 * k + 1, e + k * 6, out + k * 8);
        save = save_next;
    }
}

real_preprocess_4x4 :: inline (in: *V4, e: *V4, output: *V4, first: bool) #no_context {
    r0 := in[0];
    i0 := in[1];
    r1 := in[2];
    i1 := in[3];
    r2 := in[4];
    i2 := in[5];
    r3 := in[6];
    i3 := in[7];

    sr0 := r0 + r3;
    dr0 := r0 - r3;
    sr1 := r1 + r2;
    dr1 := r1 - r2;
    si0 := i0 + i3;
    di0 := i0 - i3;
    si1 := i1 + i2;
    di1 := i1 - i2;

    r0 = sr0 + sr1;
    r2 = sr0 - sr1;
    r1 = dr0 - si1;
    r3 = dr0 + si1;
    i0 = di0 - di1;
    i2 = di0 + di1;
    i1 = si0 - dr1;
    i3 = si0 + dr1;

    complex_multiply_conjugate(*r1, *i1, e[0], e[1]);
    complex_multiply_conjugate(*r2, *i2, e[2], e[3]);
    complex_multiply_conjugate(*r3, *i3, e[4], e[5]);

    transpose(*r0, *r1, *r2, *r3);
    transpose(*i0, *i1, *i2, *i3);

    out := output;
    if !first {
        out[0] = r0;
        out[1] = i0;
        out += 2;
    }
    out[0] = r1;
    out[1] = i1;
    out[2] = r2;
    out[3] = i2;
    out[4] = r3;
    out[5] = i3;
}

real_preprocess :: (vectors: int, in: *V4, out: *V4, e: *V4) #no_context {
    S :: cast(float32) 1.41421356237309504880;
    dk := vectors / 4;
    xr: [4] float32;
    xi: [4] float32;
    in_floats := cast(*float32) in;
    for k: 0..3 {
        xr[k] = in_floats[8 * k];
        xi[k] = in_floats[8 * k + 4];
    }

    real_preprocess_4x4(in, e, out + 1, true);
    for k: 1..dk - 1 {
        real_preprocess_4x4(in + 8 * k, e + k * 6, out - 1 + k * 8, false);
    }

    cr0 := (xr[0] + xi[0]) + 2 * xr[2];
    cr1 := (xr[0] - xi[0]) - 2 * xi[2];
    cr2 := (xr[0] + xi[0]) - 2 * xr[2];
    cr3 := (xr[0] - xi[0]) + 2 * xi[2];
    out[0] = .{ cr0, cr1, cr2, cr3 };
    ci0 := 2 * (xr[1] + xr[3]);
    ci1 := S * (xr[1] - xr[3]) - S * (xi[1] + xi[3]);
    ci2 := 2 * (xi[3] - xi[1]);
    ci3 := -S * (xr[1] - xr[3]) - S * (xi[1] + xi[3]);
    out[2 * vectors - 1] = .{ ci0, ci1, ci2, ci3 };
}

transform :: (fft: *Fft, input: *V4, output: *V4, forward: bool) #no_context {
    vectors := fft.vectors;
    nf_odd := (fft.factors[1] & 1) != 0;
    buff: [2] *V4 = .[output, fft.scratch];
    // Which buffer each pass starts from, so that the result lands in `output` with no extra copy where possible.
    ib := ifx nf_odd then 0 else 1;
    wa := fft.twiddles;
    e := fft.finalize_twiddles;

    if forward {
        ib = 1 - ib;
        result := real_forward_passes(vectors * 2, input, buff[ib], buff[1 - ib], wa, *fft.factors);
        ib = ifx result == buff[0] then 0 else 1;
        real_finalize(vectors, buff[ib], buff[1 - ib], e);
        reorder(fft, buff[1 - ib], buff[ib], true);
    } else {
        in := input;
        if in == buff[ib] ib = 1 - ib; // happens when input == output
        reorder(fft, in, buff[ib], false);
        in = buff[ib];
        ib = 1 - ib;
        real_preprocess(vectors, in, buff[ib], e);
        result := real_backward_passes(vectors * 2, buff[ib], buff[0], buff[1], wa, *fft.factors);
        ib = ifx result == buff[0] then 0 else 1;
    }

    if buff[ib] != output {
        // Only when input == output.
        for k: 0..vectors - 1 {
            a := buff[ib][2 * k];
            b := buff[ib][2 * k + 1];
            output[2 * k] = a;
            output[2 * k + 1] = b;
        }
    }
}
