#!/usr/bin/env python3
"""Writes the math_* probes' arguments and right answers: python3 -I math_values.py   (maintainers only; from this folder)

Each answer is worked out from its series with 80 digits and rounded once, to the nearest float64 or float32. Python's own math module, which is the C
library's, has to agree to within 2 units in the last place, as a check on the series. NaN answers are written as NAN. Nothing here goes near an
implementation for our libraries: these are values to compare with.
"""
import math, struct
from decimal import Decimal as D, getcontext
from fractions import Fraction as F
getcontext().prec = 80
NAN, INF = math.nan, math.inf

def series_atan(x):                         # for any x
    if abs(x) > 1: return (PI / 2).copy_sign(x) - series_atan(1 / x)
    n = 0
    while abs(x) > D('0.01'): x = x / (1 + (1 + x * x).sqrt()); n += 1
    t, s, k, xx = x, x, 1, x * x
    while abs(t) > D(10) ** -90: t *= -xx; k += 2; s += t / k
    return s * 2 ** n
PI = D(0)
def small(x):
    t, s, k = x, x, 1
    while abs(t) > D(10) ** -95: t *= -x * x; k += 2; s += t / k
    return s
PI = 4 * (4 * small(D(1) / 5) - small(D(1) / 239))
def sincos(x):
    n = (x / (2 * PI)).to_integral_value(); x -= n * 2 * PI
    s = t = x; k = 1
    while abs(t) > D(10) ** -90: t *= -x * x / ((k + 1) * (k + 2)); k += 2; s += t
    c = t = D(1); k = 0
    while abs(t) > D(10) ** -90: t *= -x * x / ((k + 1) * (k + 2)); k += 2; c += t
    return s, c

def exact(name, a):
    """The answer as a Decimal, or as a float where it's special."""
    x = a[0]; X = D(x) if math.isfinite(x) else None
    if any(map(math.isnan, a)) and name != 'pow': return NAN
    if name == 'sqrt': return NAN if x < 0 else x if x == 0 or x == INF else X.sqrt()
    if name == 'exp': return X.exp() if X is not None else (INF if x > 0 else 0.0)
    if name == 'log': return NAN if x < 0 else -INF if x == 0 else INF if x == INF else X.ln()
    if name in ('sin', 'cos', 'tan'):
        if X is None: return NAN
        if x == 0: return 1.0 if name == 'cos' else x
        s, c = sincos(X); return {'sin': s, 'cos': c, 'tan': s / c}[name]
    if name == 'atan': return x if x == 0 else series_atan(X) if X is not None else (PI / 2).copy_sign(D(1) if x > 0 else D(-1))
    if name in ('asin', 'acos'):
        if abs(x) > 1: return NAN
        if x == 0 and name == 'asin': return x
        if abs(x) == 1: s = (PI / 2).copy_sign(X)
        else: s = series_atan(X / (1 - X * X).sqrt())
        return s if name == 'asin' else (PI / 2 - s if x != 1 else 0.0)
    y = a[1]
    if name == 'pow':
        special = not (math.isfinite(x) and math.isfinite(y)) or x == 0 or y == 0
        if special:
            try: return math.pow(x, y)                          # C99's special cases
            except ValueError: return INF if x == 0 else NAN
        if x < 0 and y != int(y): return NAN
        r = D(1)
        if y == int(y) and abs(y) < 4096:
            r = D(abs(x)) ** int(y)
        else: r = (D(y) * D(abs(x)).ln()).exp()
        return -r if x < 0 and int(y) % 2 else r
    if name == 'atan2':                                         # (y, x)
        yy, xx = a
        if yy == 0 or not (math.isfinite(yy) and math.isfinite(xx)) or xx == 0:
            v = math.atan2(yy, xx)
            q = round(v / (math.pi / 4))                        # these are all multiples of pi/4
            return v if v == 0 else PI / 4 * q
        r = series_atan(D(yy) / D(xx))
        return r if xx > 0 else r + PI.copy_sign(D(yy))

def to_bits(v, wide):
    """The nearest float's bits, rounded once, ties to even."""
    if isinstance(v, float):
        if math.isnan(v): return None
        return struct.unpack('<Q' if wide else '<I', struct.pack('<d' if wide else '<f', v))[0]
    top = 1 << (63 if wide else 31)
    sign = top if v < 0 else 0; mant, emin, emax = (52, -1074, 2047) if wide else (23, -149, 255)
    f = F(abs(v)); 
    if f == 0: return sign
    e = f.numerator.bit_length() - f.denominator.bit_length()
    if F(2) ** e > f: e -= 1
    e = max(e - mant, emin)
    q = f / F(2) ** e; n = q.numerator // q.denominator; rest = q - n
    if rest > F(1, 2) or (rest == F(1, 2) and n & 1): n += 1
    b = n + ((e - emin) << mant) if n >= (1 << mant) else n     # the hidden bit carries into the exponent
    return sign | min(b, emax << mant)

def ordered(b, wide):
    top = 1 << (63 if wide else 31)
    return -(b & (top - 1)) if b & top else b

