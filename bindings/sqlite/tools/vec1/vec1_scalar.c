/*
** vec1 for x64 without AVX2. This object also holds the entry point, sqlite3_vec1_init, which uses the AVX2 object
** (vec1_avx2.c) instead on a CPU that has AVX2. tools/build_libs.jai compiles it with -DVEC1SIMD=SCALAR; the separate
** file exists so that the two objects get different names.
**
** vec1 asks the compiler's runtime whether the CPU has AVX2, with __builtin_cpu_supports. That puts __cpu_model and
** __cpu_indicator_init into every program's link, from libgcc or compiler-rt, and zig's compiler-rt was seen to answer
** "no" on an AVX2 CPU. So with GCC and Clang this asks the CPU itself: AVX2 and FMA, which the AVX2 object also uses,
** and an operating system that saves the AVX registers. MSVC has its own check in vec1.c, with no runtime dependency.
*/
#if defined(__GNUC__) && defined(__x86_64__)
# include <cpuid.h>
static int jaiVec1HasAvx2(void){
  unsigned int a, b, c, d, lo, hi;
  if( !__get_cpuid(1, &a, &b, &c, &d) ) return 0;
  if( !(c & bit_OSXSAVE) || !(c & bit_AVX) || !(c & bit_FMA) ) return 0;
  __asm__ __volatile__("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
  (void)hi;
  if( (lo & 6)!=6 ) return 0;
  if( __get_cpuid_max(0, 0)<7 ) return 0;
  __cpuid_count(7, 0, a, b, c, d);
  return (b & bit_AVX2)!=0;
}
# define __builtin_cpu_init() ((void)0)
# define __builtin_cpu_supports(feature) jaiVec1HasAvx2()
#endif

#include "vec1.c"
