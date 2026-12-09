// The built-in font: Noto Sans Regular 2.015, subset to Latin, Latin-1, Latin Extended-A, basic Greek and Cyrillic
// and common symbols (508 glyphs, 49 KB), with its 'kern' feature. SIL Open Font License 1.1: data/OFL.txt, which
// must go with any copy of the font file. It's embedded in the program at compile time, so nothing is read at run
// time.

// The font file's bytes. Static.
FONT_NOTO_SANS_DATA :: #run font_read_data_file("data/NotoSans-Regular.ttf");

// Noto Sans Regular, the built-in font. Allocates nothing.
//
// ```jai
// face := font_noto_sans();
// assert(face.units_per_em == 1000 && glyph_index(*face, #char "A") != 0);
// ```
font_noto_sans :: () -> Font_Face {
    face, error := open_font(FONT_NOTO_SANS_DATA);
    assert(error.kind == .NONE, "font: the built-in font doesn't open: %", error_text(error));
    return face;
}

#scope_file

font_read_data_file :: (name: string) -> string {
    File :: #import "File";
    path := tprint("%1%2", #filepath, name);
    data, ok := File.read_entire_file(path);
    assert(ok, "font: can't read % to embed it", path);
    return data;
}
