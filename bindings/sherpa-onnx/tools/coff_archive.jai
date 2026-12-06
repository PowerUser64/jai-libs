// Reads the symbol index of a COFF archive (a Windows `.lib`): its first linker member, which names every external
// symbol some member defines. That is what link.exe looks symbols up in, so it says exactly what an archive offers.
// Only the index is read, not the members. Used by tools/build_libs.jai and tests/linking.jai. Needs Basic and File.

// The names, in temporary storage, and "" on success, or an error.
coff_archive_symbols :: (path: string) -> names: [..] string, error: string {
    names: [..] string;
    names.allocator = temp;
    file, ok := file_open(path);
    if !ok return names, tprint("can't open %", path);
    defer file_close(*file);

    // "!<arch>\n", then the first member's 60-byte header. Its name is "/" and its size is ASCII decimal at 48.
    head: [68] u8;
    read_ok, n := file_read(file, head.data, head.count);
    if !read_ok || n != head.count return names, tprint("% is too short to be an archive", path);
    if memcmp(head.data, "!<arch>\n".data, 8) != 0 return names, tprint("% is not an archive", path);
    if head[8] != #char "/" || head[9] != #char " " return names, tprint("% has no symbol index", path);
    size, size_ok := string_to_int(trim(to_string(head.data + 8 + 48, 10)));
    if !size_ok || size < 4 return names, tprint("% has a bad symbol index size", path);

    body: [] u8;
    body.count = size;
    body.data = talloc(size);
    read_ok, n = file_read(file, body.data, size);
    if !read_ok || n != size return names, tprint("% ends inside its symbol index", path);

    // A big-endian count, that many big-endian member offsets, then the names, each ending in 0.
    big_endian_u32 :: (b: [] u8, at: int) -> int {
        return ((cast(int) b[at]) << 24) | ((cast(int) b[at + 1]) << 16) | ((cast(int) b[at + 2]) << 8) | cast(int) b[at + 3];
    }
    count := big_endian_u32(body, 0);
    at := 4 + 4 * count;
    if at > size return names, tprint("% claims % symbols, more than its index holds", path, count);
    for 1..count {
        start := at;
        while at < size && body[at] != 0 at += 1;
        if at >= size return names, tprint("% ends inside a symbol name", path);
        array_add(*names, to_string(body.data + start, at - start));
        at += 1;
    }
    return names, "";
}

// Which of `names` belong to ONNX Runtime: its C entry point, its C++ namespace (MSVC spells `onnxruntime::` as
// `@onnxruntime@@`), and ONNX's own namespace, which comes with it.
is_onnxruntime_symbol :: (name: string) -> bool {
    return name == "OrtGetApiBase" || contains(name, "@onnxruntime@@") || contains(name, "@onnx@@");
}
