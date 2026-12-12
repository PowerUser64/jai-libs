// Internal to `sqlite/orm`: don't import it. Its names may change or go at any time. What a program needs, `Orm_Json`, `make_json` and the
// other procedures for it, is in `sqlite/orm`.
//
// JSON text for the ORM's `@json` members, and nothing else: values of plain types to text and back, following the notes in
// the stored struct.
//
// Written for this repository, so that the ORM needs no module that only one compiler has. It writes the same text as
// Jacket's `Extensions/Json`, which the ORM used before, and reads everything that writes, because databases from then must
// still open. That was worked out from that module's documentation and from what it does when run, and none of its code is
// here. `tests/compare.jai` runs the two side by side. The float conversion is ported from two other projects, which
// `floats.jai` names. The names of the options come from Rust's serde, as they do there.
//
// Where the two differ, beyond the options and types this doesn't have (`json_problem` refuses those while compiling):
//   - Infinity can't be written. There it becomes `null`, which could never be read back.
//   - `null` reads as NaN where a float belongs, since that is what a NaN is written as.
//   - A number reads as an enum, since that is what a value without a name is written as.
//   - A member left out by `skip_serializing_if` reads as empty or zero, with or without `default`.
//   - A `#type,distinct` or `#type,isa` is stored as its base. That didn't compile there.
//   - A `Table`'s keys are written in order. There they come in the table's, which depends on how it was filled.
//   - Values nested deeper than JSON_MAX_DEPTH can't be written, as they couldn't be read.
//
// The files: `notes.jai` reads types and notes while compiling, `write.jai` and `read.jai` are the two directions,
// `value.jai` is `Orm_Json`, which holds any JSON, and `table.jai` is for `Table(string, T)`. `floats.jai` turns floats to and from decimal, and `powers.jai` is its table.

// How deep arrays and objects may nest.
JSON_MAX_DEPTH :: 256;

// `value` as JSON, in temporary storage. `problem` is why it can't be, if it can't, and names the place. `name` starts
// that place's path.
json_text :: (value: *$T, name := "") -> text: string, problem: string {
    w: Json_Writer;
    write_value(*w, value, .NAMES);
    text: string;
    text.data = w.data;
    text.count = w.count;
    if w.problem {
        place := describe_place(text, w.problem_at, name);
        empty: string;
        return empty, tprint("%: %", place, w.problem);
    }
    return text, "";
}

// Reads `text` into `out`, which must hold its type's defaults. Returns why it can't be read, or "": what is wrong, the path
// to it, starting with `name`, and the byte it starts at. Strings and arrays are in temporary storage. After a failure, `out`
// holds a part of the value.
json_read :: (text: string, out: *$T, name := "") -> problem: string {
    r: Json_Reader;
    start_reading(*r, text);
    if read_value(*r, out, .NAMES) {
        skip_space(*r);
        if r.at == r.end return "";
        fail(*r, r.at, tprint("expected nothing more, not %", describe_byte(*r)));
    }
    return tprint("%: % (at byte %)", describe_place(text, r.problem_at, name), r.problem, r.problem_at);
}

// What a float32 is once it has been in JSON, where it's written as its shortest decimal, and is read by something that only has float64:
// 0.1 is 0.1 then, and not 0.10000000149011612. Two float32 in order are still in order.
float32_in_json :: (value: float32) -> float64 {
    copy := value;
    text, problem := json_text(*copy);
    out: float64 = cast(float64) value;
    if !problem json_read(text, *out);    // Infinity has no text, and stays what it is.
    return out;
}

#load "value.jai";
#load "table.jai";
#load "notes.jai";
#load "write.jai";
#load "read.jai";
#load "floats.jai";
#load "powers.jai";

#scope_module

#import "Basic";
#import "String";
#import "Compiler";
#import "Hash_Table";
Print :: #import "Program_Print";
#import "sqlite";    // For copy_row and free_row.
