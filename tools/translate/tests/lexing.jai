// The tokens against Jacket's `Jai_Lexer`, an independent reader of the same language, over real files: this repository's tools and libraries.
// Jai_Lexer can't read every file (see read_syntax), so those it gives up on are only counted.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
Lexing :: #import "Jai_Lexer";

tokens_are_where_jai_lexer_says :: (t: *Test) {
    push_allocator(temp);
    root := tprint("%../../..", #filepath);
    files, skipped, tokens := 0;
    for folder: string.["tools", "libs/dsp", "libs/midi", "libs/realtime", "libs/testkit", "bindings/sqlite", "bindings/zstd", "bindings/lv2", "bindings/clap/c"] {
        for path: file_list(tprint("%/%", root, folder), recursive = true) {
            if !ends_with(path, ".jai") || contains(path, "/.build/") continue;
            text, ok := read_entire_file(path);
            require(ok, path);
            mine, read, message := Translate.token_ranges(text);
            expect(read, tprint("%: %", path, message));
            theirs, could := ranges_of_jai_lexer(text);
            if !could { skipped += 1; continue; }
            files += 1;
            tokens += mine.count;
            for 0..min(mine.count, theirs.count)-1 if mine[it] != theirs[it] {
                fail(t, tprint("% at byte %: % here, % there", path, mine[it].x, range_text(text, mine[it]), range_text(text, theirs[it])));
                break;
            }
            expect_equal(mine.count, theirs.count, path);
        }
    }
    expect(files > 300 && tokens > 100000, tprint("only % files and % tokens compared", files, tokens));
    expect(skipped * 10 < files, tprint("% files skipped", skipped));
} @test

what_jai_lexer_cannot_read :: (t: *Test) {
    push_allocator(temp);
    text := "a :: \"\\e[0m \\%\"; b: int; @default('a b)') c :: `d\\ 1..2 1.5 .5 1.5e-3 0x1e-3 x.y #string,cr END\n \" \nEND; ---";
    ranges, ok := Translate.token_ranges(text);
    expect(ok);
    words: [..] string;
    for ranges array_add(*words, slice(text, it.x, it.y - it.x));
    expect_equal(join(..words, "|"), "a|::|\"\\e[0m \\%\"|;|b|:|int|;|@default('a b)')|c|::|`d|\\|1|..|2|1.5|.5|1.5e-3|0x1e|-|3|x|.|y|#string,cr END\n \" \nEND|;|---");
} @test

what_is_not_closed_is_an_error :: (t: *Test) {
    push_allocator(temp);
    for string.["\"", "/* /* */", "#string END\nEN", "@a(b", "(", "f(]", "}", "#string"] {
        result := Translate.translate_text(it);
        expect(!result.ok && result.error.count > 0, it);
        expect(result.text.data == it.data, "the text comes back as it was");
    }
} @test

#scope_file

Range :: Translate.Range;

operator == :: (a: Range, b: Range) -> bool { return a.x == b.x && a.y == b.y; }

range_text :: (text: string, r: Range) -> string { return slice(text, r.x, r.y - r.x); }

ranges_of_jai_lexer :: (text: string) -> [..] Range, bool {
    ranges: [..] Range;
    // It prints what it can't read, so don't let it meet that.
    for string.["\\%", "\\e", "@default(", "@check(", "#!"] if contains(text, it) return ranges, false;
    starts: [..] int;
    array_add(*starts, 0);
    for text if it == #char "\n" array_add(*starts, it_index + 1);
    lexer: Lexing.Lexer;
    Lexing.set_input_from_string(*lexer, text);
    after_hash := false;
    while true {
        token := Lexing.peek_next_token(*lexer);
        if token.type == .END_OF_INPUT break;
        r := Range.{starts[token.l0 - 1] + token.c0 - 1, starts[token.l1 - 1] + token.c1 - 1};
        word := token.type == .IDENT || token.type >= .KEYWORD_IF;
        if after_hash && word && ranges[ranges.count - 1].y == r.x ranges[ranges.count - 1].y = r.y;
        else array_add(*ranges, r);
        after_hash = token.type == cast(Lexing.Token_Type) #char "#";
        // It takes a letter outside ASCII for a mark of its own.
        if token.type < .IDENT && text[r.x] >= 0x80 return ranges, false;
        Lexing.eat_token(*lexer);
    }
    return ranges, !lexer.reported_error;
}
