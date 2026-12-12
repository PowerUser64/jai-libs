// tree-sitter imports Jacket's module of this name, for the patterns of `#match?` in queries. The official compiler has none, and the library
// is getting another. This one only lets the rest of it compile: every pattern is refused, so tests of `#match?` fail.
Regex :: struct { unused: int; }
Error :: struct { message: string; }
compile :: (pattern: string) -> Regex, bool, Error {
    r: Regex;
    e: Error;
    e.message = "the kit has no regular expressions";
    return r, false, e;
}
is_match :: (r: Regex, text: string) -> bool { return false; }
free_regex :: (r: *Regex) {}
