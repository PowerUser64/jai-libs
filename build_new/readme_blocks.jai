// The programs in a README.md, which `test` builds and runs: readme_programs.jai. This reads the Markdown. A block is a fenced one, of three or more backticks or tildes, also when it's
// indented, as in a numbered step. Its lines lose as many spaces as its fence has before it. The words after the fence say what it is, as the READMEs are written:
//
//     ```jai             a whole program, with a `main`. It's built and run, in a folder of its own that's empty
//     ```jai,no_run      a whole program that's built and not run, as it needs a device, a model or a file
//     ```jai,ignore      a part of a program, which is neither
//
// A plain ```jai without a `main` is a part of one too, in a README that doesn't say so yet: it's skipped, with a word about it. Blocks in other languages are passed over, and so is
// what's inside them, so that a ```jai shown in a ````md block isn't taken for one.

Readme_Block :: struct {
    line: int;               // of the opening fence, from 1
    options: [..] string;    // after jai
    code: [..] string;       // its lines, without the fence's indentation
    has_main: bool;          // a line of it begins with `main ::`
    problem: string;
}

// The ```jai blocks of a Markdown text. What looks like one and can't be taken has a problem, so that none is left out without a word.
readme_blocks_in :: (text: string) -> [..] Readme_Block {
    all: [..] Readme_Block;
    current: Readme_Block;
    inside, counts := false;
    fence: u8;               // ` or ~
    marks, indent: int;      // of the opening fence: how many, and the spaces before them
    for lines_of(text) {
        if inside {
            spaces := leading_spaces(it);
            rest := from(it, spaces);
            if fence_length(rest, fence) >= marks && !trimmed(from(rest, fence_length(rest, fence))).count {
                if counts array_add(*all, current);
                inside = false;
                continue;
            }
            if counts {
                line := from(it, ifx spaces < indent then spaces else indent);
                if begins(line, "main") && begins(trimmed(from(line, 4)), "::") current.has_main = true;
                array_add(*current.code, line);
            }
            continue;
        }
        spaces := leading_spaces(it);
        rest := from(it, spaces);
        if !rest.count continue;
        fence = rest[0];
        if fence != #char "`" && fence != #char "~" continue;
        marks = fence_length(rest, fence);
        if marks < 3 continue;
        info := from(rest, marks);
        if fence == #char "`" && find_byte(info, #char "`") >= 0 continue;    // code in a line of text, such as ```jai`
        inside = true;
        indent = spaces;
        current = .{};
        current.line = it_index + 1;
        words := fence_words(info);
        language := ifx words.count then words[0] else "";
        counts = language == "jai" || language == "Jai" || language == "JAI";
        if !counts continue;
        if language != "jai" current.problem = tprint("its language is written \"%\", and GitHub and this build look for \"jai\"", language);
        for words if it_index {
            if it != "no_run" && it != "ignore" current.problem = tprint("this build doesn't know `%` after ```jai: a README has ```jai, ```jai,no_run or ```jai,ignore", it);
            array_add(*current.options, it);
        }
    }
    if inside && counts { current.problem = "the file ends before it does"; array_add(*all, current); }
    return all;
}

// What's to be done with one, and for a block that's skipped, why.
Readme_Way :: enum { RUN; BUILD; SKIP; WRONG; }

readme_way :: (b: Readme_Block) -> Readme_Way, why: string {
    if b.problem.count           return .WRONG, b.problem;
    if has(b.options, "ignore")  return .SKIP, "it's a part of a program (```jai,ignore)";
    if !b.has_main               return .SKIP, "it has no `main`, so it's taken for a part of a program. A README says so with ```jai,ignore";
    if has(b.options, "no_run")  return .BUILD, "";
    return .RUN, "";
}

// The libraries that a block's #import lines name, in their order, as "zstd" for `#import "zstd";` and `Orm :: #import "sqlite/orm";`. Only the first part of a name counts, and
// `is_library` says which are this repository's.
readme_imports :: (b: Readme_Block, is_library: (name: string) -> bool) -> [..] string {
    names: [..] string;
    for b.code {
        at := find(it, "#import");
        if at < 0 continue;
        comment := find(it, "//");
        if comment >= 0 && comment < at continue;
        rest := trimmed(from(it, at + "#import".count));
        if !begins(rest, "\"") continue;    // #import,file and the like take a path, not a module
        rest = from(rest, 1);
        end := find_byte(rest, #char "\"");
        if end < 0 continue;
        name := cut(rest, 0, end);
        slash := find_byte(name, #char "/");
        if slash >= 0 name = cut(name, 0, slash);
        if is_library(name) add_once(*names, copy_string(name));
    }
    return names;
}

#scope_file

leading_spaces :: (line: string) -> int {
    count := 0;
    while count < line.count && line[count] == #char " " count += 1;
    return count;
}

fence_length :: (text: string, fence: u8) -> int {
    count := 0;
    while count < text.count && text[count] == fence count += 1;
    return count;
}

// "jai,no_run ignore" has three.
fence_words :: (text: string) -> [..] string {
    words: [..] string;
    for parts_of(text, #char ",") for part: parts_of(it, #char " ") if trimmed(part).count array_add(*words, trimmed(part));
    return words;
}
