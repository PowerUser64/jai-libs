// Complex numbers, for spectra and for filter design. `Dsp_Complex(T)` is two `T`s, real part first, so a `[] Dsp_Complex(T)`
// has the same layout as NumPy's complex64 and complex128 arrays and C's `float _Complex`.

// A complex number with parts of type `T`, which is `float32` or `float64`. Supports `+`, `-`, `*`, `/` with another
// complex or a real `T` on either side, unary `-` and `==`.
//
// ```jai
// #import "Math";
// z := Complex64.{ 3, 4 };
// assert(abs(z) == 5);
// assert(z * conjugate(z) == Complex64.{ 25, 0 });
// assert(abs(complex_exp(PI64 / 2) - Complex64.{ 0, 1 }) < 1.0e-15);
// ```
Dsp_Complex :: struct(T: Type) #modify {
    return T == float32 || T == float64, "dsp.Dsp_Complex: T must be float32 or float64";
} {
    re: T;
    im: T;
}

// Its older name, on Jacket only: the official compiler's Math has a `Complex` of its own, and a program that imports both doesn't compile there.
#if #exists(BUILD_OS) Complex :: Dsp_Complex;

// A complex number of two `float32`s (NumPy's complex64).
Complex32 :: Dsp_Complex(float32);

// A complex number of two `float64`s (NumPy's complex128).
Complex64 :: Dsp_Complex(float64);

operator + :: inline (a: Dsp_Complex($T), b: Dsp_Complex(T)) -> Dsp_Complex(T) {
    return .{ a.re + b.re, a.im + b.im };
}

operator - :: inline (a: Dsp_Complex($T), b: Dsp_Complex(T)) -> Dsp_Complex(T) {
    return .{ a.re - b.re, a.im - b.im };
}

operator * :: inline (a: Dsp_Complex($T), b: Dsp_Complex(T)) -> Dsp_Complex(T) {
    return .{ a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re };
}

// Complex division. Dividing by zero gives infinities or NaNs, as for floats.
operator / :: inline (a: Dsp_Complex($T), b: Dsp_Complex(T)) -> Dsp_Complex(T) {
    // Smith's method, which avoids overflow in |b|^2 for large b.
    if abs(b.re) >= abs(b.im) {
        r := b.im / b.re;
        d := b.re + b.im * r;
        return .{ (a.re + a.im * r) / d, (a.im - a.re * r) / d };
    } else {
        r := b.re / b.im;
        d := b.re * r + b.im;
        return .{ (a.re * r + a.im) / d, (a.im * r - a.re) / d };
    }
}

operator - :: inline (a: Dsp_Complex($T)) -> Dsp_Complex(T) {
    return .{ -a.re, -a.im };
}

operator + :: inline (a: Dsp_Complex($T), b: T) -> Dsp_Complex(T) #symmetric {
    return .{ a.re + b, a.im };
}

operator - :: inline (a: Dsp_Complex($T), b: T) -> Dsp_Complex(T) {
    return .{ a.re - b, a.im };
}

// `T` comes from `b`: from `a`, the compiler would try Dsp_Complex(Dsp_Complex(T)) for two complex numbers, which the official one takes for an error.
operator - :: inline (a: T, b: Dsp_Complex($T)) -> Dsp_Complex(T) {
    return .{ a - b.re, -b.im };
}

operator * :: inline (a: Dsp_Complex($T), b: T) -> Dsp_Complex(T) #symmetric {
    return .{ a.re * b, a.im * b };
}

operator / :: inline (a: Dsp_Complex($T), b: T) -> Dsp_Complex(T) {
    return .{ a.re / b, a.im / b };
}

operator / :: inline (a: T, b: Dsp_Complex($T)) -> Dsp_Complex(T) {
    return Dsp_Complex(T).{ a, 0 } / b;
}

operator == :: inline (a: Dsp_Complex($T), b: Dsp_Complex(T)) -> bool {
    return a.re == b.re && a.im == b.im;
}

// The complex conjugate, `re - i im`.
conjugate :: inline (z: Dsp_Complex($T)) -> Dsp_Complex(T) {
    return .{ z.re, -z.im };
} @UseResult

// The magnitude |z|, without overflow or underflow in the squares.
abs :: (z: Dsp_Complex($T)) -> T {
    x := abs(z.re);
    y := abs(z.im);
    big := ifx x > y then x else y;
    small := ifx x > y then y else x;
    if big == 0 || !(big - big == 0) return big + small; // zero, infinite or NaN
    r := small / big;
    return big * sqrt(1 + r * r);
} @UseResult

// |z|^2, the power of a spectral bin. Cheaper than [abs] and exact for small values.
abs_squared :: inline (z: Dsp_Complex($T)) -> T {
    return z.re * z.re + z.im * z.im;
} @UseResult

// The argument of `z` in radians, from -π to π, as C's `atan2(im, re)`. Computed in float64, within one unit in the last place.
phase :: (z: Dsp_Complex($T)) -> T {
    return cast(T) atan2_f64(cast(float64) z.im, cast(float64) z.re);
} @UseResult

// `e^(i angle)`: the point on the unit circle at `angle` radians. Computed in float64.
complex_exp :: (angle: float64, $T: Type = float64) -> Dsp_Complex(T) {
    return .{ cast(T) cos(angle), cast(T) sin(angle) };
} @UseResult

// `e^z` for a complex `z`.
complex_exp :: (z: Dsp_Complex($T)) -> Dsp_Complex(T) {
    m := exp(cast(float64) z.re);
    return .{ cast(T) (m * cos(cast(float64) z.im)), cast(T) (m * sin(cast(float64) z.im)) };
} @UseResult

// The complex number with magnitude `magnitude` and argument `angle`.
complex_from_polar :: (magnitude: $T, angle: T) -> Dsp_Complex(T) {
    return .{ cast(T) (magnitude * cos(cast(float64) angle)), cast(T) (magnitude * sin(cast(float64) angle)) };
} @UseResult
