// SPDX-License-Identifier: GPL-2.0-or-later
// Compares the port with Audacity's C++, case by case: jaic tools/compare.jai -o -exe .build/compare && .build/compare ORACLE_DIR WORK_DIR
// Needs the binaries from tools/oracle/build.jai. See AGREEMENT.md for what the columns mean. Not needed to use the module.
#import "Basic";
#import "File";
#import "Math";
#import "Process";
#import "String";
#import "staffpad-timestretch";
#load "../tests/cases.jai";

Diff :: struct {
    max: float64;
    rms: float64;
    different: int;
    length_a: int;
    length_b: int;
}

difference :: (a: [] float32, b: [] float32) -> Diff {
    d: Diff;
    d.length_a = a.count;
    d.length_b = b.count;
    n := min(a.count, b.count);
    total: float64 = 0;
    for i: 0..n - 1 {
        x := (cast(float64) a[i]) - (cast(float64) b[i]);
        if a[i] != b[i] d.different += 1;
        if !(x == x) {
            d.max = FLOAT64_INFINITY;
            continue;
        }
        if abs(x) > d.max d.max = abs(x);
        total += x * x;
    }
    if n d.rms = sqrt(total / cast(float64) n);
    return d;
}

// Compares magnitude spectra, frame by frame, ignoring phase: the error energy relative to the signal's, in dB.
spectral_difference_db :: (a: [] float32, b: [] float32, channels: int) -> float64 {
    SIZE :: 2048;
    frames := min(a.count, b.count) / channels;
    error: float64 = 0;
    energy: float64 = 0;
    re_a: [SIZE] float64;
    im_a: [SIZE] float64;
    re_b: [SIZE] float64;
    im_b: [SIZE] float64;
    position := 0;
    while position + SIZE <= frames {
        for i: 0..SIZE - 1 {
            w := 0.5 - 0.5 * cos(TAU64 * (cast(float64) i) / SIZE);
            re_a[i] = w * a[(position + i) * channels];
            re_b[i] = w * b[(position + i) * channels];
            im_a[i] = 0;
            im_b[i] = 0;
        }
        fft_64(re_a, im_a);
        fft_64(re_b, im_b);
        for i: 0..SIZE / 2 {
            ma := sqrt(re_a[i] * re_a[i] + im_a[i] * im_a[i]);
            mb := sqrt(re_b[i] * re_b[i] + im_b[i] * im_b[i]);
            error += (ma - mb) * (ma - mb);
            energy += ma * ma;
        }
        position += SIZE / 2;
    }
    if error == 0 || energy == 0 return -999;
    return 10 * log(error / energy) / log(cast(float64) 10);
}

fft_64 :: (re: [] float64, im: [] float64) {
    n := re.count;
    j := 0;
    for i: 1..n - 1 {
        bit := n >> 1;
        while j & bit {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            swap(*re[i], *re[j]);
            swap(*im[i], *im[j]);
        }
    }
    len := 2;
    while len <= n {
        angle := -TAU64 / cast(float64) len;
        for k: 0..len / 2 - 1 {
            wr := cos(angle * cast(float64) k);
            wi := sin(angle * cast(float64) k);
            s := 0;
            while s < n {
                u := s + k;
                v := u + len / 2;
                tr := re[v] * wr - im[v] * wi;
                ti := re[v] * wi + im[v] * wr;
                re[v] = re[u] - tr;
                im[v] = im[u] - ti;
                re[u] += tr;
                im[u] += ti;
                s += len;
            }
        }
        len *= 2;
    }
}

read_floats :: (path: string) -> [] float32 {
    data, ok := read_entire_file(path);
    if !ok return .[];
    out: [] float32;
    out.data = cast(*float32) data.data;
    out.count = data.count / size_of(float32);
    return out;
}

run_oracle :: (exe: string, c: Case, channels: int, in_path: string, out_path: string, frames: int) -> bool {
    args: [..] string;
    array_add(*args, exe);
    number :: (v: float64) -> string {
        return tprint("%", formatFloat(v, trailing_width = 17, zero_removal = .NO));
    }
    if c.mode == {
        case .STRETCH;
            array_add(*args, "wrapper", in_path, out_path, tprint("%", channels), tprint("%", c.rate), number(c.time), number(c.pitch), ifx c.formants then "1" else "0", tprint("%", output_frames(frames, c.time)), tprint("%", c.block));
        case .CORE; #through;
        case .RESET;
            array_add(*args, ifx c.mode == .CORE then "core" else "reset", in_path, out_path, tprint("%", channels), tprint("%", c.fft_size), number(c.time), number(c.pitch), ifx c.imaging then "1" else "0", tprint("%", c.block));
        case .DYNAMIC;
            array_add(*args, "dynamic", in_path, out_path, tprint("%", channels), tprint("%", c.fft_size), number(c.time), number(c.pitch), ifx c.imaging then "1" else "0", tprint("%", c.block), number(c.time2), number(c.pitch2));
        case .PITCH_SHIFT;
            array_add(*args, "pitchshift", in_path, out_path, tprint("%", channels), tprint("%", c.fft_size), number(c.pitch), tprint("%", c.block));
    }
    result := run_command(..args);
    return result.type == .EXITED && result.exit_code == 0;
}

