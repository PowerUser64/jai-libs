// The raw module's one callback type, the allocator, passed as a variable of the type it declares, with no cast. C's `kbts_allocator_function*` is a function
// pointer, which is an `allocator_function` here. Until 2.33-2 the raw module said `*allocator_function`, a pointer to a variable: following it crashed.
#import "Basic";
#import "File";
#import "Extensions/Testing";
Raw :: #import "kbtextshape/c";

Raw_Memory :: struct { allocations, frees, seen: int; }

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

// What has been allocated since the last time this was asked.
raw_new_allocations :: (memory: *Raw_Memory) -> int {
    count := memory.allocations - memory.seen;
    memory.seen = memory.allocations;
    return count;
}

raw_font_file :: (t: *Test) -> string {
    font, ok := read_entire_file(tprint("%fonts/latin.ttf", #filepath));
    expect(ok, "tests/fonts/latin.ttf");
    return font;
}

// Each call is followed by a check that this call, or the first use of what it made, allocated through the callback.

contexts_allocate_through_the_callback :: (t: *Test) {
    allocator: Raw.allocator_function = raw_allocate;
    memory: Raw_Memory;
    font := raw_font_file(t);
    defer free(font);

    created := Raw.CreateShapeContext(allocator, *memory);
    expect(created != null && raw_new_allocations(*memory) > 0, "CreateShapeContext");
    Raw.DestroyShapeContext(created);
    created = Raw.CreateShapeContext2(allocator, *memory, 0);
    expect(created != null && raw_new_allocations(*memory) > 0, "CreateShapeContext2");
    Raw.DestroyShapeContext(created);

    // A placed context is in our memory, and allocates for its fonts.
    place := alloc(Raw.SizeOfShapeContext());
    defer free(place);
    placed := Raw.PlaceShapeContext(allocator, *memory, place);
    expect(Raw.ShapePushFontFromMemory(placed, font.data, xx font.count, 0) != null);
    expect(raw_new_allocations(*memory) > 0, "PlaceShapeContext");
    Raw.DestroyShapeContext(placed);
    placed = Raw.PlaceShapeContext2(allocator, *memory, place, 0);
    expect(Raw.ShapePushFontFromMemory(placed, font.data, xx font.count, 0) != null);
    expect(raw_new_allocations(*memory) > 0, "PlaceShapeContext2");
    Raw.DestroyShapeContext(placed);
    expect_equal(memory.frees, memory.allocations);
} @test

fonts_and_shaping_allocate_through_the_callback :: (t: *Test) {
    allocator: Raw.allocator_function = raw_allocate;
    memory: Raw_Memory;
    data := raw_font_file(t);
    defer free(data);

    path := temp_c_string(tprint("%fonts/latin.ttf", #filepath));
    from_file := Raw.FontFromFile(path, 0, allocator, *memory, null, null);
    expect(Raw.FontIsValid(*from_file) != 0 && raw_new_allocations(*memory) > 0, "FontFromFile");
    expect(from_file.Allocator == allocator);   // the field
    Raw.FreeFont(*from_file);
    font := Raw.FontFromMemory(data.data, xx data.count, 0, allocator, *memory);
    expect(Raw.FontIsValid(*font) != 0 && raw_new_allocations(*memory) > 0, "FontFromMemory");

    LATIN :: cast(Raw.script) Raw.script_enum.LATIN;
    ANY_LANGUAGE :: cast(Raw.language) Raw.language_enum.DONT_KNOW;
    plain_config := Raw.CreateShapeConfig(*font, LATIN, ANY_LANGUAGE, allocator, *memory);
    expect(plain_config != null && raw_new_allocations(*memory) > 0, "CreateShapeConfig");
    Raw.DestroyShapeConfig(plain_config);
    config := Raw.CreateShapeConfig2(*font, LATIN, ANY_LANGUAGE, null, allocator, *memory, null);
    expect(config != null && raw_new_allocations(*memory) > 0, "CreateShapeConfig2");
    feature: Raw.feature_override;
    glyph_config := Raw.CreateGlyphConfig(config, *feature, 1, allocator, *memory);
    expect(glyph_config != null && raw_new_allocations(*memory) > 0, "CreateGlyphConfig");
    Raw.DestroyGlyphConfig(glyph_config);

    storage: Raw.glyph_storage;
    expect(Raw.InitializeGlyphStorage(*storage, allocator, *memory) != 0);
    expect(storage.Arena.Allocator == allocator);   // the other field
    expect(Raw.PushGlyph(*storage, *font, #char "A", null, 0) != null);
    expect(raw_new_allocations(*memory) > 0, "InitializeGlyphStorage");

    output: Raw.glyph_iterator;
    created := Raw.CreateShapeScratchpad(config, allocator, *memory);
    expect(created != null && raw_new_allocations(*memory) > 0, "CreateShapeScratchpad");
    Raw.DestroyShapeScratchpad(created);
    // A placed scratchpad is in our memory, and allocates while shaping.
    place := alloc(xx Raw.SizeOfShapeScratchpad(config));
    defer free(place);
    placed := Raw.PlaceShapeScratchpad(config, place, allocator, *memory);
    expect_equal(cast(s64) Raw.ShapeDirect(placed, *storage, xx Raw.direction_enum.LTR, *output), 0);
    expect(raw_new_allocations(*memory) > 0, "PlaceShapeScratchpad");
    Raw.DestroyShapeScratchpad(placed);

    Raw.FreeAllGlyphs(*storage);
    Raw.DestroyShapeConfig(config);
    Raw.FreeFont(*font);
    expect_equal(memory.frees, memory.allocations);
} @test

// `case` is a reserved word, so the raw module calls it `_case`. C's name is there too. Its value is the tag's four letters, first one lowest.
#assert Raw.feature_tag_enum._case == .KBTS_FEATURE_TAG_case;
#assert cast(u32) Raw.feature_tag_enum._case == #char "c" | (#char "a" << 8) | (#char "s" << 16) | (#char "e" << 24);
