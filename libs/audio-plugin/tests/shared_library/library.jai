// The smallest Jai shared library worth testing: an exported C-callable procedure, and an exported data symbol shaped
// like CLAP's `clap_entry` (three u32 words, padding, then pointers to procedures). Built by build.jai beside it.
#load "../../exported_data.jai";

#program_export "jai_add"
jai_add :: (a: s32, b: s32) -> s32 #c_call { return a + b; }

#program_export "test_entry_check"
entry_check :: (path: *u8) -> bool #c_call { return path != null && path[0] == #char "/"; }

#program_export "test_entry_value"
entry_value :: () -> s32 #c_call {
    // Runs Jai code that needs a context, as a plugin's entry points will.
    new_context: #Context;
    result: s32;
    push_context new_context {
        numbers: [..] s32;
        defer array_free(numbers);
        for 1..100 array_add(*numbers, cast(s32) it);
        for numbers result += it;
    }
    return result;     // 5050
}

// The two forms that clap/export_clap.jai has, for the two compilers.
#if #exists(BUILD_OS) {
    TEST_ENTRY_ASM :: #run exported_data_asm("test_entry", .[
        exported_u32(1), exported_u32(2), exported_u32(7), exported_u32(0),
        exported_pointer("test_entry_check"),
        exported_pointer("test_entry_value"),
    ]); @Module_Asm
} else {
    Test_Entry :: struct {
        major, minor, revision: u32;
        check: (path: *u8) -> bool #c_call;
        value: () -> s32 #c_call;
    }
    #program_export
    test_entry := Test_Entry.{1, 2, 7, entry_check, entry_value};
}
