# Writes the test fonts and the HarfBuzz golden data that tests/harfbuzz.jai compares kb_text_shape against.
# Maintainers only; the outputs are committed, so tests need neither Python nor HarfBuzz.
#
#   uv venv <scratch>/venv && VIRTUAL_ENV=<scratch>/venv uv pip install -r tools/oracle/requirements.txt
#   <scratch>/venv/bin/python -I tools/oracle/make_golden.py <scratch>/font-cache
#
# It downloads Noto fonts (OFL-1.1) from google/fonts at a pinned commit, checks their SHA-256, subsets each to the
# characters the cases use (keeping every OpenType feature and variation table), writes them to tests/fonts/, and
# shapes every case with HarfBuzz into tests/golden.jai.
#
# HarfBuzz doesn't split text into runs, so each case lists its runs by hand: the substrings, their direction by the
# Unicode Bidirectional Algorithm, and their script by UAX #24 (common characters such as spaces take the script
# before them). This script then splits them further where the font changes, choosing for each character the first
# font that has it, which is what the shaper is documented to do, and shapes each run with HarfBuzz, with the whole
# text as context.
import hashlib
import os
import sys
import urllib.request

import uharfbuzz as hb
from fontTools import subset
from fontTools.ttLib import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
GOOGLE_FONTS = "https://raw.githubusercontent.com/google/fonts/4662aa00aa3cbe69de11428b65ead922c2ab9683/ofl/"

# name: (path in google/fonts, sha256)
FONTS = {
    "latin": ("notosans/NotoSans%5Bwdth,wght%5D.ttf", "bfb7bb691513f12e734dc346c03a03f784912432d7e3fa8e56efcf906fe86b3d"),
    "arabic": ("notosansarabic/NotoSansArabic%5Bwdth,wght%5D.ttf", "63111b5b2e074dd48cc67692e0a2726d86ee94c1c37fe8598257b7b4e87e869e"),
    "hebrew": ("notosanshebrew/NotoSansHebrew%5Bwdth,wght%5D.ttf", "7ef36a2c3593758cdb622e1bdef4f84523e92fbc3ccc667438dd80ff54c2de88"),
    "devanagari": ("notosansdevanagari/NotoSansDevanagari%5Bwdth,wght%5D.ttf", "14ec4af41f27482216d1c2229f417ff9b1425e1babb014e57d1d40d03229853e"),
    "thai": ("notosansthai/NotoSansThai%5Bwdth,wght%5D.ttf", "5a1c559bb539583c8a1fd99d1c5b9491e5e14478c9cd2bd0970d5c3096cc9ef8"),
    "japanese": ("notosansjp/NotoSansJP%5Bwght%5D.ttf", "c2f3b4d463500a2ddcd3849cded1fceeb9fd6d1c32e6cbecd568453ba50fc68f"),
    "emoji": ("notocoloremoji/NotoColorEmoji-Regular.ttf", "4d82a18d8d95f60ba883ce242bbadbf84a576e987745dd7ba38d71c67cff2d73"),
}

# kb_text_shape's script, the ISO 15924 tag HarfBuzz takes, and the run direction, for a run.
LATN = ("LATIN", "Latn")
ARAB = ("ARABIC", "Arab")
HEBR = ("HEBREW", "Hebr")
DEVA = ("DEVANAGARI", "Deva")
THAI = ("THAI", "Thai")
HANI = ("CJK_IDEOGRAPHIC", "Hani")
HIRA = ("HIRAGANA", "Hira")
KANA = ("KATAKANA", "Kana")
CYRL = ("CYRILLIC", "Cyrl")
ZYYY = ("DONT_KNOW", "Zyyy")


def case(name, fonts, runs, direction="DONT_KNOW", script="DONT_KNOW", language=("DONT_KNOW", None), features=(), variations=(), note=""):
    """runs: [(substring, "L" or "R", script)], covering the text in order."""
    return dict(name=name, fonts=fonts, runs=runs, direction=direction, script=script, language=language,
                features=list(features), variations=list(variations), note=note)


