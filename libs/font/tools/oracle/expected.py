# Maintainer-only: writes tests/data/expected.jai and tests/data/expected_freetype.jai, the values the tests check against,
# from readers independent of this library: fontTools (tables, cmap, outlines), HarfBuzz through uharfbuzz (kerning
# and shaped advances) and FreeType (rendered coverage). Consumers and CI never run it.
#
#     <scratch>/venv/bin/python -I tools/oracle/expected.py <freetype source folder> <freetype build folder>
#
# with fontTools 4.69.1 and uharfbuzz 0.57.0 in the venv (see make_fonts.py), and FreeType 2.14.1 built there with
# cmake (-DBUILD_SHARED_LIBS=ON, zlib, bzip2, png, harfbuzz and brotli off). FreeType is FTL or GPL-2.0; only its
# output is committed.
import os, subprocess, sys
from fontTools.ttLib import TTFont
import uharfbuzz as hb

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.normpath(os.path.join(HERE, "..", ".."))
FONTS = {
    "NOTO": os.path.join(LIB, "data", "NotoSans-Regular.ttf"),
    "SYNTHETIC": os.path.join(LIB, "tests", "data", "synthetic.ttf"),
    "SYNTHETIC_KERN": os.path.join(LIB, "tests", "data", "synthetic_kern.ttf"),
}
NOTO_TEXT = "AaBbgjQR@&%$0Ä߀ЖλΩé,;fiÿŁ→"
PAIR_CHARS = {"NOTO": "AVTWYLPFKRoaeyvwr.,-'\"Яу",
              "SYNTHETIC": "AOQVBWDE.- ", "SYNTHETIC_KERN": "AOQVBWDE.- "}
RUNS = {"NOTO": ["The quick brown fox jumps over the lazy dog.", "AVA To Ty WAVE, Yo! L'T", "Привет, мир! Γειά σου",
                 "Gain -6.0 dB  Mix 50%"],
        "SYNTHETIC": ["AVA OV VO ..", "WA QW"], "SYNTHETIC_KERN": ["AVA OV VO ..", "WA QW"]}
FREETYPE = {"NOTO": ("agR@&Äß€Ж", [12 * 64, 1120, 40 * 64]), "SYNTHETIC": ("OQGEB", [20 * 64, 33 * 64 + 16])}


def metrics(name, f):
    head, hhea, os2 = f["head"], f["hhea"], f["OS/2"]
    fields = dict(units_per_em=head.unitsPerEm, glyph_count=f["maxp"].numGlyphs, x_min=head.xMin, y_min=head.yMin,
                  x_max=head.xMax, y_max=head.yMax, mac_style=head.macStyle, index_to_loc_format=head.indexToLocFormat,
                  hhea_ascender=hhea.ascent, hhea_descender=hhea.descent, hhea_line_gap=hhea.lineGap,
                  advance_width_max=hhea.advanceWidthMax, number_of_h_metrics=hhea.numberOfHMetrics,
                  os2_version=os2.version, weight_class=os2.usWeightClass, fs_selection=os2.fsSelection,
                  typo_ascender=os2.sTypoAscender, typo_descender=os2.sTypoDescender, typo_line_gap=os2.sTypoLineGap,
                  win_ascent=os2.usWinAscent, win_descent=os2.usWinDescent, x_height=os2.sxHeight,
                  cap_height=os2.sCapHeight)
    return f"{name}_METRICS :: Expected_Metrics.{{" + ", ".join(f"{k} = {v}" for k, v in fields.items()) + "};\n"


