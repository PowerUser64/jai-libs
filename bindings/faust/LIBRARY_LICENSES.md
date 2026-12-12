# faust: licenses of the library functions

Faust's standard library comes from many authors, and its functions have different licenses. This page lists those that ask most of you, those that state none, and says how to check a program. It's about the 50 files of Faust 2.95.5 that are in this package. [README.md](README.md#license) has the licenses of the rest. **This is a summary, not legal advice.**

## Functions under the GPL, AGPL and others

Many of the embedded libraries carry an exception that says of the compiled code that it "has no obligation to be LGPL or GPL", and many functions declare STK-4.3 or MIT. Faust 2.95.5's libraries declare these others on individual functions, and this binding keeps them as upstream ships them:

| Declared license | Functions |
|---|---|
| **AGPL-3.0-only** (2) | `ba.processArray`, `ba.tabulateNd` |
| **GPL-3.0-only** (24 in `co.`) | `ratio2strength`, `strength2ratio`, `peak_compression_gain_mono_db`, `peak_compression_gain_N_chan_db`, `FFcompressor_N_chan`, `FBcompressor_N_chan`, `FBFFcompressor_N_chan`, `RMS_compression_gain_mono_db` |
| | `RMS_compression_gain_N_chan_db`, `RMS_FBFFcompressor_N_chan`, `RMS_FBcompressor_peak_limiter_N_chan`, `peak_compression_gain_mono`, `peak_compression_gain_N_chan`, `RMS_compression_gain_mono`, `RMS_compression_gain_N_chan`, `peak_expansion_gain_N_chan_db` |
| | `peak_expansion_gain_mono_db`, `expander_N_chan`, `expanderSC_N_chan`, `limiter_lad_N`, `limiter_lad_mono`, `limiter_lad_stereo`, `limiter_lad_quad`, `limiter_lad_bw` |
| **GPL-3.0-only** (5 in `ba.`) | `parallelOp`, `parallelMax`, `parallelMin`, `parallelMean`, `parallelRMS` |
| **GPL-3.0-only** (2 in `re.`) | `vital_rev`, `kb_rom_rev1` |
| **GPL-3.0-only** (2 in `dm.`) | `vital_rev_demo`, `kb_rom_rev1_demo` |
| **GPL-2.0-or-later** (2) | `dm.jprev_demo`, `dm.greyhole_demo` |
| **GPL-3.0**, by a comment on their section of basics.lib, with nothing declared per function (9) | `ba.slidingReduce`, `slidingSum`, `slidingSump`, `slidingMax`, `slidingMin`, `slidingMean`, `slidingMeanp`, `slidingRMS`, `slidingRMSp` |

Others declare the LGPL with no mention of the exception: `it.frdtable` and `it.frwtable` (LGPL-3.0-only), the five `ja_` hysteresis functions and `dm.ja_transformer_demo` (LGPL-2.1-only), and `dm.freeverb_demo`, `dm.vocoder_demo` and all of tonestacks.lib (LGPL-2.1-or-later). The eight functions of dx7.lib and its parts declare Apache-2.0. basics.lib's and compressors.lib's file headers do carry the exception, alongside the declarations above; how the two combine for a program you distribute is a legal question this page doesn't answer. A function under one license can call one under another: `si.softmax` calls `ba.parallelMax`. Nothing here stops you using them, and tests may, but no build step warns you about them yet.

## To check a program

Look at the "meta" list in `factory_json(factory)`, which names the declared license of each function it used, directly or not, as `"basics.lib/parallelMax:licence": "GPL-3.0-only"`. Upstream spells it both `license` and `licence`, so search for `GPL`, and pass over `LicenseRef-LGPL-2.1-or-later-with-Faust-exception`. The `.ll` file from [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin)'s `tools/faust_aot.jai` holds the same JSON. **That list can't show the `sliding` functions:** nothing is declared on them, so `ba.slidingSum` reports nothing. Search your own program for them, and for what calls them: `fi.avg_rect` declares STK-4.3 and calls `ba.slidingMean`, and `an.abs_envelope_rect`, `an.ms_envelope_rect` and `an.rms_envelope_rect` call `fi.avg_rect`, and those reach other functions in analyzers.lib and debug.lib. `faust_embedded_library` gives each file's text, so you can read what's declared and what calls what; this isn't a complete list of callers.

## Files and functions that state no license

This is what we found by searching the 50 files for license and copyright lines. It can't be shown to be all.

- **mi.lib,** mass-interaction models, which `stdfaust.lib` names, as it does most libraries. It has `declare copyright "2018-2020 GRAME / GIPSA-Lab"`. In upstream's repository of the libraries, commit 8dba3217 (2019-06-20, "Adding license terms and sources to mi.lib") put the MIT License into it, and commit af35b764 (2020-04-30, "Updating mi.lib and making it a standard library") took it out.
- **tubes.lib,** amplifier tubes, says that it's "from the Guitarix project". The sources conflict: its predecessor, `tube.lib`, declared `license "LGPL"` when it came into Faust's repository (commit fead0106, 2013-10-27). Guitarix's `COPYING` says that the code written for it is under "GPL version 2 or later", and `tools/tube_transfer.py` there, which makes the tables, has the notice of the GPL, version 2 or later. So does `valve.h`, which came with the tables in that commit of 2013: "Copyright (C) 2009, 2010 Hermann Meyer, James Warden, Andreas Degert, Copyright (C) 2011 Pete Shorthose".
- **motion.lib,** for motion sensors, states no license or copyright for the file. Four functions declare MIT: `mo.motionEnvelopeRange`, `motionEnvelopeUD`, `totalAccelRange` and `totalAccelUD`. The other 24 definitions declare none, and 17 of them name Christophe Lebreton as author. It came into upstream's repository with commit b185a9d1 (2025-12-14).
- **Contributed functions.** Some libraries have a section, outside of GRAME's with the LGPL header, that says: "All contributions below should indicate both the contributor and terms of license." These there, or after it, declare no license: `os.polyblep`, `polyblep_saw`, `polyblep_square` and `polyblep_triangle` (author Jacek Wieczorek), `re.springreverb` (Daniel Leonov), `si.rev` (Yann Orlarey) and `ve.oneVocoderBand` (Romain Michon). Neither do two environments that hold the code of others: `CZ` in oscillators.lib, ported by Bart Brouns from Mike Moser-Booth's, whose callers such as `os.CZsaw` declare STK-4.3, and `jp_gh_rev` in reverbs.lib, whose callers `re.jpverb` and `re.greyhole` declare MIT.
- **Single functions** in files that otherwise declare a license for each function: `clip`, `_clip`, `softclipEnv`, `_wavefold` and the helpers that start with `R` in aanl.lib; `_ScaleCurve`, `ScaleLevel`, `ScaleVelocity`, `ScaleRate`, `scaleoutlevel` and `q24_to_linear` in dx7/env.lib; two rate tables in dx7/lfo.lib; and some helpers in filters.lib and wdmodels.lib, most with names that start with `_`.

## Files that are left out

After 2.95.5-4, this package doesn't have `dx7presets/dx7_brass.syx.lib`. It was made from `dx7presets/brass.syx`, a preset file for Yamaha's DX7, as that folder's README says, and neither states a license or copyright. Both are also missing from the source archive beside the packages. No other library file imports them, and building doesn't need them. None of the library's 32 instruments compiled with Faust 2.95.5 anyway: they call `dx.dx7_algo`, which its dx7.lib no longer offers. A program that only imports the file has to drop that line.

## What the GPL and AGPL ask, in their own words

The texts are [GPL-3.0.txt](vendor/licenses/GPL-3.0.txt) and [AGPL-3.0.txt](vendor/licenses/AGPL-3.0.txt). "Convey" is their word for giving a copy to someone else.

- **If you don't give the program to anyone,** section 2 of both lets you "make, run and propagate covered works that you do not convey, without conditions so long as your license otherwise remains in force". AGPL's section 13, below, is the exception to look at.
- **If you distribute a program that is based on such a function,** section 5(c) says: "You must license the entire work, as a whole, under this License to anyone who comes into possession of a copy." Section 6 lets you convey it in compiled form "provided that you also convey the machine-readable Corresponding Source under the terms of this License". Section 10 says: "You may not impose any further restrictions on the exercise of the rights granted or affirmed under this License." GPL-2.0-or-later lets you choose version 2's terms or a later version's: version 2's are in its sections 2 and 3.
- **If people use it over a network,** AGPL's section 13 adds: "if you modify the Program, your modified version must prominently offer all users interacting with it remotely through a computer network (if your version supports such interaction) an opportunity to receive the Corresponding Source of your version". That's for `ba.processArray` and `ba.tabulateNd`.
- **If you link this archive and use none of these functions,** the program still holds their source text, as data: all 50 library files are in the archive. For source text passed on unchanged, section 4 asks you to "keep intact all notices" and to "give all recipients a copy of this License along with the Program". The texts in `vendor/licenses/` are there for that. Section 5 says that including a covered work in an "aggregate" "does not cause this License to apply to the other parts of the aggregate". It calls a compilation that if the other works are "separate and independent", "not by their nature extensions of the covered work", and "not combined with it such as to form a larger program".

## What this page doesn't answer

These questions are for a lawyer, and this page doesn't answer them: whether code that Faust compiled from a GPL function is a work based on it, and what follows if a function calls one under another license; what applies to what states no license; whether library text inside your program is an aggregate; and whether it changes anything that your program compiles the Faust code itself, on the user's machine.

The counts come from the library text in the linux-x64 and linux-arm64 archives; the checks ran on linux-x64. This is a summary, not legal advice.
