// Small additions to libfaust's C API, compiled into the archive by tools/build_libs.jai. Nothing else in the
// archive is reachable from Jai except upstream's own C headers.
#ifndef FAUST_JAI_H
#define FAUST_JAI_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Upstream's API lock only exists after startMTDSPFactories(). This creates it exactly once, however many threads
// ask at the same moment, which a plain call to startMTDSPFactories() does not promise.
bool faustjai_start(void);

// Holds and releases upstream's recursive API lock, for spans that must exclude other compiles on other threads: a
// createLibContext() ... destroyLibContext() scope replaces the one global compiler state. faustjai_start() first.
void faustjai_lock(void);
void faustjai_unlock(void);

// The .lib files compiled into the archive. Names are relative to Faust's `libraries` folder, as in `stdfaust.lib`.
int faustjai_embedded_library_count(void);
const char* faustjai_embedded_library_name(int index);
// NUL-terminated contents, or null when the name is not embedded. A bare name also finds a file in a subfolder, because
// dx7/operator.lib imports its neighbour as plain "pitchenv.lib", and on disk Faust looks next to the importing file.
const char* faustjai_embedded_library(const char* name);

// What the interpreter's C API leaves out and its LLVM counterpart has. Free the results with freeCMemory.
char* faustjai_interpreter_sha_key(void* factory);
char* faustjai_interpreter_name(void* factory);

#ifdef __cplusplus
}
#endif
#endif
