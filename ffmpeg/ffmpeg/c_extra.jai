// Hand-written declarations that tools/generate.jai can't produce. Loaded by the generated c.jai.
//
// The generator drops va_list functions. A C va_list parameter reaches the callee in one pointer-sized register on all
// five platforms: as an array that decays (x86-64 SysV), as `char *` (Windows x64, macOS arm64), or as a pointer to
// a caller-made copy because the struct is over 16 bytes (AAPCS64 on Linux). So it can be passed through as `*void`
// as long as Jai code never looks inside.
av_log_format_line2 :: (ptr: *void, level: s32, fmt: *u8, vl: *void, line: *u8, line_size: s32, print_prefix: *s32) -> s32 #c_call #foreign ffmpeg_lib;

Av_Log_Callback :: #type (avcl: *void, level: s32, fmt: *u8, vl: *void) #c_call;
av_log_default_callback :: (avcl: *void, level: s32, fmt: *u8, vl: *void) #c_call #foreign ffmpeg_lib;
