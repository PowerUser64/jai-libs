// x to the power of y, in float64. The standard library's pow isn't used, as it differs between compilers: on the
// official one it's inferred to be about 6e-13 off, relatively, for pow(10, 0.3).
//
// The method is table lookup, as in P. T. P. Tang, "Table-lookup algorithms for elementary functions and their error
// analysis" (1991), with the exact sums and products of T. J. Dekker (1971) and D. E. Knuth that double_double.jai has.
// Written for this library from the identities below, with no code copied:
//
//     x = 2^k m, and m n/128 = 1 + r with n = 128/m rounded, so log2 x = k + log2(128/n) + log(1 + r) / log 2
//     y log2 x = e + j/64 + f, so x^y = 2^e 2^(j/64) 2^f
//
// |r| is at most about 1/181 and |f| at most 1/128, where short series are enough. The logarithm is kept as two
// float64s, since y can multiply its error by 1000. Only + - * / on float64 and operations on integers are used, so the
// bits are the same on every platform and in `#run`, **as long as the compiler makes no fused multiply-adds** out of the
// products and sums. If it did, two_product would no longer be exact, and the error and the bits would change: a C port
// with GCC's -mfma -ffp-contract=fast was up to 168,317 units in the last place off, for bases near 1 with exponents
// around 1e5, though at most 0.525 for 10^y with decibels. tests/pow.jai fails then.
#scope_module

// x^y. Its error was measured to be under 0.53 units in the last place, over millions of arguments. That isn't proved.
// Powers that are float64s come out exactly, and an exact tie between two float64s may go to the odd one. Zeros,
// infinities and NaN are as C99's pow has them: anything to the power of 0 is 1, and so is 1 to any power, NaN included; a
// negative x with a y that isn't whole gives a NaN.
pow_f64 :: (x: float64, y: float64) -> float64 {
    x_bits := pow_bits(x);
    y_bits := pow_bits(y);
    x_size := x_bits & ~POW_SIGN;
    y_size := y_bits & ~POW_SIGN;
    if y_size == 0 || x_bits == POW_ONE return 1;
    // As integers: the official compiler's comparisons of floats aren't reliable with a NaN.
    if x_size > POW_INFINITY || y_size > POW_INFINITY return pow_float(POW_NAN);

    y_negative := y_bits != y_size;
    if y_size == POW_INFINITY {
        if x_size == POW_ONE return 1;
        return pow_float(ifx (x_size > POW_ONE) != y_negative then POW_INFINITY else 0);
    }
    sign: u64;
    if x_bits != x_size {
        whole, odd := pow_is_whole(y_size);
        if odd sign = POW_SIGN;
        if !whole && x_size != 0 && x_size != POW_INFINITY return pow_float(POW_NAN);
    }
    if x_size == 0 || x_size == POW_INFINITY return pow_float(sign | (ifx (x_size == 0) == y_negative then POW_INFINITY else 0));
    return pow_float(sign | pow_positive(x_size, y));
} @UseResult

#scope_file

POW_SIGN     : u64 : 0x8000_0000_0000_0000;
POW_INFINITY : u64 : 0x7FF0_0000_0000_0000;
POW_NAN      : u64 : 0x7FF8_0000_0000_0000;
POW_ONE      : u64 : 0x3FF0_0000_0000_0000;
POW_FRACTION : u64 : 0x000F_FFFF_FFFF_FFFF;
POW_ROOT_2   : u64 : 0x0006_A09E_667F_3BCD; // The fraction of sqrt(2)

pow_bits  :: inline (x: float64) -> u64 { y := x; return (cast(*u64) *y).*; }
pow_float :: inline (x: u64) -> float64 { y := x; return (cast(*float64) *y).*; }

// Whether a finite number that isn't zero, given by its size, is whole, and whether it's odd.
pow_is_whole :: (size: u64) -> whole: bool, odd: bool {
    exponent := cast(s64) (size >> 52) - 1023;
    if exponent < 0 return false, false;
    if exponent > 52 return true, false;
    unit := cast(u64) 1 << cast(u64) (52 - exponent);
    digits := (size & POW_FRACTION) | (POW_FRACTION + 1);
    if digits & (unit - 1) return false, false;
    return true, (digits & unit) != 0;
}

