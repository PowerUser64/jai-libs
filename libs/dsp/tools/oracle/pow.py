# The numbers of pow.jai and of the tests that need a power, computed with 120 digits by Python's decimal, whose ln and
# exp share nothing with pow.jai. Maintainers only; needs nothing but Python: python3 -I tools/oracle/pow.py table,
# python3 -I tools/oracle/pow.py golden > tests/golden/pow.jai, and svf > tests/golden/svf.jai.
import math
import struct
import sys
from decimal import Decimal, getcontext
from fractions import Fraction

context = getcontext()
context.prec, context.Emax, context.Emin = 120, 10**12, -(10**12)

INF = float("inf")
LN2 = Decimal(2).ln()
LOW = (1 << 52) - 1
MASK = (1 << 64) - 1


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def from_bits(value):
    return struct.unpack("<d", struct.pack("<Q", value))[0]


# The float64 nearest to a Decimal or Fraction, rounding once, subnormal numbers included. Python's int / int is.
def nearest(value):
    if abs(value) > 2**1025:
        return (-INF if value < 0 else INF)
    if isinstance(value, Decimal) and abs(value) < Decimal(2) ** -1080:
        return 0.0
    f = Fraction(value)
    try:
        return f.numerator / f.denominator
    except OverflowError:
        return (-INF if value < 0 else INF)


# x^y for finite numbers, x not zero, and y whole when x is negative.
def power(x, y):
    if y == int(y) and abs(y) <= 64:
        return nearest(Fraction(x) ** int(y))  # Exactly, so that ties go to even
    exponent = Decimal(y) * abs(Decimal(x)).ln()
    value = INF if exponent > 800 else 0.0 if exponent < -800 else nearest(exponent.exp())
    return -value if x < 0 and int(y) % 2 == 1 else value


# The same arguments as random_powers in tests/pow.jai: powers of 10 as for decibels; any base and exponent; bases near 1
# with large exponents; and whole exponents, with bases of both signs.
def random_arguments(count):
    state = 54321

    def draw():
        nonlocal state
        state = (state * 6364136223846793005 + 1442695040888963407) & MASK
        return state >> 11

    one = 1023 << 52
    for i in range(count):
        a, b, c, d = draw(), draw(), draw(), draw()
        sign = ((c >> 45) & 1) << 63
        scale = d >> 20
        if i % 4 == 0:
            x, y = bits(10.0), sign | (1013 + scale % 15) << 52 | b & LOW
        elif i % 4 == 1:
            x, y = (1003 + scale % 41) << 52 | a & LOW, sign | (1013 + (c >> 20) % 18) << 52 | b & LOW
        elif i % 4 == 2:
            shift = scale % 50
            off = (a & LOW) >> shift
            x = one - off if (c >> 44) & 1 else one + off
            y = sign | (1021 + shift + (c >> 20) % 12) << 52 | b & LOW
        else:
            x, y = ((c >> 44) & 1) << 63 | (1019 + scale % 8) << 52 | a & LOW, bits(float((b >> 20) % 801 - 400))
        yield from_bits(x), from_bits(y)


def pair(value):
    high = nearest(value)
    return high, nearest(value - Decimal(high))


def table():
    def row(value, name):
        high, low = pair(value)
        print(f"0x{bits(high):016X}, 0x{bits(low):016X}, // {name}")

    row(1 / LN2, "1 / ln 2")
    for n in range(91, 182):
        row((Decimal(128) / n).ln() / LN2, f"log2(128 / {n})")
    for j in range(64):
        row((LN2 * j / 64).exp(), f"2^({j} / 64)")
    print(f"0x{bits(nearest(LN2)):016X} // ln 2")


