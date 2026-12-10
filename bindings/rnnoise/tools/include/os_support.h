/* RNNoise 0.2's src/vec_neon.h and the plain-C half of src/vec.h include "os_support.h", which the release doesn't
 * contain: it's Opus's, where these files came from. They need only OPUS_CLEAR from it, which is RNNoise's RNN_CLEAR.
 * Without this, the 0.2 tarball doesn't build for arm64 at all. Written for the Jai binding; tools/build_libs.jai and
 * tools/oracle.jai put this folder on the include path. SPDX-License-Identifier: MIT */
#ifndef RNNOISE_JAI_OS_SUPPORT_H
#define RNNOISE_JAI_OS_SUPPORT_H
#include "common.h"
#define OPUS_CLEAR(dst, n) RNN_CLEAR(dst, n)
#endif