show :: (d: Diff) -> string {
    if d.length_a != d.length_b return tprint("LENGTH %/%", d.length_a, d.length_b);
    return tprint("%/%/%", formatFloat(d.max, trailing_width = 2, mode = .SCIENTIFIC), formatFloat(d.rms, trailing_width = 2, mode = .SCIENTIFIC), d.different);
}

main :: () {
    args := get_command_line_arguments();
    if args.count < 3 {
        print("usage: compare ORACLE_DIR WORK_DIR\n");
        exit(2);
    }
    oracle_dir := args[1];
    work := args[2];

    print("max/rms/differing-samples. shim = oracle with the port's sin/cos/atan2/exp2, so 0/0/0 means bit-exact.\n");
    print("spec = magnitude spectrum error, dB relative to the signal, which ignores phase. bits = bit-level differences.\n");
    print("case | port-vs-shim bits | port-vs-oracle spec | stock oracle vs its own builds: shim, sse (MSVC path), nosimd\n");
    worst_spec: float64 = -999;
    worst_spec_sse: float64 = -999;
    worst_energy: float64 = 0;
    worst_stock: float64 = 0;
    worst_shim: float64 = 0;
    worst_variant: float64 = 0;
    worst_relative: float64 = 0;
    failures := 0;
    for c: CASES {
        auto_release_temp();
        input, channels := make_signal(c.signal, c.frames, c.rate);
        in_path := tprint("%/in.f32", work);
        in_bytes: string;
        in_bytes.data = cast(*u8) input.data;
        in_bytes.count = input.count * 4;
        write_entire_file(in_path, in_bytes);

        run :: (name: string, c: Case, channels: int, in_path: string, frames: int, oracle_dir: string, work: string) -> [] float32 {
            path := tprint("%/out_%.f32", work, name);
            if !run_oracle(tprint("%/%", oracle_dir, name), c, channels, in_path, path, frames) {
                print("oracle % failed on %\n", name, case_name(c));
                exit(1);
            }
            return read_floats(path);
        }
        frames := input.count / channels;
        stock := run("oracle", c, channels, in_path, frames, oracle_dir, work);
        shim := run("oracle_shim", c, channels, in_path, frames, oracle_dir, work);
        sse := run("oracle_sse", c, channels, in_path, frames, oracle_dir, work);
        nosimd := run("oracle_nosimd", c, channels, in_path, frames, oracle_dir, work);
        port := run_case(c, input, channels);

        a := difference(port, shim);
        b := difference(port, stock);
        c1 := difference(stock, shim);
        c2 := difference(stock, sse);
        c3 := difference(stock, nosimd);
        if a.max > worst_shim worst_shim = a.max;
        if b.max > worst_stock worst_stock = b.max;
        for d: Diff.[c1, c2, c3] if d.max > worst_variant worst_variant = d.max;
        if a.length_a != a.length_b || a.different failures += 1;
        bit_differences := 0;
        for i: 0..min(port.count, shim.count) - 1 {
            if (cast(*u32) *port[i]).* != (cast(*u32) *shim[i]).* bit_differences += 1;
        }
        spec := spectral_difference_db(port, stock, channels);
        spec_sse := spectral_difference_db(stock, sse, channels);
        if spec > worst_spec worst_spec = spec;
        if spec_sse > worst_spec_sse worst_spec_sse = spec_sse;
        rms_port := rms(port);
        rms_stock := rms(stock);
        relative_energy := ifx rms_stock > 0 then abs(rms_port - rms_stock) / rms_stock else 0;
        if relative_energy > worst_energy worst_energy = relative_energy;
        print("% | %/% bits=% | stock % spec=%dB rms=% | sse % spec=%dB | nosimd %\n", case_name(c), a.max, a.rms, bit_differences, show(b), formatFloat(spec, trailing_width = 1), formatFloat(relative_energy, trailing_width = 8, mode = .SCIENTIFIC), show(c2), formatFloat(spec_sse, trailing_width = 1), show(c3));
    }
    print("\nworst max: port vs shim %, port vs oracle %, oracle vs its own builds %\n", worst_shim, worst_stock, worst_variant);
    print("worst spectral error: port vs oracle %dB; oracle vs its own MSVC path %dB. worst relative RMS change %\n", formatFloat(worst_spec, trailing_width = 1), formatFloat(worst_spec_sse, trailing_width = 1), worst_energy);
    print("cases not bit-exact against the shim oracle: %\n", failures);
}
