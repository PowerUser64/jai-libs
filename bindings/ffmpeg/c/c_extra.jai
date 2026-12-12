// Hand-written declarations that tools/generate.jai can't produce. Loaded by the generated module.jai.

// The C type the headers use for signed strides. The generator names it and doesn't declare it, and all five targets
// are 64-bit.
ptrdiff_t :: s64;

// The generator drops va_list functions. A C va_list parameter reaches the callee in one pointer-sized register on all
// five platforms: as an array that decays (x86-64 SysV), as `char *` (Windows x64, macOS arm64), or as a pointer to
// a caller-made copy because the struct is over 16 bytes (AAPCS64 on Linux). So it can be passed through as `*void`
// as long as Jai code never looks inside.
av_log_format_line2 :: (ptr: *void, level: s32, fmt: *u8, vl: *void, line: *u8, line_size: s32, print_prefix: *s32) -> s32 #c_call #foreign ffmpeg_lib;

Av_Log_Callback :: #type (avcl: *void, level: s32, fmt: *u8, vl: *void) #c_call;
av_log_default_callback :: (avcl: *void, level: s32, fmt: *u8, vl: *void) #c_call #foreign ffmpeg_lib;

// ---- Function-like C macros, and static inline functions with no symbol in the archive -------------------------------

AV_TIME_BASE_Q :: AVRational.{ num = 1, den = 1000000 };

// Native-endian pixel formats. All supported targets are little-endian. Spot checks are in tests/basics.jai.
AV_PIX_FMT_RGB32 :: AVPixelFormat.BGRA;
AV_PIX_FMT_RGB32_1 :: AVPixelFormat.ABGR;
AV_PIX_FMT_BGR32 :: AVPixelFormat.RGBA;
AV_PIX_FMT_BGR32_1 :: AVPixelFormat.ARGB;
AV_PIX_FMT_GRAY16 :: AVPixelFormat.GRAY16LE;
AV_PIX_FMT_RGB48 :: AVPixelFormat.RGB48LE;
AV_PIX_FMT_RGB565 :: AVPixelFormat.RGB565LE;
AV_PIX_FMT_YUV420P10 :: AVPixelFormat.YUV420P10LE;
AV_PIX_FMT_YUV422P10 :: AVPixelFormat.YUV422P10LE;
AV_PIX_FMT_YUV444P10 :: AVPixelFormat.YUV444P10LE;

MKTAG :: (a: u8, b: u8, c: u8, d: u8) -> u32 {
    return (cast(u32) a) | ((cast(u32) b) << 8) | ((cast(u32) c) << 16) | ((cast(u32) d) << 24);
}

FFERRTAG :: (a: u8, b: u8, c: u8, d: u8) -> s32 {
    return -cast,no_check(s32) MKTAG(a, b, c, d);
}

// A negative FFmpeg error code from a positive POSIX errno. errno values differ by OS, so prefer the AVERROR_E* constants.
AVERROR :: inline (errno: s32) -> s32 {
    return -errno;
}

AVUNERROR :: inline (code: s32) -> s32 {
    return -code;
}

AVERROR_BSF_NOT_FOUND :: #run FFERRTAG(0xF8, #char "B", #char "S", #char "F");
AVERROR_BUG :: #run FFERRTAG(#char "B", #char "U", #char "G", #char "!");
AVERROR_BUFFER_TOO_SMALL :: #run FFERRTAG(#char "B", #char "U", #char "F", #char "S");
AVERROR_DECODER_NOT_FOUND :: #run FFERRTAG(0xF8, #char "D", #char "E", #char "C");
AVERROR_DEMUXER_NOT_FOUND :: #run FFERRTAG(0xF8, #char "D", #char "E", #char "M");
AVERROR_ENCODER_NOT_FOUND :: #run FFERRTAG(0xF8, #char "E", #char "N", #char "C");
AVERROR_EOF :: #run FFERRTAG(#char "E", #char "O", #char "F", #char " ");
AVERROR_EXIT :: #run FFERRTAG(#char "E", #char "X", #char "I", #char "T");
AVERROR_EXTERNAL :: #run FFERRTAG(#char "E", #char "X", #char "T", #char " ");
AVERROR_FILTER_NOT_FOUND :: #run FFERRTAG(0xF8, #char "F", #char "I", #char "L");
AVERROR_INVALIDDATA :: #run FFERRTAG(#char "I", #char "N", #char "D", #char "A");
AVERROR_MUXER_NOT_FOUND :: #run FFERRTAG(0xF8, #char "M", #char "U", #char "X");
AVERROR_OPTION_NOT_FOUND :: #run FFERRTAG(0xF8, #char "O", #char "P", #char "T");
AVERROR_PATCHWELCOME :: #run FFERRTAG(#char "P", #char "A", #char "W", #char "E");
AVERROR_PROTOCOL_NOT_FOUND :: #run FFERRTAG(0xF8, #char "P", #char "R", #char "O");
AVERROR_STREAM_NOT_FOUND :: #run FFERRTAG(0xF8, #char "S", #char "T", #char "R");
AVERROR_UNKNOWN :: #run FFERRTAG(#char "U", #char "N", #char "K", #char "N");

// errno as FFmpeg sees it, for the values its API returns. These vary by OS: EAGAIN is 11 on Linux and Windows and 35 on macOS.
AVERROR_EINVAL :: -22;
AVERROR_ENOMEM :: -12;
AVERROR_ENOENT :: -2;
AVERROR_EIO :: -5;
AVERROR_EPIPE :: -32;
AVERROR_ERANGE :: -34;

#if OS == .MACOS {
    AVERROR_EAGAIN :: -35;
    AVERROR_ENOSYS :: -78;
} else #if OS == .WINDOWS {
    AVERROR_EAGAIN :: -11;
    AVERROR_ENOSYS :: -40;
} else {
    AVERROR_EAGAIN :: -11;
    AVERROR_ENOSYS :: -38;
}

// These are static inline in FFmpeg's headers, so the archive has no symbols for them.
av_make_q :: inline (num: s32, den: s32) -> AVRational {
    return .{ num = num, den = den };
}

av_q2d :: inline (a: AVRational) -> float64 {
    return (cast(float64) a.num) / (cast(float64) a.den);
}

av_inv_q :: inline (a: AVRational) -> AVRational {
    return .{ num = a.den, den = a.num };
}

av_cmp_q :: (a: AVRational, b: AVRational) -> s32 {
    t := (cast(s64) a.num) * b.den - (cast(s64) b.num) * a.den;
    if t return ifx t < 0 then cast(s32) -1 else cast(s32) 1;
    if a.den && b.den return 0;
    if a.num && b.num return (a.num >> 31) - (b.num >> 31);
    return S32_MIN;
}

// The text for an error code, in temporary storage.
av_err2str :: (code: s32) -> string {
    buffer := cast(*u8) talloc(AV_ERROR_MAX_STRING_SIZE);
    av_strerror(code, buffer, cast(u64) AV_ERROR_MAX_STRING_SIZE);
    return to_string(buffer);
}

#scope_file
#import "Basic";
#import "Math";
