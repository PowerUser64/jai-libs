#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Builds Audacity's StaffPad code at the pinned commit as a standalone reference. Usage:
#   tools/oracle/build.sh AUDACITY_CHECKOUT OUTPUT_DIR
# AUDACITY_CHECKOUT is a clone of https://github.com/audacity/audacity at tag Audacity-3.7.9
# (86d74c770974b25188ca2f23bcce47c1181bd08a); only libraries/lib-time-and-pitch, libraries/lib-utility and
# lib-src/pffft are read. Set CXX, CC and FLAGS to change compilers or add options.
#
# It writes, into OUTPUT_DIR:
#   oracle        stock: the C library's sinf, cosf, atan2f and exp2f
#   oracle_shim   the same, with those replaced by the arithmetic in the port's math.jai (libm_shim.c)
#   oracle_sse    the code path MSVC builds take: SSE sincos and atan2 from SimdComplexConversions_sse2.h
#   oracle_nosimd pffft built with PFFFT_SIMD_DISABLE, as on a platform without SSE or NEON
set -eu
AUD=$1; OUT=$2; HERE=$(cd "$(dirname "$0")" && pwd)
CXX=${CXX:-g++}; CC=${CC:-gcc}; FLAGS=${FLAGS:--O2}
mkdir -p "$OUT/obj"
LIB="$AUD/libraries/lib-time-and-pitch"
INC="-I$LIB -I$LIB/StaffPad -I$AUD/libraries/lib-utility -I$AUD/lib-src/pffft"
DEF="-DTIME_AND_PITCH_API= -DUTILITY_API="
# Upstream's headers lean on transitive includes that current standard libraries no longer provide.
PRE="-include cstring -include cmath -include limits -include algorithm -include vector -include string -include optional"

compile_all() { # suffix, extra flags
   S=$1; X=$2
   for f in "$LIB/StaffPad/TimeAndPitch.cpp" "$LIB/StaffPad/FourierTransform_pffft.cpp" "$LIB/FormantShifter.cpp" \
            "$LIB/StaffPadTimeAndPitch.cpp" "$LIB/TimeAndPitchInterface.cpp" "$LIB/AudioContainer.cpp" \
            "$LIB/DummyFormantShifterLogger.cpp" "$LIB/FormantShifterLogger.cpp" "$HERE/stubs.cpp" "$HERE/harness.cpp"; do
      $CXX -std=c++17 $FLAGS -fno-builtin $DEF $PRE $INC $X -c "$f" -o "$OUT/obj/$(basename "$f").$S.o"
   done
}
compile_all stock ""
compile_all sse "-DUSE_SSE2_COMPLEX=1"
$CC $FLAGS -fno-builtin -c "$AUD/lib-src/pffft/pffft.c" -o "$OUT/obj/pffft.o"
$CC $FLAGS -fno-builtin -DPFFFT_SIMD_DISABLE -c "$AUD/lib-src/pffft/pffft.c" -o "$OUT/obj/pffft_nosimd.o"
$CC $FLAGS -fno-builtin -c "$HERE/libm_shim.c" -o "$OUT/obj/libm_shim.o"
$CXX "$OUT"/obj/*.stock.o "$OUT/obj/pffft.o" -lm -o "$OUT/oracle"
$CXX "$OUT"/obj/*.stock.o "$OUT/obj/pffft.o" "$OUT/obj/libm_shim.o" -lm -o "$OUT/oracle_shim"
$CXX "$OUT"/obj/*.sse.o "$OUT/obj/pffft.o" -lm -o "$OUT/oracle_sse"
$CXX "$OUT"/obj/*.stock.o "$OUT/obj/pffft_nosimd.o" -lm -o "$OUT/oracle_nosimd"
