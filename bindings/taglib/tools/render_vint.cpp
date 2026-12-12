/***************************************************************************
 *   This library is free software; you can redistribute it and/or modify  *
 *   it under the terms of the GNU Lesser General Public License version   *
 *   2.1 as published by the Free Software Foundation.                     *
 *                                                                         *
 *   This library is distributed in the hope that it will be useful, but   *
 *   WITHOUT ANY WARRANTY; without even the implied warranty of            *
 *   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU     *
 *   Lesser General Public License for more details.                       *
 *                                                                         *
 *   You should have received a copy of the GNU Lesser General Public      *
 *   License along with this library; if not, write to the Free Software   *
 *   Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA         *
 *   02110-1301  USA                                                       *
 *                                                                         *
 *   Alternatively, this file is available under the Mozilla Public        *
 *   License Version 1.1.  You may obtain a copy of the License at         *
 *   http://www.mozilla.org/MPL/                                           *
 ***************************************************************************/

// This replaces one function of TagLib 2.3.2, EBML::renderVINT in taglib/matroska/ebml/ebmlutils.cpp. Written for jai-libs
// (https://github.com/PowerUser64/jai-libs) on 2026-12-12, with TagLib's function and its later correction known, and so
// under TagLib's own license, above, and not under the repository's MIT License. TagLib's file isn't changed:
// tools/build_libs.jai compiles it with the function under another name.
//
// TagLib 2.3.2 writes a size of 127, 16383 or 2097151 in as few bytes as hold the number, and such a size means "unknown"
// in Matroska (RFC 8794, 6.2): the element isn't found, or takes in what follows it. Later versions of TagLib have this
// corrected.

#include <algorithm>
#include <cstdint>

#include "ebmlutils.h"
#include "tbytevector.h"

using namespace TagLib;

ByteVector EBML::renderVINT(uint64_t number, int minSizeLength)
{
    int bytes = std::max(minSizeLength, 1);
    while (bytes < 8 && number >= ((uint64_t) 1 << (7 * bytes)) - 1) bytes++;
    number |= (uint64_t) 1 << (7 * bytes);
    ByteVector result((unsigned int) bytes, 0);
    for (int i = bytes - 1; i >= 0; i--, number >>= 8) result[i] = (char) (number & 0xff);
    return result;
}