def glyphs(name, f, codepoints):
    cmap = f.getBestCmap()
    order = f.getGlyphOrder()
    glyf = f["glyf"]
    hmtx = f["hmtx"]
    records, points, ends = [], [], []
    for cp in codepoints:
        gname = cmap.get(cp, ".notdef")
        g = glyf[gname]
        adv, lsb = hmtx[gname]
        coords, cends, flags = g.getCoordinates(glyf)
        has_box = g.numberOfContours != 0
        if has_box:
            g.recalcBounds(glyf)
        box = (g.xMin, g.yMin, g.xMax, g.yMax) if has_box else (0, 0, 0, 0)
        if g.isComposite():
            # The box in the glyph's own header, as fontTools read it before recalculating.
            raw = TTFont(f.reader.file.name)["glyf"][gname]
            box = (raw.xMin, raw.yMin, raw.xMax, raw.yMax)
        records.append(f".{{codepoint = 0x{cp:X}, glyph = {order.index(gname)}, advance = {adv}, lsb = {lsb}, "
                       f"has_box = {'true' if has_box else 'false'}, box = .[{box[0]}, {box[1]}, {box[2]}, {box[3]}], "
                       f"composite = {'true' if g.isComposite() else 'false'}, "
                       f"point_start = {len(points) // 3}, point_count = {len(coords)}, "
                       f"end_start = {len(ends)}, end_count = {len(cends)}}}")
        for (x, y), fl in zip(coords, flags):
            # 26.6 font units; fontTools gives composites' transformed points as floats.
            points += [round(x * 64), round(y * 64), fl & 1]
        ends += list(cends)
    out = f"{name}_GLYPHS :: Expected_Glyph.[\n    " + ",\n    ".join(records) + "\n];\n"
    out += f"{name}_POINTS :: s32.[" + ", ".join(map(str, points)) + "];\n"
    out += f"{name}_ENDS :: int.[" + ", ".join(map(str, ends)) + "];\n"
    return out


def cmap_pairs(name, f, ranges):
    cmap = f.getBestCmap()
    order = {n: i for i, n in enumerate(f.getGlyphOrder())}
    pairs = []
    for lo, hi in ranges:
        for cp in range(lo, hi):
            pairs += [cp, order[cmap[cp]] if cp in cmap else 0]
    return f"{name}_CMAP :: u32.[" + ", ".join(map(str, pairs)) + "];\n"


def hb_shape(path, text):
    blob = hb.Blob.from_file_path(path)
    face = hb.Face(blob)
    font = hb.Font(face)       # scale is the em, so positions are in font units
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(font, buf, {"kern": True, "liga": False, "clig": False, "calt": False})
    return buf.glyph_infos, buf.glyph_positions


def kerning(name, path, f, chars):
    cmap = f.getBestCmap()
    order = {n: i for i, n in enumerate(f.getGlyphOrder())}
    hmtx = f["hmtx"]
    rows = []
    for a in chars:
        for b in chars:
            infos, pos = hb_shape(path, a + b)
            assert len(infos) == 2
            ga = f.getGlyphOrder()[infos[0].codepoint]
            # How far the second glyph moves: HarfBuzz splits a 'kern' table's value between the first glyph's
            # advance and the second's advance and offset, and puts GPOS's on the first's advance.
            value = pos[0].x_advance + pos[1].x_offset - hmtx[ga][0]
            assert infos[0].codepoint == order[cmap[ord(a)]] and infos[1].codepoint == order[cmap[ord(b)]]
            rows.append(f".{{{infos[0].codepoint}, {infos[1].codepoint}, {value}}}")
    nonzero = sum(1 for r in rows if not r.endswith(", 0}"))
    return f"// {nonzero} of these {len(rows)} pairs kern.\n{name}_KERNING :: Expected_Kern.[" + ", ".join(rows) + "];\n"


def runs(name, path, texts):
    rows = []
    for t in texts:
        infos, pos = hb_shape(path, t)
        glyph_list = ", ".join(str(i.codepoint) for i in infos)
        rows.append(f".{{\"{t}\", {sum(p.x_advance for p in pos)}, u32.[{glyph_list}]}}")
    return f"{name}_RUNS :: Expected_Run.[\n    " + ",\n    ".join(rows) + "\n];\n"