def chosen():
    tiny, small, huge = 5e-324, 2.2250738585072014e-308, 1.7976931348623157e308
    up, down = 1 + 2**-52, 1 - 2**-53
    for k in range(-324, 310, 7):
        yield 10.0, float(k)
    for y in (0.3, -0.3, 0.1, 0.05, 1 / 3, 0.15, -0.1875, 0.5, 1.2, -6.0206 / 20, 2.5, 1e-3, 1e-10, 1e-17, 1e-300, tiny, -tiny, 22.0, 23.0, 308.0):
        yield 10.0, y
    # dsp's other bases: Kaiser's 0.4, a warped cutoff to a filter's order, and a spectrum's power.
    yield from [(29.0, 0.4), (1e-12, 0.4), (79.0, 0.4), (0.2618, 16.0), (3.999, 16.0), (1.0e-5, 16.0), (1.7, -16.0), (0.37, 0.75), (1e-30, 1.5), (4.0, 0.5), (3.0, 0.5)]
    # Exact answers, both signs, and where the method changes its table entry or its base.
    yield from [(2.0, float(k)) for k in (-1075, -1074, -1073, -1023, -1022, -1, 1, 10, 1023, 1024)]
    yield from [(-2.0, float(k)) for k in (-1075, -1074, -1073, -1, 1, 2, 3, 1023, 1024)]
    yield from [(3.0, 20.0), (-3.0, 33.0), (1.5, 30.0), (9.0, 1.5), (0.25, 0.5), (0.1, 1.0), (0.1, 2.0), (-0.1, 3.0), (7.0, -1.0)]
    root = math.sqrt(2)
    for x in (root, from_bits(bits(root) + 1), from_bits(bits(root) - 1), root / 2, from_bits(0x3FF6A09E667F3BCD), from_bits(0x3FF6A09E667F3BCE)):
        yield from [(x, 3.7), (x, 2.0), (x, -1.0), (x, 900.5)]
    for n in range(91, 182, 9):
        edge = 128 / (n - 0.5)
        yield from [(edge, 1.1), (from_bits(bits(edge) - 1), 1.1), (from_bits(bits(edge) + 1), -300.7)]
    # Near 1 with exponents that reach the ends of the range, and the ends themselves, subnormal answers and bases included.
    yield from [(up, 1.0), (up, 2.0**52), (up, 3.0e18), (up, -3.0e18), (up, 3.3e18), (down, 2.0**53), (down, 6.0e18), (down, 6.6e18), (down, 6.8e18), (down, -6.0e18), (down, -6.8e18)]
    yield from [(up, huge), (down, huge), (up, -huge), (down, -huge), (huge, tiny), (tiny, tiny), (-up, 2.0**53 + 2), (-down, 2.0**52 + 1), (-1.0, huge), (-1.0, 2.0**52 + 1), (-1.0, 3.0)]
    yield from [(tiny, 1.0), (tiny, -1.0), (tiny, 0.5), (3 * tiny, 1 / 3), (small / 3, 1.0), (small / 3, 0.9), (small / 3, -0.9), (small, 1.0), (small, 1.02), (huge, 1.0), (huge, 0.5), (huge, -1.0), (huge, -1.04), (huge, 1.0000001), (-huge, 3.0), (-tiny, 3.0)]
    yield from [(2.0, -1022.5), (2.0, -1022.0000001), (2.0, -1060.3), (2.0, -1074.4), (2.0, -1074.9999), (2.0, -1075.0001), (2.0, 1023.9999999), (10.0, 308.25471555991674), (10.0, 308.2547155599168), (10.0, -323.6)]
    # Answers just under 2^-1022, the smallest normal number.
    yield from [(2.0, -1022 - 2.0**-42), (2.0, -1022 - 2.0**-30), (0.5, 1022.000001), (4.0, -511.00000001), (small, 1 + 2.0**-50), (10.0, -307.65265556858879)]
    # Found by searching: where the last term of the logarithm decides, where rounding a subnormal answer twice gives
    # another, exact ties that go to the odd neighbour, and the largest error found (0.5232).
    h = float.fromhex
    yield from [(h("0x1.00d1b5c6de2bp+0"), h("-0x1.003e650f4e03ap+0")), (h("0x1.011edd9dd1696p+0"), h("-0x1.bb226339d068dp+4")), (h("0x1.0120fc1140d83p+0"), h("-0x1.71ba3aa010abp+3")), (h("0x1.00ea45cfc50afp+0"), h("0x1.0e468350827b2p+4"))]
    yield from [(h("0x1.09bc37159bd28p+3"), h("-0x1.4eba1e76b6abep+8")), (h("0x1.c7246934c2195p+1"), h("-0x1.18450eee627c3p+9")), (h("0x1.d5bcd9699f4a8p+1"), h("-0x1.1140d14ef14dfp+9")), (h("0x1.e5f0c7aa8e6f6p+1"), h("-0x1.0996f48fca5e7p+9"))]
    yield from [(h("0x1.6a0a0acp+26"), 2.0), (h("0x1.6a0a114p+26"), 2.0), (h("0x1.0105824ec3b55p+0"), h("-0x1.3a25c3514df45p+17"))]


