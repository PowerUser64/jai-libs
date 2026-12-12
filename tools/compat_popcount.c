/* GCC turns __builtin_popcountll into a call of __popcountdi2 unless it may use the CPU's own instruction, and that is in libgcc. A program linked by a C
   compiler has libgcc; one linked by the official Jai compiler doesn't, and then a library that needs this doesn't link (blake3, box2d: round 9).
   archive_objects in build_common.jai adds this to an archive that needs it, on Linux. Weak and hidden, so it never meets another definition. */
__attribute__((weak, visibility("hidden"))) int __popcountdi2(long long value) {
    unsigned long long v = (unsigned long long) value;
    v = v - ((v >> 1) & 0x5555555555555555ull);
    v = (v & 0x3333333333333333ull) + ((v >> 2) & 0x3333333333333333ull);
    v = (v + (v >> 4)) & 0x0f0f0f0f0f0f0f0full;
    return (int) ((v * 0x0101010101010101ull) >> 56);
}
