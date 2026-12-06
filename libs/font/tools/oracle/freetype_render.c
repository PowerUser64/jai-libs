/* Maintainer-only: renders glyphs with FreeType, unhinted, as an oracle for tests/expected_freetype.jai. Built by
 * expected.py against a FreeType built in a scratch folder; never part of the library.
 * usage: freetype_render <font> <ppem in 1/64 px> <glyph>...
 * prints, a glyph a line: glyph left top width rows hex-coverage */
#include <stdio.h>
#include <stdlib.h>
#include <ft2build.h>
#include FT_FREETYPE_H

int main(int argc, char **argv) {
    FT_Library lib;
    FT_Face face;
    if (argc < 4) return 2;
    if (FT_Init_FreeType(&lib) || FT_New_Face(lib, argv[1], 0, &face)) return 1;
    if (FT_Set_Char_Size(face, 0, atol(argv[2]), 72, 72)) return 1;
    for (int i = 3; i < argc; i++) {
        int g = atoi(argv[i]);
        if (FT_Load_Glyph(face, g, FT_LOAD_NO_HINTING | FT_LOAD_NO_BITMAP)) return 1;
        if (FT_Render_Glyph(face->glyph, FT_RENDER_MODE_NORMAL)) return 1;
        FT_Bitmap *b = &face->glyph->bitmap;
        printf("%d %d %d %u %u ", g, face->glyph->bitmap_left, face->glyph->bitmap_top, b->width, b->rows);
        for (unsigned r = 0; r < b->rows; r++)
            for (unsigned c = 0; c < b->width; c++) printf("%02x", b->buffer[r * b->pitch + c]);
        printf("\n");
    }
    FT_Done_Face(face);
    FT_Done_FreeType(lib);
    return 0;
}
