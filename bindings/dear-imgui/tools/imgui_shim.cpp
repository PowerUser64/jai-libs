// What dear_bindings' C API lacks for the Jai module. The declarations are in vendor/include/imgui_shim.h.
#include "imgui.h"
#include "imgui_internal.h"
#include <stdio.h>
#include <stdlib.h>

// See IMGUI_DISABLE_SSE in imconfig.h: what's drawn mustn't depend on the processor's RSQRTSS.
#ifdef IMGUI_ENABLE_SSE
#error "IMGUI_ENABLE_SSE is on: Dear ImGui's vertices would differ between processors"
#endif

IMGUI_SHIM_THREAD ImGuiContext* imgui_shim_current_context = NULL;

extern "C" {

typedef void (*imgui_shim_failure_handler)(const char* expression, const char* file, int line);
typedef void (*imgui_shim_mistake_handler)(ImGuiContext* ctx, const char* window, const char* message);

static imgui_shim_failure_handler failure_handler = NULL;

IMGUI_API void imgui_shim_set_failure_handler(imgui_shim_failure_handler handler) { failure_handler = handler; }

IMGUI_API void imgui_shim_failed(const char* expression, const char* file, int line)
{
    // A handler that uses Dear ImGui itself and fails there doesn't get called again.
    imgui_shim_failure_handler handler = failure_handler;
    failure_handler = NULL;
    if (handler) handler(expression, file, line);
    else { fprintf(stderr, "Dear ImGui: %s failed (%s:%d)\n", expression, file, line); fflush(stderr); }
    abort();
}

static void on_mistake(ImGuiContext* ctx, void* handler, const char* message)
{
    const ImGuiWindow* window = ctx->CurrentWindow;
    ((imgui_shim_mistake_handler)handler)(ctx, window ? window->Name : NULL, message);
}

IMGUI_API void imgui_shim_set_mistake_handler(ImGuiContext* ctx, imgui_shim_mistake_handler handler)
{
    ctx->ErrorCallback = handler ? on_mistake : NULL;
    ctx->ErrorCallbackUserData = (void*)handler;
}

IMGUI_API bool imgui_shim_within_frame(const ImGuiContext* ctx) { return ctx->WithinFrameScope; }

IMGUI_API void imgui_shim_skip_window() { GImGui->NextWindowData.ClearFlags(); }

IMGUI_API int imgui_shim_sizes(int* sizes, int count)
{
    static const int all[] = {
        (int)sizeof(ImGuiIO), (int)sizeof(ImGuiStyle), (int)sizeof(ImGuiPlatformIO), (int)sizeof(ImGuiViewport), (int)sizeof(ImGuiInputTextCallbackData),
        (int)sizeof(ImGuiTableSortSpecs), (int)sizeof(ImGuiPayload), (int)sizeof(ImGuiListClipper), (int)sizeof(ImDrawData), (int)sizeof(ImDrawList),
        (int)sizeof(ImDrawCmd), (int)sizeof(ImDrawVert), (int)sizeof(ImDrawIdx), (int)sizeof(ImTextureData), (int)sizeof(ImTextureRef), (int)sizeof(ImFontAtlas),
        (int)sizeof(ImFontConfig), (int)sizeof(ImFont), (int)sizeof(ImFontGlyph), (int)sizeof(ImWchar),
    };
    const int n = (int)(sizeof(all) / sizeof(all[0]));
    for (int i = 0; i < n && i < count; i++) sizes[i] = all[i];
    return n;
}

}

// Dear ImGui fills these two tables the first time it makes a context, and two threads could do that at once. Here it's before main(), or while a shared
// library is being loaded. The font loader's table doesn't change after that: see the changes in tools/build_libs.jai.
static bool prepare() { ImTextInitClassifiers(); ImFontAtlasGetFontLoaderForStbTruetype(); return true; }
static bool prepared = prepare();
