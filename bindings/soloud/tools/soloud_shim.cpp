// Compiled into the soloud archive by tools/build_libs.jai, next to SoLoud's own sources.
//
// 1. The little of the C++ runtime SoLoud needs, so the archive doesn't depend on libstdc++ or libc++. SoLoud is built
//    with -fno-exceptions -fno-rtti -fno-threadsafe-statics, which leaves only these. tools/build_libs.jai localizes
//    them with the rest of the library, so they can't meet another C++ runtime in the same program. MSVC provides its
//    own through the /MD CRT, so this part is off on Windows.
//
// 2. C entry points for what soloud_c.h leaves out: DuckFilter, EqFilter and the engine a source last played on.
//
// 3. Safe destruction of a source that outlives its engine. ~AudioSource calls back into the engine it last played on,
//    and nothing tells a source when that engine goes away. So the module registers engines here, and a source whose
//    engine is gone forgets it before being deleted. Each engine also gets its own range of source IDs: an engine can
//    land on a freed one's address, and a stale source must not match a voice there.
#include <stdlib.h>
#include <atomic>
#include "soloud.h"
#include "soloud_duckfilter.h"
#include "soloud_eqfilter.h"

#if !defined(_MSC_VER)
#define SHIM_WEAK __attribute__((weak))

// A failed allocation aborts: SoLoud is built without exceptions and doesn't check `new` everywhere it could.
static void *shim_alloc(size_t size)
{
    void *p = malloc(size ? size : 1);
    if (!p) abort();
    return p;
}

SHIM_WEAK void *operator new(size_t size) { return shim_alloc(size); }
SHIM_WEAK void *operator new[](size_t size) { return shim_alloc(size); }
SHIM_WEAK void operator delete(void *p) noexcept { free(p); }
SHIM_WEAK void operator delete[](void *p) noexcept { free(p); }
SHIM_WEAK void operator delete(void *p, size_t) noexcept { free(p); }
SHIM_WEAK void operator delete[](void *p, size_t) noexcept { free(p); }

extern "C" SHIM_WEAK void __cxa_pure_virtual() { abort(); }
#endif

namespace
{
    struct LiveEngine
    {
        SoLoud::Soloud *engine;
        LiveEngine *next;
    };

    LiveEngine *gLiveEngines = 0;
    unsigned int gNextSourceIdBase = 0;
    std::atomic_flag gLiveEnginesLock = ATOMIC_FLAG_INIT;

    struct Guard
    {
        Guard() { while (gLiveEnginesLock.test_and_set(std::memory_order_acquire)) {} }
        ~Guard() { gLiveEnginesLock.clear(std::memory_order_release); }
    };
}

extern "C" {

void soloud_shim_engine_created(void *engine)
{
    LiveEngine *node = new LiveEngine;
    Guard guard;
    gNextSourceIdBase += 1u << 16;
    ((SoLoud::Soloud *)engine)->mAudioSourceID = gNextSourceIdBase;
    node->engine = (SoLoud::Soloud *)engine;
    node->next = gLiveEngines;
    gLiveEngines = node;
}

void soloud_shim_engine_destroyed(void *engine)
{
    LiveEngine *found = 0;
    {
        Guard guard;
        for (LiveEngine **at = &gLiveEngines; *at; at = &(*at)->next)
        {
            if ((*at)->engine == (SoLoud::Soloud *)engine)
            {
                found = *at;
                *at = found->next;
                break;
            }
        }
    }
    delete found;
}

void soloud_shim_source_destroy(void *source)
{
    SoLoud::AudioSource *s = (SoLoud::AudioSource *)source;
    bool alive = false;
    {
        Guard guard;
        for (LiveEngine *at = gLiveEngines; at; at = at->next)
            if (at->engine == s->mSoloud) alive = true;
    }
    if (!alive) s->mSoloud = 0;
    delete s;
}

// The engine this source last played on, or null.
void *soloud_shim_source_engine(void *source)
{
    return ((SoLoud::AudioSource *)source)->mSoloud;
}

void *soloud_shim_DuckFilter_create() { return new SoLoud::DuckFilter; }
int soloud_shim_DuckFilter_setParams(void *filter, void *engine, unsigned int listen_to, float on_ramp, float off_ramp, float level)
{
    return ((SoLoud::DuckFilter *)filter)->setParams((SoLoud::Soloud *)engine, listen_to, on_ramp, off_ramp, level);
}

void *soloud_shim_EqFilter_create() { return new SoLoud::EqFilter; }
int soloud_shim_EqFilter_setParam(void *filter, unsigned int band, float volume)
{
    return ((SoLoud::EqFilter *)filter)->setParam(band, volume);
}

}
