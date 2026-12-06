// Loads the library build.jai made, reads its exported procedure and data symbol, and checks their values. Exits
// non-zero on any failure:
//   jaic tests/shared_library/check.jai -exe tests/shared_library/check.bin && tests/shared_library/check.bin
#import "Basic";
#load "../../host/library.jai";

Test_Entry :: struct {
    major, minor, revision: u32;
    check: (path: *u8) -> bool #c_call;
    value: () -> s32 #c_call;
}

failures := 0;

expect :: (ok: bool, what: string, args: ..Any) {
    if ok print("ok    "); else { print("FAIL  "); failures += 1; }
    print(what, ..args);
    print("\n");
}

main :: () {
    #if OS == .WINDOWS      file :: "test_library.dll";
    else #if OS == .MACOS   file :: "test_library.dylib";
    else                    file :: "test_library.so";
    path := tprint("%1%2", #filepath, file);

    library, error := open_shared_library(path);
    defer close(*library);
    if error { print("FAIL  %\n", error); exit(1); }

    add := cast(#type (a: s32, b: s32) -> s32 #c_call) find_symbol(library, "jai_add");
    expect(add != null, "jai_add is exported");
    if add expect(add(40, 2) == 42, "jai_add(40, 2) == 42");

    entry := cast(*Test_Entry) find_symbol(library, "test_entry");
    expect(entry != null, "test_entry, a data symbol, is exported");
    if entry {
        expect(entry.major == 1 && entry.minor == 2 && entry.revision == 7, "test_entry's version is 1.2.7: %.%.%", entry.major, entry.minor, entry.revision);
        expect(entry.check == cast(type_of(entry.check)) find_symbol(library, "test_entry_check"), "test_entry.check points to test_entry_check");
        expect(entry.check != null && entry.check("/x") && !entry.check("x"), "test_entry.check answers correctly");
        expect(entry.value != null && entry.value() == 5050, "test_entry.value() runs Jai with a context and gives 5050");
    }
    close(*library);
    close(*library);

    if failures { print("% FAILED\n", failures); exit(1); }
    print("ALL PASSED\n");
}
