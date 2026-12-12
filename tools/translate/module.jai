// Translates Jai as Jacket accepts it into Jai that the official compiler accepts too, by editing the source text in place:
// comments and layout stay. Every result still compiles on Jacket, so there's one source for both compilers.
//
//     Translate :: #import,dir "../../../tools/translate";
//     t := Translate.translate_text(text, "c/module.jai");
//     // t.text is the translated text; t.changes says what changed, t.problems what couldn't be.
//
// translate.jai, beside this file, is the command around it: run it for the list of options.
//
// What is translated, and what is only reported, is in rules.jai: each rule names its evidence. A rule exists only for a
// difference someone has shown on the official compiler (docs/OFFICIAL_JAI_COMPATIBILITY.md and the probes in tests/official).
//
// Where the knowledge comes from:
// - The tokens of the text, read as Jacket's lexer reads them, so nothing in a comment, string or here-string is ever taken for code.
//   They say where things are, and are enough for the rules about syntax.
// - The compiler, when the caller gives `Facts` (see facts.jai): how many values the call in `return f();` returns, and
//   whose `NewArray` is called. Only a metaprogram can gather them, so `translate_text` alone does without. It then
//   translates what the text settles, and reports the rest.
//
// Allocations: everything in a Translation comes from context.allocator. Translating many files suits a pool.

#load "syntax.jai";
#load "rules.jai";
#load "facts.jai";

// One edit, described by its rule and the line it starts on, in the text given.
Change :: struct {
    rule: Rule;
    line: int;
    message: string;
}

// Something the official compiler rejects or lacks (or may: see `kind`) that can't be translated.
Problem :: struct {
    kind: Problem_Kind;
    rule: Rule;
    line: int;
    message: string;
}

Problem_Kind :: enum u8 {
    // The official compiler rejects this form, and no equivalent is known, or only a person can choose it.
    REJECTED;
    // It depends on something the compiler knows and wasn't asked, or this code isn't compiled for any target it was asked about.
    UNDECIDED;
    // A feature that the official compiler doesn't have, or that behaves differently there: shown by a probe, or Jacket itself says the module is its
    // own. Not a matter of syntax.
    MISSING;
    // A feature that Jacket's audit finds in no public code for the official compiler, and describes as its own design. Probably missing
    // there, but nobody has tried.
    PROBABLY_MISSING;
    // No probe has asked about this form, so it is neither changed nor known to be fine.
    UNPROBED;
}

Edit :: struct {
    start, end: int;   // byte offsets in the original text
    text: string;      // what replaces them
    rule: Rule;
}

Translation :: struct {
    ok: bool;          // false when the text couldn't be read as Jai: `error` says why, and `text` is the original
    error: string;
    text: string;      // the original, the same memory, when nothing changed
    edits: [..] Edit;  // in the order of the text
    changes: [..] Change;
    problems: [..] Problem;
    asks_compiler: bool;   // something in it may be a problem, though the text gives no reason to say so
}

// Is the problem certain, or only possible? Nothing found at all doesn't mean a file works on the official compiler: only running it there shows that.
is_known :: (kind: Problem_Kind) -> bool { return kind == .REJECTED || kind == .MISSING; }

// A procedure of Jacket's standard library that something of our own replaces exactly. `with` is what to call, as an expression: the file must be
// able to see it. There are none yet. Only calls that the compiler says go to the standard library are replaced.
Replacement :: struct {
    name: string;
    with: string;
}

Options :: struct {
    facts: *Facts;                  // from gather_facts
    systems := OS_ALL;              // which systems the whole file is compiled for, when the caller knows: OS_WINDOWS | OS_LINUX | OS_MACOS
    replacements: [] Replacement;
}

// `path` names the file in the facts, and must then be absolute.
translate_text :: (text: string, path := "", options := Options.{}) -> Translation {
    result: Translation;
    result.text = text;

    syntax: Syntax;
    ok, message := read_syntax(*syntax, text);
    defer free_syntax(*syntax);
    if !ok {
        result.error = message;
        return result;
    }

    t: Translator;
    t.syntax = *syntax;
    t.result = *result;
    t.all_facts = options.facts;
    if options.facts t.facts = find_file(options.facts, path);
    t.replacements = options.replacements;
    t.systems = options.systems;
    if t.facts && t.facts.systems t.systems &= t.facts.systems | ~options.facts.asked;   // about the others, nothing is known
    apply_rules(*t);

    result.ok = true;
    if result.edits.count result.text = apply_edits(text, *result.edits);
    return result;
}

// What could the compiler say that would change the translation? Nothing for nearly every file that already suits both compilers, and then there's
// no need to compile it.
Wanted :: enum u8 { NOTHING; SYSTEMS; CODE; }

wanted_facts :: (text: string, replacements: [] Replacement = .[]) -> Wanted {
    t := translate_text(text, options = .{replacements = replacements});
    if t.asks_compiler return .CODE;
    wanted := Wanted.NOTHING;
    for t.changes {
        if it.rule == .RETURN_FORWARD return .CODE;
        if it.rule == .LIBRARY_NAME wanted = .SYSTEMS;
    }
    for t.problems {
        if it.kind == .UNDECIDED || it.rule == .RETURN_FORWARD || it.rule == .NEW_INITIALIZED return .CODE;
        if it.rule == .LIBRARY_NAME wanted = .SYSTEMS;
    }
    return wanted;
}

// For a generator: the translation of the text it's about to write. Prints and exits with 1 if anything was left that the official
// compiler rejects, so a generator's output never gets worse unnoticed. `path` is only for the messages.
translate_generated :: (text: string, path: string) -> string {
    t := translate_text(text, path);
    left := what_is_left(t, path);
    if left {
        print("%", left);
        exit(1);
    }
    return t.text;
}

// The same for a generator that has just written the file.
translate_generated_file :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok exit(1);
    if !write_entire_file(path, translate_generated(text, path)) exit(1);
}

// Empty if the translation has nothing the official compiler rejects or may reject.
what_is_left :: (t: Translation, path: string) -> string {
    if !t.ok return tprint("%: can't be read as Jai: %\n", path, t.error);
    if !t.problems return "";
    b: String_Builder;
    for t.problems print_to_builder(*b, "%:%: % [%]\n", path, it.line, it.message, it.rule);
    print_to_builder(*b, "%: % forms that the official Jai compiler doesn't accept, or may not, are left\n", path, t.problems.count);
    return builder_to_string(*b,, temp);
}

#scope_module

#import "Basic";
#import "File";
#import "Hash_Table";
#import "String";

// Sorts the edits, and checks that none overlap: that would be a mistake in a rule, and the result would be garbage.
apply_edits :: (text: string, edits: *[..] Edit) -> string {
    // Insertion sort: rules run in the order of the text, so nearly sorted already. It keeps the order of edits at one place.
    for i: 1..edits.count-1 {
        e := (edits.*)[i];
        j := i - 1;
        while j >= 0 && (edits.*)[j].start > e.start { (edits.*)[j + 1] = (edits.*)[j]; j -= 1; }
        (edits.*)[j + 1] = e;
    }
    b: String_Builder;
    at := 0;
    for edits.* {
        assert(it.start >= at && it.end >= it.start && it.end <= text.count, "translate: edits overlap");
        append(*b, slice(text, at, it.start - at));
        append(*b, it.text);
        at = it.end;
    }
    append(*b, slice(text, at, text.count - at));
    return builder_to_string(*b);
}
