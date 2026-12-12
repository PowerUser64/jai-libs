// A @json member: our own JSON code, through type info and notes.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Mode :: enum u8 { LIGHT; DARK; }
Prefs :: struct @json(rename_all=camelCase) {
    font_size: int = 12;
    mode: Mode;
    scale: float64 = 1.1;
    tags: [] string; @json(skip_serializing_if=empty)
}
Profile :: struct @table(profiles) { id: s64; @primary_key prefs: Prefs; @json }

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    create_table(db, Profile);
    stored, err := insert(db, Profile.{prefs = .{mode = .DARK, tags = string.["a", "b"]}});
    defer free_row(*stored);
    text := query_value(db, string, "select prefs from profiles");
    if text != "{\"fontSize\":12,\"mode\":\"DARK\",\"scale\":1.1,\"tags\":[\"a\",\"b\"]}" { print("FAIL wrote % %\n", text, err.message); return; }
    if err.kind || stored.prefs.mode != .DARK || stored.prefs.scale != 1.1 || stored.prefs.tags.count != 2 || stored.prefs.tags[1] != "b" { print("FAIL read % %\n", stored.prefs, err.message); return; }
    print("PASS 06_json\n");
}
