# What's different from kb_text_shape

What this library changes in kb_text_shape 2.33, and what it does itself. For everything else, see [README.md](README.md).

## Changes in the C code

The archive is built from a changed copy of the header, and `vendor/include/` has upstream's own. These changes are in what `shape` and `find_breaks` give. Packages up to 2.33-1 have none of them, and 2.33-2 has only the two about emoji:

| | kb_text_shape 2.33 | This library |
|---|---|---|
| **Graphemes in emoji** | A boundary after the second joiner, as in 👨‍👩‍👧 | None, as UAX #29's GB11 says. This is upstream's open pull request [#114](https://github.com/JimmyLefevre/kb/pull/114), by Kelimion |
| **Anchors and class tables that a font leaves out** | A crash, with ordinary Khmer words and Noto's Khmer fonts | The mark isn't attached there, and a glyph without a class table is in class 0, as in HarfBuzz. This change is ours |
| **Joiners in Sinhala and other scripts of the Universal Shaping Engine** | A zero-width joiner ended the syllable, so ශ්‍රී fell apart | The syllable goes on, as in HarfBuzz. In malformed text, a sign without a letter before it, such as a vowel sign or the anusvara, gets no dotted circle any more when a joiner follows it. A virama still gets one. This change is ours |
| **Marks after glyphs that a font splits** | The hamza in الإ could go to the alef before the lam | As in HarfBuzz. This change is ours |
| **Lines in emoji** | A line could break inside, with two joiners or with one and U+FE0F | None, as UAX #14's LB8a says. This change is ours |

Of the 5,225 emoji in Unicode 17's `emoji-test.txt`, 1,555 get a break inside with kb_text_shape itself. None do here, and `tests/unicode.jai` checks them all.

## What this module does itself

These are in Jai, so they need no other archive. kb_text_shape's own answers, through `C`, are as upstream's, but for the changes above.

- **Directions.** `shape` and `find_breaks` follow Unicode's Bidirectional Algorithm ([bidi.jai](bidi.jai)). kb_text_shape decides in one pass, and the rules need to look ahead: in Unicode 17's `BidiCharacterTest.txt`, it gives a wrong direction in 35,673 of the 91,605 cases without explicit controls, and it ignores the controls.
- **Fonts with an explicit `script`.** kb_text_shape chooses no font then. With two fonts and `script = .HEBREW`, "שלום" came out as four missing glyphs if the first font had no Hebrew.
- **Scripts that go on for more than 32767 bytes** without a line break. kb_text_shape loses where they started, and shaped them as no script.
- **A closing quotation mark at the end of a text.** A line could break before the » of "a »" (UAX #14, LB15b).
- **Breaks in order.** `find_breaks` takes a time that grows with the text, and not with its square: for 40 KB of English, 0.2 µs a byte instead of 8. kb_text_shape can also give a change of script after later breaks.

## What it costs

Text that's all left to right is split as kb_text_shape does it. Shaping it takes at most 0.6% more instructions than with kb_text_shape's own directions (counted for English and Hindi). Hebrew takes 43% more, and a text that changes direction at every word 71% more.
