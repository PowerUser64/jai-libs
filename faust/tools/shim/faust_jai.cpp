// See faust_jai.h. tools/build_libs.jai copies this to compiler/jai_shim/, where upstream's CMake glob finds it.
#include <cstdlib>
#include <cstring>
#include <string>

#include "faust/export.h"
#include "lock_api.hh"
#include "faust_jai.h"
#include "interpreter/interpreter_dsp_aux.hh"

struct EmbeddedLibrary {
    const char*          name;
    const unsigned char* data;
};
// Written by tools/build_libs.jai into embedded_libraries.cpp.
extern const EmbeddedLibrary gFaustJaiLibraries[];
extern const int             gFaustJaiLibraryCount;

#ifdef _WIN32
#include <math.h>
// Declared in llvm-c/Support.h. The archive holds LLVM, so nothing more is needed to link it.
extern "C" void LLVMAddSymbol(const char* name, void* value);

// The JIT resolves C math functions by looking in the loaded DLLs, but on x64 MSVC defines these in its headers and the
// CRT exports nothing by those names. Compiled code then calls address zero: `abs` in Faust crashed, as fabsf.
static float jai_fabsf(float x) { return fabsf(x); }
static float jai_hypotf(float x, float y) { return hypotf(x, y); }
static float jai_ldexpf(float x, int e) { return ldexpf(x, e); }
static float jai_frexpf(float x, int* e) { return frexpf(x, e); }

static void register_inline_math()
{
    LLVMAddSymbol("fabsf", reinterpret_cast<void*>(jai_fabsf));
    LLVMAddSymbol("hypotf", reinterpret_cast<void*>(jai_hypotf));
    LLVMAddSymbol("ldexpf", reinterpret_cast<void*>(jai_ldexpf));
    LLVMAddSymbol("frexpf", reinterpret_cast<void*>(jai_frexpf));
}
#else
static void register_inline_math() {}
#endif

extern "C" {

LIBFAUST_API bool faustjai_start(void)
{
    static const bool started = (register_inline_math(), startMTDSPFactories());
    return started;
}

LIBFAUST_API void faustjai_lock(void) { gDSPFactoriesLock->Lock(); }

LIBFAUST_API void faustjai_unlock(void) { gDSPFactoriesLock->Unlock(); }

LIBFAUST_API int faustjai_embedded_library_count(void) { return gFaustJaiLibraryCount; }

LIBFAUST_API const char* faustjai_embedded_library_name(int index)
{
    if (index < 0 || index >= gFaustJaiLibraryCount) return nullptr;
    return gFaustJaiLibraries[index].name;
}

LIBFAUST_API const char* faustjai_embedded_library(const char* name)
{
    if (!name) return nullptr;
    for (int i = 0; i < gFaustJaiLibraryCount; i++) {
        if (strcmp(gFaustJaiLibraries[i].name, name) == 0) {
            return reinterpret_cast<const char*>(gFaustJaiLibraries[i].data);
        }
    }
    size_t length = strlen(name);
    for (int i = 0; i < gFaustJaiLibraryCount; i++) {
        const char* candidate = gFaustJaiLibraries[i].name;
        size_t      total     = strlen(candidate);
        if (total > length && candidate[total - length - 1] == '/' &&
            strcmp(candidate + total - length, name) == 0) {
            return reinterpret_cast<const char*>(gFaustJaiLibraries[i].data);
        }
    }
    return nullptr;
}

LIBFAUST_API char* faustjai_interpreter_sha_key(void* factory)
{
    return strdup(static_cast<interpreter_dsp_factory*>(factory)->getSHAKey().c_str());
}

LIBFAUST_API char* faustjai_interpreter_name(void* factory)
{
    return strdup(static_cast<interpreter_dsp_factory*>(factory)->getName().c_str());
}
}
