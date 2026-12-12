// The C API of this binding: dear_bindings' header for Dear ImGui, and the few functions of tools/imgui_shim.cpp. tools/generate.jai reads this file.
#pragma once
#include "dcimgui_nodefaultargfunctions.h"

#ifdef __cplusplus
extern "C" {
#endif

// Called when a check inside Dear ImGui fails, for all contexts and threads. The program ends with abort() when `handler` returns. Without one, the message goes to stderr first.
typedef void (*imgui_shim_failure_handler)(const char* expression, const char* file, int line);
CIMGUI_API void imgui_shim_set_failure_handler(imgui_shim_failure_handler handler);

// Called when the program made a mistake that Dear ImGui knows how to repair, such as a missing End(). Dear ImGui goes on when `handler` returns.
// `window` is the name of the window it happened in, or NULL.
typedef void (*imgui_shim_mistake_handler)(ImGuiContext* ctx, const char* window, const char* message);
CIMGUI_API void imgui_shim_set_mistake_handler(ImGuiContext* ctx, imgui_shim_mistake_handler handler);

// Whether `ctx` is between NewFrame() and EndFrame().
CIMGUI_API bool imgui_shim_within_frame(const ImGuiContext* ctx);

// Drops what SetNextWindowPos() and the like said, for a window that isn't begun after all. Otherwise the next window would get it.
CIMGUI_API void imgui_shim_skip_window(void);

// The sizes of the structs a program meets, as the archive has them, in the order of tools/imgui_shim.cpp. Writes up to `count` and returns how many there are.
CIMGUI_API int imgui_shim_sizes(int* sizes, int count);

#ifdef __cplusplus
}
#endif
