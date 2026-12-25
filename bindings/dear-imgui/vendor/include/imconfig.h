// Dear ImGui's configuration for this binding. Not upstream's file: upstream means imconfig.h to be edited, and this is the edited one.
// The archive, the generated Jai module and the C++ programs in tools/oracle/ all read it, since some of these change struct layouts.
#pragma once

// Old names and fields, kept by upstream for old programs. Leaving them out changes the layout of ImGuiIO, ImGuiStyle and others.
#define IMGUI_DISABLE_OBSOLETE_FUNCTIONS

// Characters beyond U+FFFF, such as emoji. ImWchar has 4 bytes instead of 2.
#define IMGUI_USE_WCHAR32

// The library starts no programs and needs no system libraries. Upstream's defaults open links with fork() and exec(), or ShellExecute.
#define IMGUI_DISABLE_DEFAULT_SHELL_FUNCTIONS
#define IMGUI_DISABLE_WIN32_DEFAULT_CLIPBOARD_FUNCTIONS
#define IMGUI_DISABLE_WIN32_DEFAULT_IME_FUNCTIONS

// The same vertices on every processor. With SSE, upstream normalizes the edges of lines and shapes with RSQRTSS, an approximation whose last bits differ
// between Intel's and AMD's processors: golden files made on an AMD Ryzen failed on an Intel Xeon in 61 of 4,719 vertices of the last frame. Without it,
// it's 1/sqrtf, as upstream has on ARM64 and everywhere else. tools/imgui_shim.cpp fails to compile if this is lost.
#define IMGUI_DISABLE_SSE

#ifdef __cplusplus

// Each thread has its own current context, so that threads can work on a context each. Upstream's way to do that: see the comment above GImGui in imgui.cpp.
// Not C++'s thread_local, which makes a function call of each use.
#if defined(_MSC_VER)
#define IMGUI_SHIM_THREAD __declspec(thread)
#else
#define IMGUI_SHIM_THREAD __thread
#endif
struct ImGuiContext;
extern IMGUI_SHIM_THREAD ImGuiContext* imgui_shim_current_context;
#define GImGui imgui_shim_current_context

// A failed check inside Dear ImGui goes to the program's own message and then ends the program. It never returns: the code behind a check counts on it.
#if defined(_MSC_VER)
extern "C" __declspec(noreturn) void imgui_shim_failed(const char* expression, const char* file, int line);
#else
extern "C" void imgui_shim_failed(const char* expression, const char* file, int line) __attribute__((noreturn));
#endif
#define IM_ASSERT(_EXPR) ((_EXPR) ? (void)0 : imgui_shim_failed(#_EXPR, __FILE__, __LINE__))

#endif
