// Writes what this binding takes from Unicode's data files, all of version 17.0.0. Maintainers only:
//   jaic tools/make_unicode.jai -interp
// Downloads them into .build/unicode, each with a pinned SHA-256. Tests read what it wrote and never download anything.
//
//   tests/unicode/emoji.txt   the code points of every emoji in emoji-test.txt, without the names
#load "../../../tools/build_common.jai";

VERSION :: "17.0.0";
CACHE :: ".build/unicode";

Source :: struct { path: string; sha256: string; }
EMOJI_TEST :: Source.{ "emoji/emoji-test.txt", "1d8a944f88d7952f7ef7c5167fef3c67995bcae24543949710231b03a201acda" };

main :: () {
    set_working_directory(tprint("%..", #filepath));
    make_directory_if_it_does_not_exist("tests/unicode", recursive = true);
    write_emoji();
}

// The file's text, downloaded once. A pinned hash, so that the same data comes out whenever this runs.
fetch :: (source: Source) -> string {
    path := tprint("%/%", CACHE, path_filename(source.path));
    make_directory_if_it_does_not_exist(CACHE, recursive = true);
    url := tprint("https://www.unicode.org/Public/%/%", VERSION, source.path);
    if !file_exists(path) download(url, path);
    text, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    actual := sha256_hex(cast([] u8) text);
    if actual != source.sha256 die("sha256 mismatch for %: expected %, got %. If it's an unfinished download, delete %.", url, source.sha256, actual, path);
    return text;
}

write_text :: (path: string, builder: *String_Builder) {
    text := builder_to_string(builder);
    if !write_entire_file(path, text) die("cannot write %", path);
    print("wrote %, % bytes\n", path, text.count);
}

// Every file made here says where it's from. Unicode's license asks for its notice beside the data or in the documentation.
append_notice :: (builder: *String_Builder, comment: string, source: string) {
    print_to_builder(builder, "% From Unicode %'s %. © 1991-2026 Unicode, Inc., under the Unicode License V3: see vendor/licenses/Unicode-LICENSE.txt.\n", comment, VERSION, source);
    print_to_builder(builder, "% Made by tools/make_unicode.jai. Don't edit it.\n", comment);
}

// The lines of a Unicode data file that hold data, without comments.
data_lines :: (text: string) -> [] string {
    lines: [..] string;
    for split(text, "\n") {
        _, line := split_from_left(it, "#");
        line = trim(line);
        if line array_add(*lines, line);
    }
    return lines;
}

write_emoji :: () {
    out: String_Builder;
    append_notice(*out, "#", "emoji-test.txt");
    count := 0;
    for data_lines(fetch(EMOJI_TEST)) {
        found, points := split_from_left(it, ";");
        if !found die("emoji-test.txt: no status in \"%\"", it);
        print_to_builder(*out, "%\n", trim(points));
        count += 1;
    }
    // What the file says of itself: the sum of its "# ... subtotal" lines.
    if count != 5225 die("emoji-test.txt: % emoji, expected 5225", count);
    write_text("tests/unicode/emoji.txt", *out);
}