RANDOM = 4000


# Kellett's impulse response, from his refined coefficients (music-dsp list, 1999), and the gain of 0.11 that dsp applies.
def pink():
    poles = ("0.99886", "0.99332", "0.96900", "0.86650", "0.55000", "-0.7616")
    gains = ("0.0555179", "0.0750759", "0.1538520", "0.3104856", "0.5329522", "-0.0168980")
    for k in range(400):
        h = sum(Fraction(g) * Fraction(p) ** k for p, g in zip(poles, gains))
        yield nearest((h + (Fraction("0.5362") if k == 0 else 0) + (Fraction("0.115926") if k == 1 else 0)) * Fraction("0.11"))


# What dsp's public procedures make of a power, one float64 operation at a time as they do it. Each list has the
# argument and the result.
def uses():
    decibels = (-60.0, -24.0, -12.0, -7.5, -6.0206, -3.0, -1.0, 0.5, 3.0, 6.0, 9.3, 12.0, 18.0, 24.0, 41.0)
    yield "db_to_amplitude", [(db, power(10.0, db / 20)) for db in decibels]
    yield "mel_to_hz with htk", [(mel, 700 * (power(10.0, mel / 2595) - 1)) for mel in (1.0, 150.0, 549.64, 1000.0, 2000.0, 2840.0, 3900.0)]
    slope = []
    for db in decibels:
        A = power(10.0, db / 40)
        slope.append((db, 1 / math.sqrt((A + 1 / A) * (1 / 0.7 - 1) + 2)))
    yield "rbj_q_from_slope of 0.7", slope
    yield "kaiser_beta", [(a, 0.5842 * power(a - 21, 0.4) + 0.07886 * (a - 21)) for a in (21.5, 22.0, 25.0, 30.0, 33.3, 40.5, 45.0, 49.0)]
    # At a quarter of the rate the sine is 1, so with q = 2 alpha is 1/4.
    yield "b0 of a peaking design_rbj", [(db, (1 + 0.25 * power(10.0, db / 40)) / (1 + 0.25 / power(10.0, db / 40))) for db in decibels]
    yield "a spectrogram's 3rd power", [(a, power(a * a, 1.5)) for a in (0.3, 0.7, 1.1, 1.9, 2.3, 5.7, 9.1)]


def golden():
    def listing(name, values, across):
        print(f"{name} :: u64.[")
        words = [f"0x{bits(v):016x}," for v in values]
        for i in range(0, len(words), across):
            print("    " + " ".join(words[i : i + across]))
        print("];")

    print("// Powers as the float64 nearest to each, as bits. Written by tools/oracle/pow.py: don't edit it.")
    print()
    print("// x, y and x^y.")
    listing("GOLDEN_POW_CHOSEN", [v for x, y in chosen() for v in (x, y, power(x, y))], 3)
    print()
    print("// The powers of the arguments that random_powers in tests/pow.jai makes, in its order.")
    listing("GOLDEN_POW_RANDOM", [power(x, y) for x, y in random_arguments(RANDOM)], 8)
    print()
    print("// What public procedures give, each with how many pairs of an argument and a result follow in GOLDEN_POW_USES.")
    print("GOLDEN_POW_USE_NAMES :: string.[" + ", ".join(f'"{name}"' for name, _ in uses()) + "];")
    print("GOLDEN_POW_USE_COUNTS :: int.[" + ", ".join(str(len(pairs)) for _, pairs in uses()) + "];")
    listing("GOLDEN_POW_USES", [v for _, pairs in uses() for pair in pairs for v in pair], 6)
    print()
    print("// Pink noise's impulse response, for tests/noise.jai.")
    listing("GOLDEN_PINK_RESPONSE", list(pink()), 8)


def machin_pi():
    def atan_inverse(n):
        total, term, k = Decimal(0), Decimal(1) / n, 0
        while abs(term) > Decimal(10) ** -125:
            total += term / (2 * k + 1) * (-1) ** k
            term /= n * n
            k += 1
        return total

    return 16 * atan_inverse(5) - 4 * atan_inverse(239)


