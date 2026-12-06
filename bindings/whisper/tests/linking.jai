// The archive's copy of ggml is the ggml binding's own object (see c/link.jai), byte for byte, so a program has one
// ggml whichever archive the linker takes it from. Linux only: elsewhere the archive has no copy.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
#import "whisper";

LIB :: "whisper";

carries_the_ggml_object_unchanged :: (t: *Test) {
    #if OS != .LINUX {
        skip(t, "only the Linux archive carries a copy of ggml");
    } else {
        #if CPU == .X64 platform := "linux-x64"; else platform := "linux-arm64";
        mine := tprint("%../lib/%/lib%.a", #filepath, platform, LIB);
        ggml := tprint("%../../ggml/lib/%/libggml.a", #filepath, platform);
        member := tprint("ggml-%.o", platform);
        a := ar_member(mine, member);
        b := ar_member(ggml, member);
        require(b.count > 0, tprint("% has no member %", ggml, member));
        expect(a.count > 0, tprint("% has no member %", mine, member));
        expect(a.count == b.count && memcmp(a.data, b.data, a.count) == 0,
               tprint("% carries a different ggml from %: rebuild it with tools/build_libs.jai -- force", mine, ggml));
    }
} @test

// The bytes of member `name` of a GNU `ar` archive, or empty. Names too long for the header are in the `//` member.
ar_member :: (path: string, name: string) -> string {
    bytes, ok := read_entire_file(path,, temp);
    if !ok || !begins_with(bytes, "!<arch>\n") return "";
    long_names := "";
    at := 8;
    while at + 60 <= bytes.count {
        header := slice(bytes, at, 60);
        raw := trim_right(slice(header, 0, 16), " ");
        size := string_to_int(trim(slice(header, 48, 10)));
        body := slice(bytes, at + 60, size);
        member_name := trim_right(raw, "/");
        if raw == "//" long_names = body;
        else if raw.count > 1 && raw[0] == #char "/" && raw[1] >= #char "0" && raw[1] <= #char "9" {
            offset := string_to_int(slice(raw, 1, raw.count - 1));
            rest := slice(long_names, offset, long_names.count - offset);
            end := 0;
            while end < rest.count && rest[end] != #char "\n" end += 1;
            member_name = trim_right(slice(rest, 0, end), "/");
        }
        if member_name == name return body;
        at += 60 + size + (size & 1);
    }
    return "";
}

#scope_file
String :: #import "String";
slice :: String.slice;
trim :: String.trim;
trim_right :: String.trim_right;
begins_with :: String.begins_with;