// The bits of x^y, for a finite x above zero, given by its bits, and a finite y that isn't zero.
pow_positive :: (x_bits: u64, y: float64) -> u64 {
    // x = 2^k m, with m from sqrt(1/2) to sqrt(2).
    from := x_bits;
    k: s64 = -1023;
    if from <= POW_FRACTION {
        from = pow_bits(cast(float64) cast(s64) from); // Subnormal: exact, and 2^1074 times x
        k -= 1074;
    }
    k += cast(s64) (from >> 52);
    fraction := from & POW_FRACTION;
    m := pow_float(fraction | POW_ONE);
    if fraction > POW_ROOT_2 {
        m *= 0.5;
        k += 1;
    }

    // r = m n/128 - 1, exactly, as two float64s.
    n := cast(s64) (128.0 / m + 0.5);
    product := two_product(m, cast(float64) n * 0.0078125);
    r := two_sum(product.hi - 1.0, product.lo);

    // log(1 + r) = r - r^2/2 + r^3 (1/3 - r/4 + r^2/5 - ...). The first two terms are kept as two float64s.
    square := two_product(r.hi, r.hi);
    square.lo += 2.0 * r.hi * r.lo;
    cube := square.hi * r.hi * (POW_3RD - r.hi * (0.25 - r.hi * (POW_5TH - r.hi * (POW_6TH - r.hi * (POW_7TH - r.hi * (0.125 - r.hi * POW_9TH))))));
    two_terms := two_sum(r.hi, -0.5 * square.hi);
    natural := two_sum(two_terms.hi, cube);
    natural.lo += two_terms.lo + (r.lo - 0.5 * square.lo);

    // log2 x
    part := two_product(natural.hi, pow_float(POW_1_OVER_LN2[0]));
    part.lo += natural.hi * pow_float(POW_1_OVER_LN2[1]) + natural.lo * pow_float(POW_1_OVER_LN2[0]);
    whole := two_sum(cast(float64) k, pow_float(POW_LOG2[2 * (n - 91)]));
    sum := two_sum(whole.hi, part.hi);
    log2 := two_sum(sum.hi, sum.lo + whole.lo + (part.lo + pow_float(POW_LOG2[2 * (n - 91) + 1])));

    // Far past the ends of the range, or too close to 1 to differ from it. What's left keeps the products below in range.
    estimate := y * log2.hi;
    if estimate > 1025.0 return POW_INFINITY;
    if estimate < -1080.0 return 0;
    if estimate < 1.0e-18 && estimate > -1.0e-18 return POW_ONE;

    // y log2 x = e + j/64 + f
    power := two_product(y, log2.hi);
    power.lo += y * log2.lo;
    steps := cast(s64) (power.hi * 64.0 + (ifx power.hi < 0 then cast(float64) -0.5 else cast(float64) 0.5));
    j := steps & 63;
    e := (steps - j) / 64;
    f := (power.hi - cast(float64) steps * 0.015625) + power.lo;

    // 2^f - 1 = u + u^2/2 + u^3/6 + ..., with u = f log 2.
    u := f * pow_float(POW_LN2);
    rest := u + u * u * (0.5 + u * (POW_6TH + u * (POW_24TH + u * (POW_120TH + u * POW_720TH))));
    step := pow_float(POW_EXP2[2 * j]);
    result := two_sum(step, step * rest + pow_float(POW_EXP2[2 * j + 1])); // From just under 1 to just under 2

    if e > -1022 || (e == -1022 && result.hi >= 1.0) {
        exponent := cast(u64) (e + 1023);
        bits := pow_bits(result.hi) + (exponent << 52) - POW_ONE;
        return ifx bits > POW_INFINITY then POW_INFINITY else bits;
    }
    // The answer is subnormal: a whole number of 2^-1074. Adding this power of two makes the addition round to that, and
    // leaves the number in the last bits.
    base := cast(u64) (1 - e);
    base <<= 52;
    units := two_sum(pow_float(base), result.hi);
    return pow_bits(units.hi + (units.lo + result.lo)) - base;
}

// Each of these is the float64 nearest to the value, and the one nearest to what's left, from tools/oracle/pow.py. As
// bits, so that no compiler's reading of decimals can change them.
POW_1_OVER_LN2 :: u64.[0x3FF71547652B82FE, 0x3C7777D0FFDA0D24];
POW_LN2        : u64 : 0x3FE62E42FEFA39EF;