def freetype(ft_src, ft_build):
    exe = os.path.join(ft_build, "freetype_render")
    subprocess.check_call(["cc", "-O1", "-o", exe, os.path.join(HERE, "freetype_render.c"), "-I", os.path.join(ft_src, "include"),
                           "-L", ft_build, "-lfreetype", f"-Wl,-rpath,{ft_build}"])
    version = subprocess.check_output(["sh", "-c", f"grep -E 'define FREETYPE_(MAJOR|MINOR|PATCH)' {ft_src}/include/freetype/freetype.h | awk '{{print $3}}' | paste -sd."]).decode().strip()
    out = [f"// FreeType {version}, unhinted (FT_LOAD_NO_HINTING), FT_RENDER_MODE_NORMAL.\n",
           "EXPECTED_FREETYPE :: Expected_Render.[\n"]
    rows = []
    for name, (text, sizes) in FREETYPE.items():
        f = TTFont(FONTS[name])
        cmap = f.getBestCmap()
        order = {n: i for i, n in enumerate(f.getGlyphOrder())}
        ids = [str(order[cmap[ord(c)]]) for c in text]
        for ppem64 in sizes:
            lines = subprocess.check_output([exe, FONTS[name], str(ppem64)] + ids).decode().split("\n")
            for line in lines:
                if not line: continue
                g, left, top, w, h, *hexes = line.split(" ")
                hexes = hexes[0] if hexes else ""
                rows.append(f"    .{{\"{name}\", {ppem64}, {g}, {left}, {top}, {w}, {h}, \"{hexes}\"}}")
    out.append(",\n".join(rows) + "\n];\n")
    return "".join(out)


HEADER = """// Generated by tools/oracle/expected.py from fontTools {ft} and HarfBuzz {hb} (uharfbuzz {uhb}). Don't edit.

Expected_Metrics :: struct {{
    units_per_em, glyph_count, x_min, y_min, x_max, y_max, mac_style, index_to_loc_format: int;
    hhea_ascender, hhea_descender, hhea_line_gap, advance_width_max, number_of_h_metrics: int;
    os2_version, weight_class, fs_selection, typo_ascender, typo_descender, typo_line_gap: int;
    win_ascent, win_descent, x_height, cap_height: int;
}}

// A glyph's points are POINTS[3 * point_start ...] as x, y (26.6 font units) and on-curve; its contour ends are
// ENDS[end_start ...].
Expected_Glyph :: struct {{
    codepoint: u32;
    glyph: u32;
    advance: int;
    lsb: int;
    has_box: bool;
    box: [4] int;
    composite: bool;
    point_start: int;
    point_count: int;
    end_start: int;
    end_count: int;
}}

Expected_Kern :: struct {{ left: u32; right: u32; value: int; }}
Expected_Run :: struct {{ text: string; advance: int; glyphs: [] u32; }}

"""


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: expected.py <freetype source> <freetype build>")
    import fontTools
    out = [HEADER.format(ft=fontTools.version, hb=hb.version_string(), uhb=hb.__version__)]
    noto = TTFont(FONTS["NOTO"])
    out.append(metrics("NOTO", noto))
    out.append(glyphs("NOTO", noto, [ord(c) for c in NOTO_TEXT] + [0x20, 0x10FFFF]))
    out.append(cmap_pairs("NOTO", noto, [(0, 0x500), (0x2000, 0x2300), (0x25C0, 0x25D0), (0xFFF0, 0x10000)]))
    synth_cps = [0x20, 0x41, 0x4F, 0x51, 0x56, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x57, 0x2E, 0x1F600, 0x1F601, 0x10400, 0x10FFFD, 0x5A]
    for name in ["SYNTHETIC", "SYNTHETIC_KERN"]:
        f = TTFont(FONTS[name])
        out.append(metrics(name, f))
        out.append(glyphs(name, f, synth_cps))
        out.append(cmap_pairs(name, f, [(0, 0x80), (0x1F5F0, 0x1F610), (0x10400, 0x10402), (0x10FFF0, 0x110000)]))
    for name, path in FONTS.items():
        out.append(kerning(name, path, TTFont(path), PAIR_CHARS[name]))
        out.append(runs(name, path, RUNS[name]))
    with open(os.path.join(LIB, "tests", "data", "expected.jai"), "w") as f:
        f.write("".join(out))
    with open(os.path.join(LIB, "tests", "data", "expected_freetype.jai"), "w") as f:
        f.write("// Generated by tools/oracle/expected.py. Don't edit.\n\n"
                "// A glyph as FreeType renders it: font, size (1/64 px per em), glyph, bitmap_left, bitmap_top, width,\n"
                "// rows, and the coverage as hex, row by row.\n"
                "Expected_Render :: struct { font: string; ppem64: s64; glyph: u32; left: int; top: int; width: int; height: int; hex: string; }\n\n" + freetype(sys.argv[1], sys.argv[2]))


main()
