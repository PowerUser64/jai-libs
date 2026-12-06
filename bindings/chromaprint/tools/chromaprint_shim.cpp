// Compiled into the chromaprint archive on Linux by tools/build_libs.jai, next to Chromaprint's own sources.
//
// The little of the C++ runtime Chromaprint needs, so the archive depends on neither libstdc++ nor libc++. The sources
// are built with -fno-exceptions -fno-rtti -fno-threadsafe-statics, and use std::vector, std::string and <algorithm>,
// which are templates, so only these are left. tools/build_libs.jai then makes all of it local, so it can't meet
// another C++ runtime in the same program, and fails if anything from a runtime is still needed.
//
// A failed allocation or a length error aborts: nothing here can throw, and Chromaprint has no way to report either.
//
// macOS links the system libc++, and Windows the /MD CRT, so neither compiles this file.
#include <stdio.h>
#include <stdlib.h>
#include <string>

static void *shim_alloc(size_t size)
{
    void *p = malloc(size ? size : 1);
    if (!p) abort();
    return p;
}

[[noreturn]] static void shim_die(const char *what)
{
    fprintf(stderr, "chromaprint: %s\n", what ? what : "fatal error");
    abort();
}

void *operator new(size_t size) { return shim_alloc(size); }
void *operator new[](size_t size) { return shim_alloc(size); }
void operator delete(void *p) noexcept { free(p); }
void operator delete[](void *p) noexcept { free(p); }
void operator delete(void *p, size_t) noexcept { free(p); }
void operator delete[](void *p, size_t) noexcept { free(p); }

extern "C" void __cxa_pure_virtual() { shim_die("pure virtual call"); }

// std::string's members live in the runtime, declared `extern template` in its headers. This makes them here instead.
// Under GCC, its `npos` would be a kind of global that objcopy can't localize, unless built with -fno-gnu-unique, which
// tools/build_libs.jai does.
template class std::basic_string<char>;

#if defined(_LIBCPP_VERSION)
_LIBCPP_BEGIN_NAMESPACE_STD
void __libcpp_verbose_abort(const char *format, ...) noexcept { shim_die(format); }
_LIBCPP_END_NAMESPACE_STD
#elif defined(__GLIBCXX__)
namespace std
{
    void __throw_bad_alloc() { shim_die("out of memory"); }
    void __throw_bad_array_new_length() { shim_die("bad array new length"); }
    void __throw_logic_error(const char *what) { shim_die(what); }
    void __throw_length_error(const char *what) { shim_die(what); }
    void __throw_out_of_range(const char *what) { shim_die(what); }
    void __throw_out_of_range_fmt(const char *what, ...) { shim_die(what); }
    void __throw_invalid_argument(const char *what) { shim_die(what); }
}
#endif
