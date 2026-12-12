// A file with nothing to translate comes out as it went in: the same memory, not merely the same bytes. Over the whole repository, and over texts made to
// break it. Where something is to be translated, everything else in the file still comes out unchanged.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";

STILL_WITH_ENUM_VALUES :: string.["bindings/chromaprint/module.jai", "bindings/llvm-faust/module.jai", "bindings/sqlite/examples/orm.jai", "bindings/sqlite/orm/tests/fail_support/models.jai",
    "bindings/sqlite/orm/tests/helpers.jai", "bindings/sqlite/orm/tests/realworld.jai", "bindings/sqlite/tests/basics.jai"];

every_file_of_the_repository_comes_out_unchanged :: (t: *Test) {
    root := tprint("%../../..", #filepath);
    kept, kept_error := read_kept(,, temp);
    require(!kept_error, kept_error);
    was_as_kept := NewArray(kept.count, bool,, temp);
    files := 0;
    for folder: string.["bindings", "libs", "ports", "tests", "tools", "build.jai"] {
        paths := string.[tprint("%/%", root, folder)];
        listed: [] string = paths;
        if folder != "build.jai" listed = file_list(paths[0], recursive = true, follow_directory_symlinks = false,, temp);
        for path: listed {
            if !ends_with(path, ".jai") || contains(path, "/.build/") || contains(path, "\\.build\\") continue;
            text, ok := read_entire_file(path,, temp);
            require(ok, path);
            result := Translate.translate_text(text,, allocator = temp);
            expect(result.ok, tprint("%: %", path, result.error));
            files += 1;
            within := replace(slice(path, root.count + 1, path.count - root.count - 1), "\\", "/",, temp);
            for kept if it.path == within was_as_kept[it_index] = is_as_kept(result, it.rules);
            if !result.edits { expect(result.text.data == text.data && result.text.count == text.count, path); continue; }
            // Only what kept.txt names may have something left to translate, and just that.
            allowed := false;
            for kept if it.path == within allowed = true;
            // Until ci/official-round9 is merged, where these have `::`. Then the list goes.
            if array_find(STILL_WITH_ENUM_VALUES, within) { allowed = true; for result.changes if it.rule != .ENUM_VALUE allowed = false; }
            expect(allowed, tprint("%: something to translate: %", path, result.changes[0].message));
        }
    }
    // A line of kept.txt that nothing needs is a mistake, except where the probes aren't in the repository at all.
    if is_directory(tprint("%/tests/official", root)) for kept expect(was_as_kept[it_index], tprint("kept.txt: % isn't there, or doesn't hold %", it.path, it.rules));
    expect(files > 900, tprint("only % files", files));
} @test

// Each with nothing to translate, though what it holds looks like it.
difficult_texts_come_out_unchanged :: (t: *Test) {
    push_allocator(temp);
    CASES :: string.[
        "",
        "\n",
        "x :: 1;",                                                  // no final newline
        "x :: 1;\r\ny :: 2;\r\n",
        "x :: 1;\r\ny :: 2;\nz :: 3;\r",                            // mixed line ends
        "\tf :: () {\t\n\t \treturn;\t}\t\n",
        "\xEF\xBB\xBFx :: 1;\n",                                    // a byte order mark
        "\xEF\xBB\xBF#!/usr/bin/env jaic\nx :: 1;\n",
        "// \xFF\xFE\xC0 not UTF-8\nx :: \"\x80\xFF\";\n/* \xC3 */\n",
        "caf\xC3\xA9 :: \"\xE2\x82\xAC\";\n",
        "#!/usr/bin/env jaic \" /* #assert(a, \"b\")\nx :: 1;\n",
        "#!/usr/bin/env jaic",
        "/* /* #assert(a, \"b\") */ `return \" */ x :: 1; // /* \"\n",
        "x :: #string END\n#assert(a, \"b\");\n `return \" /*\nENDING\nEND\ny :: 1;\n",
        "x :: #string,cr END\r\n#system_library \"m\";\r\n\tEND;\r\n",
        "x :: #string // a comment\n  /* and /* another */ */ END\n`return\nEND;",
        "x :: \"a \\\" b\\\\\"; y :: \"#assert(a, \\\"b\\\")\";\n",
        "x :: \"\\e[0m \\% %%\"; @a_note(\"b) c\", (d e)) @another\n",
        "x :: \"over\ntwo lines\";\n",
        "a\\ b :: 1; c := a.*; d := .{1, .[2]}; e := 1..2; g := 0h7fc00000;\n",
        "x :: 1;\x00y :: 2;\n",                                     // a zero byte
        "x :: 1;\xC2\xA0y :: 2;\f\v\n",                             // a no-break space, and other blanks
    ];
    for CASES {
        result := Translate.translate_text(it);
        expect(result.ok, tprint("case %: %", it_index, result.error));
        expect(!result.edits && !result.changes && !result.problems, tprint("case %", it_index));
        expect(result.text.data == it.data && result.text.count == it.count, tprint("case %", it_index));
    }
} @test

// The same texts with one thing to translate after them, and before them: only that changes.
around_a_translation_nothing_changes :: (t: *Test) {
    push_allocator(temp);
    BEFORE :: "#assert(size_of(int) == 8, \"a\");";
    AFTER  :: "#assert size_of(int) == 8 \"a\";";
    for text: string.[
        "x :: 1;\r\n\ty :: 2;\r\n", "\xEF\xBB\xBFx :: 1;\n", "// \xFF\xFE\xC0\nx :: \"\x80\";\n", "/* /* \" */ */\n", "x :: #string END\n\xFF `return \"\nEND;\n",
        "\t \t\n\n\n", "x :: \"\\e\\%\";\n", "a :: 1; @b(c d)\n", "#!/usr/bin/env jaic\n",
    ] {
        for at_the_end: bool.[true, false] {
            if !at_the_end && begins_with(text, "#!") continue;
            given  := ifx at_the_end then join(text, BEFORE) else join(BEFORE, "\n", text);
            wanted := ifx at_the_end then join(text, AFTER) else join(AFTER, "\n", text);
            result := Translate.translate_text(given);
            expect(result.ok && result.edits.count == 3, tprint("\"%\": %", text, result.error));
            expect(result.text == wanted, tprint("got \"%\"", result.text));
        }
    }
} @test
