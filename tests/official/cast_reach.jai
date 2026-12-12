// Question: what does a cast take in of what follows it: `cast(u8) a & b`, `^`, `>>`, `%`, and `+`, `-`, `*`, `/`? `|` and `<<` are taken in (rounds 10 and 11), and are here as controls.
#import "Basic";

ID :: "cast_reach";

// With b a u16, `(cast(u8) a) & b` is a u16, and `cast(u8) (a & b)` a u8. For a shift, it's the value that tells: 0xff >> 4 is 0x0f, and 0x1ff >> 4 is 0x1f.
reach :: ($T: Type) -> string { return ifx T == u8 then "all" else "the first"; }

main :: () {
    a: u16 = 0x1ff;
    b: u16 = 4;
    or_ := cast,trunc(u8) a | b;
    and_ := cast,trunc(u8) a & b;
    xor_ := cast,trunc(u8) a ^ b;
    rest := cast,trunc(u8) a % b;
    plus := cast,trunc(u8) a + b;
    minus := cast,trunc(u8) a - b;
    times := cast,trunc(u8) a * b;
    over := cast,trunc(u8) a / b;
    right := cast,trunc(u8) a >> b;
    c: u8 = 0x81;
    left := cast(u64) c << 9;
    print("INFO %: | %, & %, ^ %, \% %, + %, - %, * %, / %, >> %, << %\n", ID,
        reach(type_of(or_)), reach(type_of(and_)), reach(type_of(xor_)), reach(type_of(rest)), reach(type_of(plus)), reach(type_of(minus)),
        reach(type_of(times)), reach(type_of(over)), ifx right == 0x1f then "all" else "the first", ifx left == 0x10200 then "the first" else "all");
}
