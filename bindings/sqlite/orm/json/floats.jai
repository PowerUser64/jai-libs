// Floats to and from decimal, exactly: the shortest text that reads back as the same bits, and the nearest float to any text.
//
// Two procedures here are ports, made from memory of the originals. They follow them step by step, with their constants:
//   - `shortest_decimal`, with `times_power` and the floor_log procedures, is `ToDecimal64` of Drachennest's schubfach_64.cc
//     (https://github.com/abolz/Drachennest), Copyright 2020 Alexander Bolz, under the Boost Software License 1.0: see
//     `vendor/licenses/drachennest-BSL-1.0.txt`. The algorithm is Raffaello Giulietti's, "The Schubfach way to render doubles".
//   - `nearest_float` is `compute_float` of fast_float's decimal_to_binary.h (https://github.com/fastfloat/fast_float), Copyright (c) 2021
//     The fast_float authors, used under the Boost Software License 1.0, one of the three it offers: see `vendor/licenses/fast_float-BSL-1.0.txt`. The algorithm is Michael Eisel's and Daniel
//     Lemire's, "Number parsing at a gigabyte per second".
// They share the table in `powers.jai`, which was computed from its definition, the one fast_float's table has too. The rest, with the exact
// integers for the few texts of more than 19 digits that the second can't settle, is our own.

#scope_module

write_float :: (w: *Json_Writer, value: $F) {
    #if size_of(F) == 8 {
        bits := (cast(*u64) *value).*;
        MANTISSA :: 52;
        EXPONENTS :: 0x7ff;
    } else {
        bits := cast(u64) (cast(*u32) *value).*;
        MANTISSA :: 23;
        EXPONENTS :: 0xff;
    }
    fraction := bits & (((cast(u64) 1) << MANTISSA) - 1);
    exponent := cast(int) ((bits >> MANTISSA) & EXPONENTS);
    negative := (bits >> (size_of(F) * 8 - 1)) != 0;
    if exponent == EXPONENTS {
        if fraction append_text(w, "null"); else write_failed(w, "infinity has no form in JSON");
        return;
    }
    if negative append_text(w, "-");
    if !exponent && !fraction {
        append_text(w, "0.0");
        return;
    }

    // value = c * 2^q
    c := fraction;
    q := 1 - (EXPONENTS / 2) - MANTISSA;
    if exponent {
        c |= (cast(u64) 1) << MANTISSA;
        q += exponent - 1;
    }
    digits, power := shortest_decimal(c, q, !fraction && exponent > 1);
    while digits % 10 == 0 {
        digits /= 10;
        power += 1;
    }
    write_decimal(w, digits, power);
}

// The shortest decimal between the halfway points around c * 2^q, and the nearest to it of those.
// `uneven`: the float below is half as far away as the one above, at a power of two.
shortest_decimal :: (c: u64, q: int, uneven: bool) -> digits: u64, power: int {
    // Everything times four, so that the halfway points are whole. They count as inside when c is even, as ties round to even.
    k := ifx uneven then floor_log10_three_quarters_pow2(q) else floor_log10_pow2(q);
    shift := q + floor_log2_pow10(-k) + 1;
    high, low := power_of_ten(-k);
    // Schubfach needs the power rounded up. That's how the table has the negative ones, and up to 10^55 they're exact.
    if -k > 55 {
        low += 1;
        if !low high += 1;
    }
    below := times_power(high, low, (4 * c - ifx uneven then cast(u64) 1 else 2) << shift);
    here  := times_power(high, low, (4 * c) << shift);
    above := times_power(high, low, (4 * c + 2) << shift);
    if c & 1 {
        below += 1;
        above -= 1;
    }

    s := here / 4;
    if s >= 10 {
        // With one digit less.
        tens := s / 10;
        under := below <= 40 * tens;
        over  := 40 * tens + 40 <= above;
        if under != over return tens + (ifx over then cast(u64) 1 else 0), k + 1;
    }
    under := below <= 4 * s;
    over  := 4 * s + 4 <= above;
    if under != over return s + (ifx over then cast(u64) 1 else 0), k;
    middle := 4 * s + 2;
    up := here > middle || (here == middle && (s & 1));
    return s + (ifx up then cast(u64) 1 else 0), k;
}

// The top 64 bits of a 192-bit product, with the lowest set if anything under them is: "round to odd".
times_power :: (high: u64, low: u64, value: u64) -> u64 {
    a_high, _      := multiply(low, value);
    b_high, b_low  := multiply(high, value);
    middle := b_low + a_high;
    if middle < b_low b_high += 1;
    return b_high | (ifx middle > 1 then cast(u64) 1 else 0);
}

