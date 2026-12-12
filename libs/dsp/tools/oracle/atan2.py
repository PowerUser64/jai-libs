# The numbers of atan2.jai and tests/atan2.jai, computed with 120 digits from series that atan2.jai doesn't use.
# Maintainers only; needs nothing but Python: python3 -I tools/oracle/atan2.py table, or
# python3 -I tools/oracle/atan2.py golden > tests/golden/atan2.jai
import struct
import sys
from decimal import Decimal, getcontext
from fractions import Fraction

getcontext().prec = 120
# Decimal's exponents are far wider than float64's, so nothing here overflows or is subnormal.


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def from_bits(value):
    return struct.unpack("<d", struct.pack("<Q", value))[0]


# Euler's series for atan: t/(1+t²) (1 + 2/3 u + 2·4/(3·5) u² + ...), u = t²/(1+t²). All terms have one sign, for any t.
def atan_series(t):
    u = t * t / (1 + t * t)
    term = t / (1 + t * t)
    total = term
    k = 1
    while term != 0 and abs(term) > abs(total) * Decimal(10) ** -118:
        term = term * u * (2 * k) / (2 * k + 1)
        total += term
        k += 1
    return total


# For 0 <= t <= 1, halving the angle twice: atan t = 2 atan(t / (1 + sqrt(1 + t²))).
def atan_of(t):
    if t < Decimal(10) ** -55:
        return t - t * t * t / 3  # The next term is 1e-220 of it
    for _ in range(2):
        t = t / (1 + (1 + t * t).sqrt())
    return 4 * atan_series(t)


# Machin's formula.
PI = 4 * (4 * atan_series(Decimal(1) / 5) - atan_series(Decimal(1) / 239))


# The angle of a finite (x, y), neither of which is zero.
def angle(y, x):
    a, b = abs(Decimal(x)), abs(Decimal(y))
    theta = atan_of(b / a) if b <= a else PI / 2 - atan_of(a / b)
    if x < 0:
        theta = PI - theta
    return -theta if y < 0 else theta


# The float64 nearest to a Decimal, rounding once: Python's int / int division is correctly rounded, subnormals included.
def nearest(value):
    f = Fraction(value)
    return f.numerator / f.denominator


MASK = (1 << 64) - 1


# The same arguments as random_arguments in tests/atan2.jai.
def random_arguments(count):
    state = 12345

    def draw():
        nonlocal state
        state = (state * 6364136223846793005 + 1442695040888963407) & MASK
        return state >> 11

    for i in range(count):
        y, x, scale, ratio, signs = draw(), draw(), draw(), draw(), draw()
        spread = (2, 8, 70, 600)[i % 4]
        ex = 1023 + (scale >> 20) % 801 - 400
        ey = ex + (ratio >> 20) % (2 * spread + 1) - spread
        low = (1 << 52) - 1
        yield (
            from_bits(((signs >> 40) & 1) << 63 | ey << 52 | y & low),
            from_bits(((signs >> 41) & 1) << 63 | ex << 52 | x & low),
        )


def table():
    print("// atan(i / 16) and pi: the float64 nearest, and the float64 nearest to what that leaves.")
    rows = [("pi / 2", PI / 2), ("pi", PI)] + [(f"atan({i} / 16)", atan_of(Decimal(i) / 16) if i else Decimal(0)) for i in range(17)]
    for name, value in rows:
        high = nearest(value)
        low = nearest(value - Decimal(high))
        print(f"0x{bits(high):016X}, 0x{bits(low):016X}, // {name} = {high!r} + {low!r}")


# Arguments that somebody has to think of, each in all four quadrants.
def chosen():
    tiny, small, huge = 5e-324, 2.2250738585072014e-308, 1.7976931348623157e308
    up, down = 1 + 2**-52, 1 - 2**-53
    cases = [(1.0, 1.0), (up, 1.0), (1.0, up), (down, 1.0), (1.0, down), (3.0, 4.0), (4.0, 3.0), (0.1, 0.3), (0.3, 0.1)]
    cases += [(1.0e-3, 1.0), (1.0, 1.0e-3), (1.0e-8, 1.0), (1.0, 1.0e-8), (1.0e-15, 1.0), (1.0e-17, 1.0), (1.0, 1.0e-17)]
    # Where the method changes: a ratio of 2^-60 and 2^-61, and halfway between two entries of its table.
    for e in (-59, -60, -61, -62):
        cases += [(2.0**e, 1.0), (1.0, 2.0**e), (2.0**e * up, up), (2.0**e * down, 1.0)]
    for i in range(1, 33, 2):
        cases += [(i / 32, 1.0), (i / 32 * up, 1.0), (i / 32 * down, 1.0), (1.0, i / 32), (1.0, i / 32 * up)]
    # Subnormal numbers, the ends of the range, and ratios that overflow or underflow.
    cases += [(tiny, tiny), (tiny, 3 * tiny), (3 * tiny, tiny), (7 * tiny, 1000 * tiny), (small / 3, small), (small, small / 3), (small, small)]
    cases += [(small - tiny, small), (small, small - tiny), (huge, huge), (huge / 3, huge), (huge, huge / 3), (huge, huge / 2 * up)]
    cases += [(tiny, huge), (huge, tiny), (tiny, 1.0), (1.0, tiny), (small, huge), (huge, small), (small, 3.0), (small, 1.5e10), (tiny, 0.3), (1.0, huge), (huge, 1.0)]
    for y, x in cases:
        for sy, sx in ((1, 1), (1, -1), (-1, -1), (-1, 1)):
            yield sy * y, sx * x


# A filter b0 + b1 z^-1 has the response (b0, -b1) at a quarter of the rate, exactly, if b1 is under 0.9 of b0.
RESPONSES = [(s0 * b0, s1 * b1) for b0, b1 in ((5.0, 2.125), (3.25, 1.375)) for s0, s1 in ((1, 1), (-1, 1), (-1, -1), (1, -1))]

RANDOM = 4000


def golden():
    print("// The float64 nearest to the angle of (x, y), as bits. Written by tools/oracle/atan2.py: don't edit it.")
    print()
    print("// y, x and the angle.")
    print("GOLDEN_ATAN2_CHOSEN :: u64.[")
    for y, x in chosen():
        print(f"    0x{bits(y):016x}, 0x{bits(x):016x}, 0x{bits(nearest(angle(y, x))):016x},")
    print("];")
    print()
    print("// b0, b1 and the phase of b0 + b1 z^-1 at a quarter of the rate.")
    print("GOLDEN_ATAN2_RESPONSES :: u64.[")
    for b0, b1 in RESPONSES:
        print(f"    0x{bits(b0):016x}, 0x{bits(b1):016x}, 0x{bits(nearest(angle(-b1, b0))):016x},")
    print("];")
    print()
    print("// The angles of the arguments that random_arguments in tests/atan2.jai makes, in its order.")
    print("GOLDEN_ATAN2_RANDOM :: u64.[")
    values = [f"0x{bits(nearest(angle(y, x))):016x}," for y, x in random_arguments(RANDOM)]
    for i in range(0, RANDOM, 8):
        print("    " + " ".join(values[i : i + 8]))
    print("];")


if __name__ == "__main__":
    {"table": table, "golden": golden}[sys.argv[1]]()
