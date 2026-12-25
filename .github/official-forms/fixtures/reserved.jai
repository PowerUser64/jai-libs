// Words of the language as names. Round 9: the enum members `continue ::` (zstd) and `case ::` (kbtextshape). Round 18: `.continue` as an argument (zstd 1.6.0-1).
Directive :: enum u32 {
    continue :: 0;   // expect: P15
    end :: 1;
    ZSTD_e_continue :: continue;
    ZSTD_e_end :: end;
}
Tag :: enum u32 { calt :: 1; case :: 2; }   // expect: P15
Held :: struct { case: int; type: int; kind := 0; interface: int; }   // expect: P15

stream :: (d: Directive) -> int { return cast(int) d; }

feed :: () -> int { return stream(.continue); }   // expect: P15
compare :: (d: Directive) -> bool { return d == .continue || d == Directive.ZSTD_e_continue; }   // expect: P15
named :: () -> Directive { return Directive.continue; }   // expect: P15
tag :: () -> Tag { return Tag.case; }   // expect: P15

// What stays: the words as words, other names, words that weren't tried (`interface`), and the words in comments and strings (.continue, .case).
fine :: (d: Directive, h: Held) -> int {
    for 1..3 { if it == 2 continue; if it == 3 break; }
    if d == {
        case .end; return 1;
        case .ZSTD_e_continue; return 2;
    }
    _continue := 1;
    x := h.kind + h.type + h.interface + _continue;
    ys := int.[1, 2];
    for ys x += it;
    z := cast(int) d;
    text := ".continue and .case, E.case";
    return x + z + text.count;
}