// 1/3, 1/5 and so on, the float64 nearest to each.
POW_3RD   : float64 : 0.33333333333333333;
POW_5TH   : float64 : 0.2;
POW_6TH   : float64 : 0.16666666666666667;
POW_7TH   : float64 : 0.14285714285714286;
POW_9TH   : float64 : 0.11111111111111111;
POW_24TH  : float64 : 0.041666666666666667;
POW_120TH : float64 : 0.0083333333333333333;
POW_720TH : float64 : 0.0013888888888888889;

// log2(128 / n), for n from 91 to 181.
POW_LOG2 :: u64.[
    0x3FDF804AE8D0CD02, 0xBC79CA1A3202B3D7, 0x3FDE7DF5FE538AB3, 0x3C73BED456B24ED1, 0x3FDD7E6C0ABC3579, 0xBC6E15A52A31604A,
    0x3FDC819DC2D45FE4, 0x3C6C4AEC56233279, 0x3FDB877C57B1B070, 0xBC501D98C3531027, 0x3FDA8FF971810A5E, 0x3C5817FD3B7D7E5D,
    0x3FD99B072A96C6B2, 0x3C7BCA36FD02DEF0, 0x3FD8A8980ABFBD32, 0x3C799AA6DF8B7D83, 0x3FD7B89F02CF2AAD, 0x3C68F89E2EB553B2,
    0x3FD6CB0F6865C8EA, 0x3C2B6D40900B2502, 0x3FD5DFDCF1EEAE0E, 0x3C710B5B643A6ECB, 0x3FD4F6FBB2CEC598, 0x3C7E393A16B94B52,
    0x3FD4106017C3ECA3, 0xBC7C658D602E66B0, 0x3FD32BFEE370EE68, 0x3C7968925E378D68, 0x3FD249CD2B13CD6C, 0x3C734107C0E54AED,
    0x3FD169C05363F158, 0x3C7C8D43E017579B, 0x3FD08BCE0D95FA38, 0xBC53D56EFE4338FE, 0x3FCF5FD8A9063E35, 0xBC6BDC0426C3C274,
    0x3FCDAC22D3E441D3, 0xBC0BA8B1F646AB12, 0x3FCBFC67A7FFF4CC, 0x3C2BC0AF7B82E7D7, 0x3FCA5094B54D2828, 0x3C6013B6EACEB921,
    0x3FC8A8980ABFBD32, 0x3C699AA6DF8B7D83, 0x3FC7046031C79F85, 0xBC60798D1AA21694, 0x3FC563DC29FFACB2, 0x3C390E41BCA6EF96,
    0x3FC3C6FB650CDE51, 0xBC67A6ED4E1B0936, 0x3FC22DADC2AB3497, 0xBC5696E2866C718E, 0x3FC097E38CE60649, 0x3C55D243EFD93259,
    0x3FBE0B1AE8F2FD56, 0x3C592CE9636C90A0, 0x3FBAED391AB6674E, 0x3C540238DE7EA9F1, 0x3FB7D60496CFBB4C, 0x3C59CED1447E30AD,
    0x3FB4C560FE68AF88, 0x3C2C141E66FAAAAD, 0x3FB1BB32A600549D, 0x3C298C5452BBCE74, 0x3FAD6EBD1F1FEBFE, 0x3C0155660710EB2A,
    0x3FA77394C9D958D5, 0x3C477970E03F821C, 0x3FA184B8E4C56AF8, 0x3C3491F06C085BC2, 0x3F9743EE861F3556, 0x3C2B2A41B08FBE06,
    0x3F872C7BA20F7327, 0x3C26D746128B1857, 0x0000000000000000, 0x0000000000000000, 0xBF86FE50B6EF0851, 0xBC2FE38DEC005E54,
    0xBF96E79685C2D22A, 0x3C3D6476077B9FBD, 0xBFA11CD1D5133413, 0x3C227EBAFB056CB9, 0xBFA6BAD3758EFD87, 0xBC389B03784B5BE1,
    0xBFAC4DFAB90AAB5F, 0x3C160E0F2C3388F0, 0xBFB0EB389FA29F9B, 0x3C530C22D15199B8, 0xBFB3AA2FDD27F1C3, 0x3C43FD9776F25ACF,
    0xBFB663F6FAC91316, 0xBC5F3314E0985116, 0xBFB918A16E46335B, 0x3C5463736DAC9317, 0xBFBBC84240ADABBA, 0xBC58ECB169B9465F,
    0xBFBE72EC117FA5B2, 0xBC3CBDB5D9DC29F2, 0xBFC08C588CDA79E4, 0x3C6A7610E40BD6AB, 0xBFC1DCD197552B7B, 0xBC67A9150C1E0E58,
    0xBFC32AE9E278AE1A, 0xBC4F51F2C075A74C, 0xBFC476A9F983F74D, 0xBC589C74A0B21FB6, 0xBFC5C01A39FBD688, 0x3C6817FD3B7D7E5D,
    0xBFC70742D4EF027F, 0xBC54E00E7D6BBF3E, 0xBFC84C2BD02F03B3, 0x3C116EDB88C4E2B5, 0xBFC98EDD077E70DF, 0xBC17D6746548B95C,
    0xBFCACF5E2DB4EC94, 0x3C401EE1343FE7CA, 0xBFCC0DB6CDD94DEE, 0xBC60389B662673FC, 0xBFCD49EE4C325970, 0x3C5B85A54D7EE2FD,
    0xBFCE840BE74E6A4D, 0x3C5C1B061571081E, 0xBFCFBC16B902680A, 0xBC51D46CCC53C278, 0xBFD0790ADBB03009, 0xBC7BC0C69A675517,
    0xBFD11307DAD30B76, 0x3C6A7B47D2C352D9, 0xBFD1AC05B291F070, 0xBC74A31CE1B7E328, 0xBFD24407AB0E073A, 0x3C7F6E91AD16ECFF,
    0xBFD2DB10FC4D9AAF, 0xBC7BC4DE8F631BCF, 0xBFD37124CEA4CDED, 0x3C63376649B4FC09, 0xBFD406463B1B0449, 0xBC7D6CBCD10948CD,
    0xBFD49A784BCD1B8B, 0x3C1B6D40900B2502, 0xBFD52DBDFC4C96B3, 0xBC7F73D83987F26D, 0xBFD5C01A39FBD688, 0x3C7817FD3B7D7E5D,
    0xBFD6518FE4677BA7, 0x3C5ADD8712376167, 0xBFD6E221CD9D0CDE, 0xBC75E35482D13DC1, 0xBFD771D2BA7EFB3C, 0x3C5B90132AEDDB58,
    0xBFD800A563161C54, 0xBC69575B04FA6FBD, 0xBFD88E9C72E0B226, 0x3C76D266D6CDC959, 0xBFD91BBA891F1709, 0x3C72D352BEA51E59,
    0xBFD9A802391E232F, 0xBC6A5DB68721CA61, 0xBFDA33760A7F6051, 0x3C78A0EFCA1A184F, 0xBFDABE18797F1F49, 0x3C5E5B8DAAA73A43,
    0xBFDB47EBF73882A1, 0x3C76FAE441C09D76, 0xBFDBD0F2E9E79031, 0x3C752EF4C737FBA5, 0xBFDC592FAD295B56, 0xBC7F9FB952BBBCCC,
    0xBFDCE0A4923A587D, 0x3C6B517AE88C2FD3, 0xBFDD6753E032EA0F, 0x3C1C141E66FAAAAD, 0xBFDDED3FD442364C, 0xBC73AEC658457C41,
    0xBFDE726AA1E754D2, 0xBC48A33C25E8E226, 0xBFDEF6D67328E220, 0xBC7F47806A0E4105, 0xBFDF7A8568CB06CF, 0x3C68F3673FFDD785,
    0xBFDFFD799A83FF9B, 0x3C718CE032F41D1E,
];

