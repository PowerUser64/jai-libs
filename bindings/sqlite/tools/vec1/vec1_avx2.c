/*
** vec1 for x64 with AVX2 and FMA. tools/build_libs.jai compiles it with -DVEC1SIMD=AVX2 and the AVX2 flags, and only
** vec1_scalar.c's entry point calls into it, after checking the CPU. The separate file exists so that the two objects
** get different names.
*/
#include "vec1.c"
