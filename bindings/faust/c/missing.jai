// What link.jai says when the archive isn't there, as procedures, so that a test can ask for it without taking the archive away (tests/faust_tests.jai).

// `host` is the archive for the machine that compiles, and `target` the one for the machine that the program is for. `folder` is where this file is, and `there` whether the target's archive is.
// "" is for nothing missing. A check for another machine links nothing, so it needs no archive.
missing_archive :: (host: string, target: string, folder: string, there: bool) -> string {
    if there || host != target return "";
    return tprint("faust: the archive for this platform isn't here (%1../lib/%2). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%1../tools/fetch.jai\" -exe \"%1../tools/fetch.bin\" && \"%1../tools/fetch.bin\"", folder, target);
}
