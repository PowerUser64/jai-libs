// The raw module's one callback type, the allocator, passed as a variable of the type it declares, with no cast. C's `kbts_allocator_function*` is a function
// pointer, which is an `allocator_function` here. Until 2.33-2 the raw module said `*allocator_function`, a pointer to a variable: following it crashed.
#import "Basic";
#import "File";
#import "Extensions/Testing";
Raw :: #import "kbtextshape/c";

Raw_Memory :: struct { allocations, frees: int; }

raw_allocate :: (data: *void, op: *Raw.allocator_op) #c_call {
    memory := cast(*Raw_Memory) data;
    new_context: #Context;
    push_context new_context {
        if op.Kind == xx Raw.allocator_op_kind_enum.ALLOCATE {
            memory.allocations += 1;
            op.Allocate.Pointer = alloc(op.Allocate.Size);
        } else if op.Kind == xx Raw.allocator_op_kind_enum.FREE {
            if op.Free.Pointer memory.frees += 1;
            free(op.Free.Pointer);
        }
    }
}

a_context_allocates_through_the_callback :: (t: *Test) {
    allocator: Raw.allocator_function = raw_allocate;
    memory: Raw_Memory;
    handle := Raw.CreateShapeContext(allocator, *memory);
    require(handle != null);
    font, ok := read_entire_file(tprint("%fonts/latin.ttf", #filepath));
    require(ok);
    defer free(font);
    expect(Raw.ShapePushFontFromMemory(handle, font.data, xx font.count, 0) != null);
    expect(memory.allocations > 0);
    Raw.DestroyShapeContext(handle);
    expect_equal(memory.frees, memory.allocations);
} @test

a_font_allocates_through_the_callback :: (t: *Test) {
    allocator: Raw.allocator_function = raw_allocate;
    memory: Raw_Memory;
    path := temp_c_string(tprint("%fonts/latin.ttf", #filepath));
    font := Raw.FontFromFile(path, 0, allocator, *memory, null, null);
    expect(Raw.FontIsValid(*font) != 0);
    expect(font.Allocator == allocator);
    expect(memory.allocations > 0);

    // The fields of this type are in what the library fills in itself.
    storage: Raw.glyph_storage;
    expect(Raw.InitializeGlyphStorage(*storage, allocator, *memory) != 0);
    expect(storage.Arena.Allocator == allocator);
    config := Raw.CreateShapeConfig(*font, xx Raw.script_enum.LATIN, xx Raw.language_enum.DONT_KNOW, allocator, *memory);
    expect(config != null);
    Raw.DestroyShapeConfig(config);
    Raw.FreeFont(*font);
    expect(memory.frees > 0);
} @test
