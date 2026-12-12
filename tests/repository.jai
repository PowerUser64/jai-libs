// Where the repository is, for the programs in tests/ that read its files. Loaded by tests/integration/all_bindings.jai and tests/demo/demo.jai.

// The first folder above `folder` that has this repository's libraries, ending in a slash as `folder` does. A build puts programs in a folder of its own, at a depth that only it knows.
repository_above :: (folder: string) -> string {
    candidate := copy_string(folder);
    for 1..12 {
        if file_exists(tprint("%bindings/sqlite/jai-libs.toml", candidate)) return candidate;
        candidate = sprint("%../", candidate);
    }
    print("FAIL: there's no jai-libs repository above %, where this program is\n", folder);
    exit(1);
    return "";
}