E_ = math.e
CASES = {
 'pow': [(10, 0.3), (10, 12 / 40), (10, -0.3), (10, -6.020599913279624 / 20), (10, 0.05), (10, 1.5), (10, -5.0), (10, 3), (10, -3), (10, 1), (2, 10), (2, -10), (2, 0.5), (2, 1 / 12), (2, -7 / 12),
         (0.99886, 1), (0.99886, 2), (0.99886, 399), (0.55, 20), (-0.7616, 3), (-0.7616, 4), (-2, -3), (1.0000001, 1e7), (1e-5, 0.4), (1e200, 2), (1e-200, 2), (1, 5.5), (5.5, 0), (0, 0), (0, 2), (0, 0.5), (0, -1),
         (-8, 1 / 3), (INF, 0.5), (INF, -1), (0.5, INF), (2, INF), (NAN, 0), (NAN, 1), (1, NAN)],
 'atan2': [(1, 1), (1, -1), (-1, -1), (-1, 1), (0.5, 2), (0.5, -2), (-0.5, -2), (-0.5, 2), (3, 0.25), (3, -0.25), (-3, -0.25), (-3, 0.25), (1e-16, -1), (-1e-16, -1), (1e-8, -1), (-1e-8, -1), (1e-16, 1), (1, 1e-16), (1, -1e-16),
           (0.0, 1), (-0.0, 1), (0.0, -1), (-0.0, -1), (1, 0.0), (-1, 0.0), (1, -0.0), (0.0, 0.0), (-0.0, -0.0), (INF, INF), (INF, -INF), (1, -INF), (NAN, 1)],
 'exp': [(0,), (1,), (-1,), (0.5,), (0.6907755278982137,), (-0.6931471805599453,), (1e-10,), (-1e-10,), (10,), (-10,), (88,), (-87,), (700,), (-700,), (710,), (-745,), (-746,), (INF,), (-INF,), (NAN,)],
 'log': [(1,), (2,), (10,), (0.5,), (E_,), (1.0000001,), (0.9999999,), (3,), (1e-30,), (1e30,), (1e-300,), (1e300,), (0.0,), (-0.0,), (-1,), (INF,), (NAN,)],
 'sqrt': [(2,), (0.5,), (3,), (1e-30,), (1e30,), (1e-300,), (0.0,), (-0.0,), (-1,), (INF,), (NAN,)],
 'atan': [(0.0,), (0.1,), (0.5,), (1,), (2,), (10,), (1e10,), (-0.5,), (-2,), (INF,), (NAN,)],
 'asin': [(0.0,), (0.1,), (0.5,), (0.9,), (1,), (-0.5,), (-1,), (1.5,)],
 'acos': [(0.0,), (0.1,), (0.5,), (0.9,), (1,), (-0.5,), (-1,), (1.5,)],
}
ANGLES = [(0.0,), (0.1,), (-0.1,), (0.5,), (0.7853981633974483,), (1,), (1.5707963267948966,), (2,), (3,), (3.141592653589793,), (4,), (5.5,), (6.283185307179586,), (10,), (100,), (1000,), (100000.5,), (INF,), (NAN,)]
CASES.update({'sin': ANGLES, 'cos': ANGLES, 'tan': ANGLES})

def narrow(v):
    try: return struct.unpack('<f', struct.pack('<f', v))[0]
    except OverflowError: return None

def show(v): return repr(v).removesuffix('.0') if v == v else 'nan'

for wide, kind in ((True, 'float64'), (False, 'float32')):
    for name, cases in CASES.items():
        lines, seen = [], set()
        for a in cases:
            a = tuple(float(v) for v in a); shown = ', '.join(show(v) for v in a)
            if not wide:
                a = tuple(narrow(v) for v in a)
                if None in a or any(v == 0 and s.strip('-') != '0' for v, s in zip(a, shown.split(', '))): continue
            key = tuple(to_bits(v, wide) for v in a)
            if key in seen: continue
            seen.add(key)
            want = to_bits(exact(name, a), wide)
            try: c = getattr(math, name)(*a)
            except (ValueError, OverflowError): c = None
            if c is not None and want is not None and c == c:
                cb = to_bits(c, True) if wide else struct.unpack('<I', struct.pack('<f', c if abs(c) < 3.4028235e38 or math.isinf(c) else INF))[0]
                assert abs(ordered(cb, wide) - ordered(want, wide)) <= 2, (name, a, hex(cb), hex(want))
            nanbits = 0x7ff8000000000000 if wide else 0x7fc00000
            bits = [k if k is not None else nanbits for k in key] + [0] * (2 - len(key))
            f = '0x%016x' if wide else '0x%08x'
            lines.append('    .{"%s", %s, %s, %s},' % (shown, f % bits[0], f % bits[1], 'NAN' if want is None else f % want))
        two = len(cases[0]) == 2
        id = 'math_%s_%s' % (name, kind)
        call = f'{name}(float_from(it.a), float_from(it.b))' if two else f'{name}(float_from(it.a))'
        open(id + '.jai', 'w').write(f'''// Question: how far is Math's {name}, for {kind}, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "{id}";
NAN :: ANY_NAN_{kind[5:]};

CASES :: Math_Case_{kind[5:]}.[
''' + '\n'.join(lines) + f'''
];

main :: () {{
    r: Math_Report;
    for CASES add_result(*r, it, {call});
    finish(*r, ID);
}}
''')