def tangent(x):
    sine, cosine, term, k = Decimal(0), Decimal(0), Decimal(1), 0
    while abs(term) > Decimal(10) ** -125:
        if k % 2:
            sine += term * (-1) ** (k // 2)
        else:
            cosine += term * (-1) ** (k // 2)
        k += 1
        term = term * Decimal(x) / k
    return nearest(sine / cosine)


def single(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


# What svf_field_writes_match in tests/automation.jai does: Svf's formulas one float64 operation at a time, with the
# power and the tangent rounded once from 120 digits, then two samples in the filter's own type (`to`). `off` moves the
# tangent by that many units in the last place, as a Math's tan may be that far from the exact one.
def svf(to, off=0):
    pi = nearest(machin_pi())

    def emit(kind, rate, cutoff, q, gain_db):
        A = power(10.0, gain_db / 40)
        g = from_bits(bits(tangent(pi * cutoff / rate)) + off)
        k = 1 / q
        if kind == "peaking":
            k = 1 / (q * A)
            m = (1.0, k * (A * A - 1), 0.0)
        elif kind == "low shelf":
            g /= math.sqrt(A)
            m = (1.0, k * (A - 1), A * A - 1)
        elif kind == "high shelf":
            g *= math.sqrt(A)
            m = (A * A, k * (1 - A) * A, 1 - A * A)
        else:
            m = (0.0, 0.0, 1.0)
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        k, a1, a2, a3, m0, m1, m2 = map(to, (k, a1, a2, g * a2, *m))
        out = [k, a1, a2, a3, m0, m1, m2]
        for x in (0.5, -0.125):
            v3 = to(x - emit.ic2)
            v1 = to(to(a1 * emit.ic1) + to(a2 * v3))
            v2 = to(to(emit.ic2 + to(a2 * emit.ic1)) + to(a3 * v3))
            emit.ic1 = to(to(2 * v1) - emit.ic1)
            emit.ic2 = to(to(2 * v2) - emit.ic2)
            out.append(to(to(to(m0 * x) + to(m1 * v1)) + to(m2 * v2)))
        return out

    def fresh():
        emit.ic1 = emit.ic2 = 0.0

    for kind in ("peaking", "low shelf", "high shelf", "lowpass"):
        fresh()
        yield from emit(kind, 48000.0, 1000.0, 2.0, 12.0)
        fresh()
        yield from emit(kind, 48000.0, 1700.0, 2.0, -7.5)
        fresh()
        yield from emit(kind, 48000.0, 500.0, 0.7, 3.0)
        yield from emit(kind, 48000.0, 500.0, 0.7, 0.0)
        yield from emit("high shelf", 96000.0, 500.0, 0.7, 3.0)


OFF = 2


def print_svf():
    print("// Svf's fields and two samples, for svf_public_fields_then_a_setter. Written by tools/oracle/pow.py: don't edit it.")
    print()
    pi = nearest(machin_pi())
    print("// tan(pi f / rate) for the four pairs of f and rate there, the float64 nearest to each.")
    print("SVF_TANGENTS :: u64.[" + ", ".join(f"0x{bits(tangent(pi * f / rate)):016x}" for f, rate in ((1000.0, 48000.0), (1700.0, 48000.0), (500.0, 48000.0), (500.0, 96000.0))) + "];")
    print()
    print("// k, a1, a2, a3, m0, m1, m2 and the two samples of each filter in turn, first for tangents 2 units in the last place")
    print("// under the ones above, then 1 under, exact, 1 over and 2 over.")
    print("SVF_FIELD_WRITES_64 :: u64.[")
    for off in range(-OFF, OFF + 1):
        rows(svf(float, off), lambda v: f"0x{bits(v):016x}")
    print("];")
    print()
    print("// In float32 all of those tangents give the same.")
    words = [[struct.pack("<f", v) for v in svf(single, off)] for off in range(-OFF, OFF + 1)]
    assert all(w == words[0] for w in words)
    print("SVF_FIELD_WRITES_32 :: u64.[")
    rows(svf(single), lambda v: f"0x{struct.unpack('<I', struct.pack('<f', v))[0]:08x}")
    print("];")


def rows(values, form):
    words = [form(v) + "," for v in values]
    for i in range(0, len(words), 9):
        print("    " + " ".join(words[i : i + 9]))


if __name__ == "__main__":
    {"table": table, "golden": golden, "svf": print_svf}[sys.argv[1]]()