// 2^(j / 64), for j from 0 to 63.
POW_EXP2 :: u64.[
    0x3FF0000000000000, 0x0000000000000000, 0x3FF02C9A3E778061, 0xBC719083535B085D, 0x3FF059B0D3158574, 0x3C8D73E2A475B465,
    0x3FF0874518759BC8, 0x3C6186BE4BB284FF, 0x3FF0B5586CF9890F, 0x3C98A62E4ADC610B, 0x3FF0E3EC32D3D1A2, 0x3C403A1727C57B53,
    0x3FF11301D0125B51, 0xBC96C51039449B3A, 0x3FF1429AAEA92DE0, 0xBC932FBF9AF1369E, 0x3FF172B83C7D517B, 0xBC819041B9D78A76,
    0x3FF1A35BEB6FCB75, 0x3C8E5B4C7B4968E4, 0x3FF1D4873168B9AA, 0x3C9E016E00A2643C, 0x3FF2063B88628CD6, 0x3C8DC775814A8495,
    0x3FF2387A6E756238, 0x3C99B07EB6C70573, 0x3FF26B4565E27CDD, 0x3C82BD339940E9D9, 0x3FF29E9DF51FDEE1, 0x3C8612E8AFAD1255,
    0x3FF2D285A6E4030B, 0x3C90024754DB41D5, 0x3FF306FE0A31B715, 0x3C86F46AD23182E4, 0x3FF33C08B26416FF, 0x3C932721843659A6,
    0x3FF371A7373AA9CB, 0xBC963AEABF42EAE2, 0x3FF3A7DB34E59FF7, 0xBC75E436D661F5E3, 0x3FF3DEA64C123422, 0x3C8ADA0911F09EBC,
    0x3FF4160A21F72E2A, 0xBC5EF3691C309278, 0x3FF44E086061892D, 0x3C489B7A04EF80D0, 0x3FF486A2B5C13CD0, 0x3C73C1A3B69062F0,
    0x3FF4BFDAD5362A27, 0x3C7D4397AFEC42E2, 0x3FF4F9B2769D2CA7, 0xBC94B309D25957E3, 0x3FF5342B569D4F82, 0xBC807ABE1DB13CAD,
    0x3FF56F4736B527DA, 0x3C99BB2C011D93AD, 0x3FF5AB07DD485429, 0x3C96324C054647AD, 0x3FF5E76F15AD2148, 0x3C9BA6F93080E65E,
    0x3FF6247EB03A5585, 0xBC9383C17E40B497, 0x3FF6623882552225, 0xBC9BB60987591C34, 0x3FF6A09E667F3BCD, 0xBC9BDD3413B26456,
    0x3FF6DFB23C651A2F, 0xBC6BBE3A683C88AB, 0x3FF71F75E8EC5F74, 0xBC816E4786887A99, 0x3FF75FEB564267C9, 0xBC90245957316DD3,
    0x3FF7A11473EB0187, 0xBC841577EE04992F, 0x3FF7E2F336CF4E62, 0x3C705D02BA15797E, 0x3FF82589994CCE13, 0xBC9D4C1DD41532D8,
    0x3FF868D99B4492ED, 0xBC9FC6F89BD4F6BA, 0x3FF8ACE5422AA0DB, 0x3C96E9F156864B27, 0x3FF8F1AE99157736, 0x3C85CC13A2E3976C,
    0x3FF93737B0CDC5E5, 0xBC675FC781B57EBC, 0x3FF97D829FDE4E50, 0xBC9D185B7C1B85D1, 0x3FF9C49182A3F090, 0x3C7C7C46B071F2BE,
    0x3FFA0C667B5DE565, 0xBC9359495D1CD533, 0x3FFA5503B23E255D, 0xBC9D2F6EDB8D41E1, 0x3FFA9E6B5579FDBF, 0x3C90FAC90EF7FD31,
    0x3FFAE89F995AD3AD, 0x3C97A1CD345DCC81, 0x3FFB33A2B84F15FB, 0xBC62805E3084D708, 0x3FFB7F76F2FB5E47, 0xBC75584F7E54AC3B,
    0x3FFBCC1E904BC1D2, 0x3C823DD07A2D9E84, 0x3FFC199BDD85529C, 0x3C811065895048DD, 0x3FFC67F12E57D14B, 0x3C92884DFF483CAD,
    0x3FFCB720DCEF9069, 0x3C7503CBD1E949DB, 0x3FFD072D4A07897C, 0xBC9CBC3743797A9C, 0x3FFD5818DCFBA487, 0x3C82ED02D75B3707,
    0x3FFDA9E603DB3285, 0x3C9C2300696DB532, 0x3FFDFC97337B9B5F, 0xBC91A5CD4F184B5C, 0x3FFE502EE78B3FF6, 0x3C839E8980A9CC8F,
    0x3FFEA4AFA2A490DA, 0xBC9E9C23179C2893, 0x3FFEFA1BEE615A27, 0x3C9DC7F486A4B6B0, 0x3FFF50765B6E4540, 0x3C99D3E12DD8A18B,
    0x3FFFA7C1819E90D8, 0x3C874853F3A5931E,
];
