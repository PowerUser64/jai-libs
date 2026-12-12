// Whether FFmpeg's archive is here, for with_ffmpeg.jai. A module of its own, as that file imports ffmpeg plainly if it is: on the official compiler, a name that
// comes from another import isn't known in a file until each `#if` there with such an import is decided, so one that asks file_exists waits for itself (round 11).
#import "Basic";
#import "File_Utilities";

#if OS == .WINDOWS FFMPEG_ARCHIVE :: "ffmpeg.lib"; else FFMPEG_ARCHIVE :: "libffmpeg.a";
#if OS == .LINUX && CPU == .X64        FFMPEG_PLATFORM :: "linux-x64";
else #if OS == .LINUX                  FFMPEG_PLATFORM :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 FFMPEG_PLATFORM :: "macos-arm64";
else #if OS == .MACOS                  FFMPEG_PLATFORM :: "macos-x64";
else                                   FFMPEG_PLATFORM :: "windows-x64";
HAS_FFMPEG :: #run file_exists(tprint("%../../../ffmpeg/lib/%/%", #filepath, FFMPEG_PLATFORM, FFMPEG_ARCHIVE));
