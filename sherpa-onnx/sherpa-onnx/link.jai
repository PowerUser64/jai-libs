// The one place that knows where the prebuilt archive is. Paths are relative to this file.
#if OS == .LINUX && CPU == .X64 sherpa_lib :: #library,no_dll "lib/linux-x64/libsherpa-onnx";
else #if OS == .LINUX && CPU == .ARM64 sherpa_lib :: #library,no_dll "lib/linux-arm64/libsherpa-onnx";
else #if OS == .MACOS && CPU == .ARM64 sherpa_lib :: #library,no_dll "lib/macos-arm64/libsherpa-onnx";
else #if OS == .MACOS && CPU == .X64 sherpa_lib :: #library,no_dll "lib/macos-x64/libsherpa-onnx";
else #if OS == .WINDOWS && CPU == .X64 sherpa_lib :: #library,no_dll "lib/windows-x64/sherpa-onnx";
else #assert(false, "sherpa-onnx: no prebuilt library for this OS and CPU");

// macOS: the C++ runtime is the system's, and onnxruntime uses Foundation. Linux needs nothing more: the C++ runtime is
// inside the archive. Windows needs nothing more either: the objects name their system libraries themselves.
#if OS == .MACOS {
    cpp_runtime :: #library,system,link_always "c++";
    foundation :: #system_library,link_always "Foundation";
    core_foundation :: #system_library,link_always "CoreFoundation";
}
