// Exporting a data symbol from a shared library, which `#program_export` can't do in Jacket 0.44.0: on a variable it
// is accepted and silently ignored, and the variable stays a local symbol under a mangled name. CLAP's entry point
// (`clap_entry`) and others like it are data, so this writes the symbol as module assembly (`@Module_Asm`) instead:
// a read-only table of 32-bit words and pointers to `#program_export` procedures, exported for each object format.
//
// Module assembly needs the LLVM backend. Jacket uses LLVM for any program that has some, even at -O0.

#import "Basic";

// One item of an exported table: a 32-bit word, or the address of an exported symbol.
Exported_Item :: struct {
    word: u32;
    symbol: string;     // set for a pointer: the `#program_export` name it points to
}

exported_u32 :: (value: u32) -> Exported_Item { return .{word = value}; }
exported_pointer :: (symbol: string) -> Exported_Item { return .{symbol = symbol}; }

// The assembly defining `name` as a global, exported, 8-byte-aligned table of `items`, for the target being compiled.
// Pointers must land on 8-byte offsets: put a zero word before one where C would pad. Returns temporary text, for
// `ASM :: #run exported_data_asm(...); @Module_Asm`.
exported_data_asm :: (name: string, items: [] Exported_Item) -> string {
    builder: String_Builder;
    builder.allocator = temp;

    #if OS == .MACOS prefix :: "_"; else prefix :: "";
    size := 0;
    #if OS == .WINDOWS {
        print_to_builder(*builder, "\t.section .rdata,\"dr\"\n");
    } else #if OS == .MACOS {
        print_to_builder(*builder, "\t.section __DATA,__const\n");
    } else {
        print_to_builder(*builder, "\t.section .data.rel.ro.%,\"aw\",%\n", name, "%progbits");
    }
    print_to_builder(*builder, "\t.globl %1%2\n", prefix, name);
    #if OS != .WINDOWS && OS != .MACOS print_to_builder(*builder, "\t.type %,%\n", name, "%object");
    print_to_builder(*builder, "\t.p2align 3\n%1%2:\n", prefix, name);
    for items {
        if it.symbol {
            assert(size % 8 == 0, "exported_data_asm: the pointer to % in % is at offset %, which isn't a multiple of 8", it.symbol, name, size);
            print_to_builder(*builder, "\t.quad %1%2\n", prefix, it.symbol);
            size += 8;
        } else {
            print_to_builder(*builder, "\t.long %\n", it.word);
            size += 4;
        }
    }
    #if OS == .WINDOWS {
        // What dllexport writes for data: an export directive for the linker, beside the object's code.
        print_to_builder(*builder, "\t.section .drectve,\"yn\"\n\t.ascii \" /EXPORT:%,DATA\"\n", name);
    } else #if OS != .MACOS {
        print_to_builder(*builder, "\t.size %, %\n", name, size);
    }
    print_to_builder(*builder, "\t.text\n");
    return builder_to_string(*builder,, temp);
}