def one(text, direction, script):
    return [(text, direction, script)]


CASES = [
    # Latin: ligatures, kerning, feature toggles over all or part of the text, marks, normalization, variations.
    case("latin_ligatures", ["latin"], one("office affluent fjord", "L", LATN)),
    case("latin_ligatures_off", ["latin"], one("office affluent fjord", "L", LATN), features=[("liga", 0, 0, -1)]),
    case("latin_kerning", ["latin"], one("AVATAR Type WAVE To.", "L", LATN)),
    case("latin_kerning_off", ["latin"], one("AVATAR Type WAVE To.", "L", LATN), features=[("kern", 0, 0, -1)]),
    case("latin_small_caps", ["latin"], one("Small Caps 123", "L", LATN), features=[("smcp", 1, 0, -1)]),
    case("latin_fractions", ["latin"], one("1/2 3/4", "L", ZYYY), features=[("frac", 1, 0, -1)]),
    case("latin_feature_range", ["latin"], one("fine fine fine", "L", LATN), features=[("liga", 0, 5, 9)]),
    case("latin_marks", ["latin"], one("é é ṩ q̣̂ Å", "L", LATN)),
    case("latin_bold_variation", ["latin"], one("Hamburgefonstiv", "L", LATN), variations=[(0, "wght", 700.0)]),
    case("cyrillic_serbian", ["latin"], one("бгдпт", "L", CYRL), language=("SERBIAN", "sr")),
    case("cyrillic_default", ["latin"], one("бгдпт", "L", CYRL)),
    # Arabic: joining forms, lam-alef, marks, and digits, which run left to right inside right-to-left text.
    case("arabic_joining", ["arabic"], one("مرحبا بالعالم", "R", ARAB)),
    case("arabic_lam_alef", ["arabic"], one("لا إله لأن", "R", ARAB)),
    case("arabic_marks", ["arabic"], one("بِسْمِ اللَّهِ الرَّحْمَٰنِ", "R", ARAB)),
    case("arabic_digits", ["arabic"], [("عام ", "R", ARAB), ("١٤٤٥", "L", ARAB)]),
    # Hebrew: points, and a shin with its dot composed by the font.
    case("hebrew_points", ["hebrew"], one("שָׁלוֹם עוֹלָם", "R", HEBR)),
    case("hebrew_plain", ["hebrew"], one("עברית", "R", HEBR)),
    # Devanagari: the i-matra moving before its consonant, conjuncts, reph, and half forms.
    case("devanagari_reorder", ["devanagari"], one("हिन्दी कि", "L", DEVA)),
    case("devanagari_conjuncts", ["devanagari"], one("क्षत्रिय द्ध श्री", "L", DEVA)),
    case("devanagari_reph", ["devanagari"], one("र्क प्रार्थना", "L", DEVA)),
    # Thai: sara am, and stacked tone marks.
    case("thai", ["thai"], one("สวัสดีครับ", "L", THAI)),
    case("thai_marks", ["thai"], one("น้ำ ปู่ กำ", "L", THAI)),
    # Japanese: Han, hiragana and katakana are separate scripts, and punctuation takes the script before it.
    case("japanese", ["japanese"], [("日本語", "L", HANI), ("の", "L", HIRA), ("テキスト、", "L", KANA), ("句読点。", "L", HANI)]),
    case("japanese_proportional", ["japanese"], [("テキスト、", "L", KANA), ("句読点。", "L", HANI)], features=[("palt", 1, 0, -1)]),
    # Emoji: ZWJ sequences, a skin tone, a flag and a variation selector, all ligatures in the font.
    case("emoji_zwj", ["emoji"], one("👨\u200d👩\u200d👧\u200d👦 👩\u200d💻", "L", ZYYY)),
    case("emoji_skin_tone_and_flag", ["emoji"], one("👍🏽 🇯🇵 🇫🇷", "L", ZYYY)),
    case("emoji_variation_selector", ["emoji"], one("🏳\ufe0f\u200d🌈 ❤\ufe0f", "L", ZYYY)),
    # Mixed direction and fallback between fonts, with the Latin font preferred.
    case("bidi_ltr_paragraph", ["latin", "hebrew"],
         [("ab ", "L", LATN), ("אבג ", "R", HEBR), ("123", "L", HEBR), (" דה", "R", HEBR), (" ", "L", HEBR), ("cd", "L", LATN)]),
    case("bidi_rtl_paragraph", ["latin", "hebrew"], [("שלום, ", "R", HEBR), ("world", "L", LATN), ("!", "R", LATN)]),
    case("bidi_mirrored_brackets", ["latin", "hebrew"], one("(שלום)", "R", HEBR)),
    case("fallback_three_scripts", ["latin", "arabic", "devanagari"],
         [("Hi ", "L", LATN), ("مرحبا", "R", ARAB), (" ", "L", ARAB), ("नमस्ते", "L", DEVA)]),
    # Explicit settings: one run, no detection. A Hebrew word forced left to right comes out in logical order.
    case("explicit_hebrew_rtl", ["hebrew"], one("שלום", "R", HEBR), direction="RTL", script="HEBREW"),
    case("explicit_hebrew_ltr", ["hebrew"], one("שלום", "L", HEBR), direction="LTR", script="HEBREW"),
    case("explicit_devanagari", ["devanagari"], one("हिन्दी", "L", DEVA), direction="LTR", script="DEVANAGARI"),
]