// Plain notation while the decimal point is near the digits, and an exponent otherwise, as JavaScript has it. It always shows
// that it's a float.
write_decimal :: (w: *Json_Writer, digits: u64, power: int) {
    text: [20] u8 = ---;
    start := 20;
    left := digits;
    while left {
        start -= 1;
        text[start] = cast(u8) (#char "0" + left % 10);
        left /= 10;
    }
    shown: string;
    shown.data = *text[start];
    shown.count = 20 - start;

    point := shown.count + power;    // Where the decimal point is, from the first digit.
    if power >= 0 && point <= 21 {
        append_text(w, shown);
        for 1..power append_text(w, "0");
        append_text(w, ".0");
    } else if point > 0 && point <= 21 {
        append_text(w, slice(shown, 0, point));
        append_text(w, ".");
        append_text(w, slice(shown, point, shown.count - point));
    } else if point > -6 && point <= 0 {
        append_text(w, "0.");
        for 1..-point append_text(w, "0");
        append_text(w, shown);
    } else {
        append_text(w, slice(shown, 0, 1));
        if shown.count > 1 {
            append_text(w, ".");
            append_text(w, slice(shown, 1, shown.count - 1));
        }
        append_text(w, "e");
        write_integer(w, point - 1);
    }
}

// ---- Reading -------------------------------------------------------------------------------------------------------

// The bits of the float nearest to a decimal, ties to even. Not finite if that's infinity.
decimal_to_float :: (n: Json_Number, double: bool) -> bits: u64, finite: bool {
    mantissa := ifx double then 52 else 23;
    infinity := ifx double then cast(u64) 0x7ff0_0000_0000_0000 else 0x7f80_0000;
    sign     := ifx double then cast(u64) 0x8000_0000_0000_0000 else 0x8000_0000;

    bits := nearest_float(n.digits, n.exponent, mantissa);
    if n.more {
        // The digits left out matter only if the float for one more in the last place is another.
        if nearest_float(n.digits + 1, n.exponent, mantissa) != bits bits = settle(n, bits, mantissa);
    }
    if bits >= infinity return 0, false;
    if n.negative bits |= sign;
    return bits, true;
}

// The float nearest to digits * 10^exponent, without its sign. Infinity if it's too large.
nearest_float :: (digits: u64, exponent: int, mantissa: int) -> u64 {
    double := mantissa == 52;
    largest := ifx double then 0x7ff else 0xff;
    infinity := (cast(u64) largest) << mantissa;
    if !digits || exponent < SMALLEST_POWER return 0;
    if exponent > 308 return infinity;

    // Most numbers are small enough for the arithmetic itself to be exact but for one rounding.
    if double && digits <= (cast(u64) 1) << 53 && exponent >= -22 && exponent <= 22 {
        value := cast(float64) digits;
        if exponent < 0 value /= EXACT_POWERS[-exponent]; else value *= EXACT_POWERS[exponent];
        return (cast(*u64) *value).*;
    }

    zeros := leading_zeros(digits);
    shifted := digits << zeros;
    power_high, power_low := power_of_ten(exponent);
    high, low := multiply(shifted, power_high);
    // The lower half of the power can only matter if every bit under those that are kept is set.
    kept_out := (~cast(u64) 0) >> (mantissa + 3);
    if (high & kept_out) == kept_out {
        more_high, _ := multiply(shifted, power_low);
        low += more_high;
        if low < more_high high += 1;
    }

    top := cast(int) (high >> 63);
    shift := top + 64 - mantissa - 3;
    m := high >> shift;    // The mantissa, with a bit for rounding.
    biased := floor_log2_pow10(exponent) + 63 + top - zeros + (largest / 2);
    if biased <= 0 {
        // Subnormal. A tie can't happen here: that takes a power of five that 64 bits can't hold.
        down := 1 - biased;
        if down >= 64 return 0;
        m >>= down;
        m += m & 1;
        m >>= 1;
        return m;          // Rounded up to the smallest normal float, it has that one's bits already.
    }
    // A tie, which only happens where the power is exact, goes to even.
    ties_from := ifx double then -4 else -17;
    ties_to   := ifx double then 23 else 10;
    if low <= 1 && exponent >= ties_from && exponent <= ties_to && (m & 3) == 1 && (m << shift) == high m &= ~cast(u64) 1;
    m += m & 1;
    m >>= 1;
    if m >> (mantissa + 1) {
        m >>= 1;
        biased += 1;
    }
    if biased >= largest return infinity;
    return (m & (((cast(u64) 1) << mantissa) - 1)) | ((cast(u64) biased) << mantissa);
}

// Floats in order have bits in order, so from one that's close, go up or down until the number is nearer to it than to its
// neighbours. The comparison with the halfway point is exact.
settle :: (n: Json_Number, close: u64, mantissa: int) -> u64 {
    bits := close;
    infinity := ifx mantissa == 52 then cast(u64) 0x7ff0_0000_0000_0000 else 0x7f80_0000;
    if bits >= infinity bits = infinity - 1;
    while bits < infinity {
        side := compare_with_halfway(n, bits, mantissa);
        if side < 0 || (side == 0 && !(bits & 1)) break;
        bits += 1;
    }
    while bits > 0 {
        side := compare_with_halfway(n, bits - 1, mantissa);
        if side > 0 || (side == 0 && !(bits & 1)) break;
        bits -= 1;
    }
    return bits;
}

// Compares the number with the point halfway between the float with these bits and the next: -1, 0 or 1.
compare_with_halfway :: (n: Json_Number, bits: u64, mantissa: int) -> int {
    fraction := bits & (((cast(u64) 1) << mantissa) - 1);
    exponent := cast(int) (bits >> mantissa);
    q := 1 - (ifx mantissa == 52 then 1023 else 127) - mantissa;
    if exponent {
        fraction |= (cast(u64) 1) << mantissa;
        q += exponent - 1;
    }
    // halfway = (2 * fraction + 1) * 2^(q - 1)
    halfway: Big;
    big_set(*halfway, 2 * fraction + 1);
    q -= 1;

    // The number's digits, all that can matter: no halfway point has more than 767 of them. Those beyond become a 1 at the
    // end, which is enough to show that there are some.
    LIMIT :: 800;
    number: Big;
    count := 0;
    dropped := 0;
    after_point := 0;
    point := false;
    sticky := false;
    for c: n.text {
        if c == #char "e" || c == #char "E" break;
        if c == #char "." {
            point = true;
            continue;
        }
        if !is_digit_byte(c) continue;    // The sign.
        if point after_point += 1;
        if count == LIMIT {
            dropped += 1;
            if c != #char "0" sticky = true;
            continue;
        }
        big_times_plus(*number, 10, c - #char "0");
        if count || c != #char "0" count += 1;
    }
    ten := n.text_exponent - after_point + dropped;
    if sticky {
        big_times_plus(*number, 10, 1);
        ten -= 1;
    }

    // number * 10^ten against halfway * 2^q, both whole.
    if ten >= 0 for 1..ten  big_times_plus(*number, 10, 0);
    else        for 1..-ten big_times_plus(*halfway, 10, 0);
    if q >= 0 big_shift(*halfway, q); else big_shift(*number, -q);
    return big_compare(*number, *halfway);
}

// A whole number of up to 5120 bits. The largest here are the digits of a number near the smallest float, shifted up by 1075:
// some 3800 bits.
Big :: struct {
    words: [160] u32;
    count: int;
}

big_set :: (b: *Big, value: u64) {
    b.words[0] = cast,no_check(u32) value;
    b.words[1] = cast(u32) (value >> 32);
    b.count = ifx b.words[1] then 2 else 1;
}

big_times_plus :: (b: *Big, factor: u64, plus: u64) {
    carry := plus;
    for i: 0..b.count - 1 {
        carry += b.words[i] * factor;
        b.words[i] = cast,no_check(u32) carry;
        carry >>= 32;
    }
    if carry {
        b.words[b.count] = cast(u32) carry;
        b.count += 1;
    }
}

big_shift :: (b: *Big, by: int) {
    for 1..by / 31 big_times_plus(b, (cast(u64) 1) << 31, 0);
    if by % 31 big_times_plus(b, (cast(u64) 1) << (by % 31), 0);
}

big_compare :: (a: *Big, b: *Big) -> int {
    i := max(a.count, b.count);
    while i {
        i -= 1;
        if a.words[i] != b.words[i] return ifx a.words[i] > b.words[i] then 1 else -1;
    }
    return 0;
}

// ---- Powers --------------------------------------------------------------------------------------------------------

EXACT_POWERS :: float64.[1, 10, 100, 1000, 10000, 100000, 1000000, 10000000, 100000000, 1000000000, 10000000000,
    100000000000, 1000000000000, 10000000000000, 100000000000000, 1000000000000000, 10000000000000000, 100000000000000000,
    1000000000000000000, 10000000000000000000.0, 100000000000000000000.0, 1000000000000000000000.0, 10000000000000000000000.0];

power_of_ten :: (exponent: int) -> high: u64, low: u64 {
    i := (exponent - SMALLEST_POWER) * 2;
    return POWERS[i], POWERS[i + 1];
}

// All exact over the exponents that floats have.
floor_log2_pow10 :: (e: int) -> int { return (e * 1741647) >> 19; }
floor_log10_pow2 :: (e: int) -> int { return (e * 1262611) >> 22; }
floor_log10_three_quarters_pow2 :: (e: int) -> int { return (e * 1262611 - 524031) >> 22; }

multiply :: inline (a: u64, b: u64) -> high: u64, low: u64 {
    LOW :: 0xffff_ffff;
    a_low := a & LOW;
    a_high := a >> 32;
    b_low := b & LOW;
    b_high := b >> 32;
    low := a_low * b_low;
    middle := a_high * b_low + (low >> 32);
    other := a_low * b_high + (middle & LOW);
    return a_high * b_high + (middle >> 32) + (other >> 32), (other << 32) | (low & LOW);
}

leading_zeros :: (value: u64) -> int {
    v := value;
    count := 0;
    step := 32;
    while step {
        if !(v >> (64 - step)) {
            count += step;
            v <<= step;
        }
        step /= 2;
    }
    return count;
}
