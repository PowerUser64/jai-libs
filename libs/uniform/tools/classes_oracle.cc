// For maintainers: writes tests/data/classes.txt. Prints, for each pattern on stdin, how many matches RE2 finds in a text of Unicode
// characters in order, each once, and a hash of where they are. The characters are the first 12,288, plane 14's first 512, and those beside
// each multiple of 64 up to U+1FFFF and of 4096 from there. See README.md, "Maintainers".
//
// Build it against RE2 at commit ca93436, whose Unicode tables (13.0) are the ones in upstream/:
//     g++ -O2 -std=c++11 -I re2 classes_oracle.cc re2/obj/libre2.a -pthread -o oracle
//     cut -f 1 tests/data/classes.txt | ./oracle
#include <cstdint>
#include <iostream>
#include <string>
#include <re2/re2.h>

int main() {
  std::string text;
  for (int c = 0; c < 0x110000; c++) {
    if (c >= 0xD800 && c < 0xE000) continue;
    if (c >= 0x3000 && (c + 1) % 64 >= 3 && !(c >= 0xE0000 && c < 0xE0200)) continue;
    if (c >= 0x20000 && (c + 1) % 0x1000 >= 3 && !(c >= 0xE0000 && c < 0xE0200)) continue;
    if (c < 0x80) text += char(c);
    else if (c < 0x800) { text += char(0xC0 | c >> 6); text += char(0x80 | (c & 63)); }
    else if (c < 0x10000) { text += char(0xE0 | c >> 12); text += char(0x80 | (c >> 6 & 63)); text += char(0x80 | (c & 63)); }
    else { text += char(0xF0 | c >> 18); text += char(0x80 | (c >> 12 & 63)); text += char(0x80 | (c >> 6 & 63)); text += char(0x80 | (c & 63)); }
  }
  std::string pattern;
  while (std::getline(std::cin, pattern)) {
    RE2 re(pattern);
    re2::StringPiece match;
    uint64_t hash = 14695981039346656037u;
    int count = 0;
    size_t at = 0;
    while (re.ok() && re.Match(text, at, text.size(), RE2::UNANCHORED, &match, 1)) {
      size_t start = match.data() - text.data(), end = start + match.size();
      for (uint64_t v : {uint64_t(start), uint64_t(end)}) hash = (hash ^ v) * 1099511628211u;
      count++;
      at = end;
    }
    std::cout << pattern << "\t" << count << "\t" << hash << "\n";
  }
}
