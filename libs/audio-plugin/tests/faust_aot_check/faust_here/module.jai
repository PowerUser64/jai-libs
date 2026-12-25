// Whether bindings/faust's archive is here, for ../check.jai and ../../faust_aot.jai. A module of its own, as check.jai imports faust only if it is: on the official compiler, a name that comes from
// another import isn't known in a file until each `#if` there with such an import is decided, so one that asks file_exists waits for itself (round 11; bindings/opus/tests/ffmpeg_here has the same).
#import "Basic";
#import "File_Utilities";

#if OS == .WINDOWS FAUST_ARCHIVE :: "faust.lib"; else FAUST_ARCHIVE :: "libfaust.a";
#if OS == .LINUX && CPU == .X64        FAUST_PLATFORM :: "linux-x64";
else #if OS == .LINUX                  FAUST_PLATFORM :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 FAUST_PLATFORM :: "macos-arm64";
else #if OS == .MACOS                  FAUST_PLATFORM :: "macos-x64";
else                                   FAUST_PLATFORM :: "windows-x64";
HAS_FAUST :: #run file_exists(tprint("%../../../../../bindings/faust/lib/%/%", #filepath, FAUST_PLATFORM, FAUST_ARCHIVE));