def fetch(cache, path, sha):
    os.makedirs(cache, exist_ok=True)
    local = os.path.join(cache, path.replace("/", "_").replace("%5B", "[").replace("%5D", "]"))
    if not os.path.exists(local):
        if os.environ.get("JAI_LIBS_OFFLINE"):
            sys.exit(f"offline, so not downloading {path}, since JAI_LIBS_OFFLINE is set")
        print("GET", GOOGLE_FONTS + path)
        with urllib.request.urlopen(GOOGLE_FONTS + path) as r, open(local + ".part", "wb") as f:
            f.write(r.read())
        os.replace(local + ".part", local)
    data = open(local, "rb").read()
    if sha and hashlib.sha256(data).hexdigest() != sha:
        sys.exit(f"sha256 mismatch for {path}")
    return local


def make_fonts(cache):
    os.makedirs(os.path.join(ROOT, "tests", "fonts"), exist_ok=True)
    texts = {name: set() for name in FONTS}
    texts["latin"].update(chr(c) for c in range(0x20, 0x7F))   # all of ASCII, for the examples
    for c in CASES:
        text = "".join(r[0] for r in c["runs"])
        for f in c["fonts"]:
            texts[f].update(text)
    out = {}
    for name, (path, sha) in FONTS.items():
        source = fetch(cache, path, sha)
        options = subset.Options()
        options.layout_features = ["*"]
        options.layout_scripts = ["*"]
        options.name_IDs = ["*"]
        options.name_languages = ["*"]
        options.notdef_outline = True
        options.hinting = False
        options.glyph_names = False
        font = TTFont(source)
        if "SVG " in font:
            del font["SVG "]   # the emoji font's COLR outlines are enough
        sub = subset.Subsetter(options)
        chars = "".join(sorted(texts[name] | set(" ")))
        sub.populate(text=chars)
        sub.subset(font)
        dest = os.path.join(ROOT, "tests", "fonts", name + ".ttf")
        font.save(dest)
        out[name] = dest
        print(f"wrote {dest}: {os.path.getsize(dest)} bytes")
    # Each family's own license, which differ only in their copyright lines. They come from the same pinned commit.
    with open(os.path.join(ROOT, "tests", "fonts", "OFL.txt"), "w", encoding="utf-8") as g:
        for name, (path, _) in FONTS.items():
            ofl = fetch(cache, path.split("/")[0] + "/OFL.txt", None)
            g.write(f"==== tests/fonts/{name}.ttf: subset of {GOOGLE_FONTS}{path}\n\n")
            g.write(open(ofl, encoding="utf-8").read().strip() + "\n\n")
    return out


