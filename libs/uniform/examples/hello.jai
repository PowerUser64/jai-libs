// Finds dates in a text, with their groups, rewrites them, and shows what an error looks like.
#import "Basic";
#import "uniform";

main :: () {
    text := "Released 2026-12-11, patched 2027-01-02 and 2027-02-28.";

    date, error := compile_regex("(?P<year>\\d{4})-(?P<month>\\d\\d)-(\\d\\d)");
    defer close(*date);
    if error.kind != .NONE {
        print("%\n", error_text(error));
        exit(1);
    }

    for find_all(*date, text) print("% at %\n", it.text, it.start);

    groups, found := find_groups(*date, text);
    defer array_free(groups);
    if found print("the first one's year is %\n", groups[group_index(*date, "year")].text);

    rewritten := replace_all(*date, text, "$3/${month}/${year}");
    defer free(rewritten);
    print("%\n", rewritten);

    _, error = compile_regex("\\d{4}-(\\d\\d");
    print("%\n", error_text(error));
}