def jai_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__ if __doc__ else "usage: make_golden.py <font cache folder>")
    paths = make_fonts(sys.argv[1])
    fonts = {name: hb.Font(hb.Face(hb.Blob.from_file_path(p))) for name, p in paths.items()}
    cmaps = {name: TTFont(p).getBestCmap() for name, p in paths.items()}

    lines = [
        "// Generated by tools/oracle/make_golden.py. Don't edit.",
        f"// HarfBuzz {hb.version_string()} (uharfbuzz {hb.__version__}) shaping tests/fonts/*.ttf.",
        "",
        f'GOLDEN_HARFBUZZ_VERSION :: "{hb.version_string()}";',
        "",
        "GOLDEN_CASES :: Golden_Case.[",
    ]
    for c in CASES:
        text = "".join(r[0] for r in c["runs"])
        data = text.encode("utf-8")
        hb_features = {}
        for tag, value, start, end in c["features"]:
            hb_features.setdefault(tag, []).append((start, len(data) if end < 0 else end, value))

        # Split the hand-made runs where the font changes. A mark stays with the character before it.
        runs = []
        offset = 0
        for sub, direction, script in c["runs"]:
            pieces = []
            for ch in sub:
                n = len(ch.encode("utf-8"))
                cp = ord(ch)
                joiner = cp in (0x200D, 0xFE0F) or 0x1F3FB <= cp <= 0x1F3FF or 0x0300 <= cp <= 0x036F
                font = next((f for f in c["fonts"] if cp in cmaps[f]), c["fonts"][0])
                if pieces and (joiner or pieces[-1][2] == font):
                    pieces[-1][1] += n
                else:
                    pieces.append([offset, n, font])
                offset += n
            for start, length, font in pieces:
                runs.append((start, length, font, direction, script))

        out_runs = []
        for start, length, font, direction, script in runs:
            buf = hb.Buffer()
            buf.add_utf8(data, start, length)
            # kb_text_shape gives each glyph the first character it came from, which is HarfBuzz's cluster level 2.
            # HarfBuzz's default, level 0, also merges each mark and reordered glyph into its base's cluster.
            buf.cluster_level = hb.BufferClusterLevel.CHARACTERS
            buf.direction = "ltr" if direction == "L" else "rtl"
            buf.script = script[1]
            if c["language"][1]:
                buf.language = c["language"][1]
            hb_font = fonts[font]
            variations = {axis: value for index, axis, value in c["variations"] if c["fonts"][index] == font}
            hb_font.set_variations(variations)
            hb.shape(hb_font, buf, hb_features)
            glyphs = [
                f".{{{i.codepoint}, {i.cluster}, {p.x_advance}, {p.y_advance}, {p.x_offset}, {p.y_offset}}}"
                for i, p in zip(buf.glyph_infos, buf.glyph_positions)
            ]
            out_runs.append(
                f"            .{{font_index = {c['fonts'].index(font)}, direction = .{'LTR' if direction == 'L' else 'RTL'}, "
                f"script = .{script[0]}, start = {start}, glyphs = .[{', '.join(glyphs)}]}},"
            )

        features = ", ".join(f'.{{{jai_string(t)}, {v}, {s}, {e}}}' for t, v, s, e in c["features"])
        variations = ", ".join(f'.{{{i}, {jai_string(a)}, {v}}}' for i, a, v in c["variations"])
        codepoints = " ".join(f"{ord(ch):04X}" for ch in text)
        lines += [
            f"    // {codepoints}",
            f"    .{{name = {jai_string(c['name'])}, text = {jai_string(text)},",
            f"        fonts = .[{', '.join(jai_string(f) for f in c['fonts'])}],",
            f"        direction = .{c['direction']}, script = .{c['script']}, language = .{c['language'][0]},",
            f"        features = .[{features}], variations = .[{variations}],",
            "        runs = .[",
            *out_runs,
            "        ]},",
        ]
    lines += ["];", ""]
    dest = os.path.join(ROOT, "tests", "golden.jai")
    with open(dest, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print(f"wrote {dest}: {len(CASES)} cases")


if __name__ == "__main__":
    main()
