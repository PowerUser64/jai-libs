; ModuleID = '-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0, v2.95.5'
source_filename = "-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0, v2.95.5"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@"{\22name\22: \22reverb\22,\22filename\22: \22reverb\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22reverbs.lib\22,\22delays.lib\22,\22maths.lib\22,\22platform.lib\22,\22signals.lib\22,\22filters.lib\22,\22basics.lib\22,\22routes.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 2048532,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 65548,\22meta\22: [ { \22basics.lib/name\22: \22Faust Basic Element Library\22 },{ \22basics.lib/version\22: \221.23.10\22 },{ \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22delays.lib/name\22: \22Faust Delay Library\22 },{ \22delays.lib/version\22: \221.3.4\22 },{ \22filename\22: \22reverb\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/allpass_comb:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/allpass_comb:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/allpass_comb:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22reverb\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 },{ \22reverbs.lib/name\22: \22Faust Reverb Library\22 },{ \22reverbs.lib/version\22: \221.6.2\22 },{ \22routes.lib/hadamard:author\22: \22Remy Muller, revised by Romain Michon\22 },{ \22routes.lib/name\22: \22Faust Signal Routing Library\22 },{ \22routes.lib/version\22: \221.4.1\22 },{ \22signals.lib/name\22: \22Faust Routing Library\22 },{ \22signals.lib/version\22: \221.8.3\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22reverb\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22Pre-delay\22,\22varname\22: \22fHslider5\22,\22shortname\22: \22Pre_delay\22,\22address\22: \22/reverb/Pre-delay\22,\22index\22: 65616,\22meta\22: [{ \220\22: \22\22 },{ \22unit\22: \22ms\22 }],\22init\22: 40,\22min\22: 20,\22max\22: 100,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low crossover\22,\22varname\22: \22fHslider2\22,\22shortname\22: \22Low_crossover\22,\22address\22: \22/reverb/Low_crossover\22,\22index\22: 65560,\22meta\22: [{ \221\22: \22\22 },{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 200,\22min\22: 50,\22max\22: 1000,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low decay\22,\22varname\22: \22fHslider4\22,\22shortname\22: \22Low_decay\22,\22address\22: \22/reverb/Low_decay\22,\22index\22: 65592,\22meta\22: [{ \222\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 3,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22Mid decay\22,\22varname\22: \22fHslider1\22,\22shortname\22: \22Mid_decay\22,\22address\22: \22/reverb/Mid_decay\22,\22index\22: 65544,\22meta\22: [{ \223\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 2,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22HF damping\22,\22varname\22: \22fHslider3\22,\22shortname\22: \22HF_damping\22,\22address\22: \22/reverb/HF_damping\22,\22index\22: 65580,\22meta\22: [{ \224\22: \22\22 },{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 6000,\22min\22: 1500,\22max\22: 23520,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Mix\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22Mix\22,\22address\22: \22/reverb/Mix\22,\22index\22: 0,\22meta\22: [{ \225\22: \22\22 },{ \22unit\22: \22%\22 }],\22init\22: 25,\22min\22: 0,\22max\22: 100,\22step\22: 1}]}]}" = internal constant [3902 x i8] c"{\22name\22: \22reverb\22,\22filename\22: \22reverb\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22reverbs.lib\22,\22delays.lib\22,\22maths.lib\22,\22platform.lib\22,\22signals.lib\22,\22filters.lib\22,\22basics.lib\22,\22routes.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 2048532,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 65548,\22meta\22: [ { \22basics.lib/name\22: \22Faust Basic Element Library\22 },{ \22basics.lib/version\22: \221.23.10\22 },{ \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22delays.lib/name\22: \22Faust Delay Library\22 },{ \22delays.lib/version\22: \221.3.4\22 },{ \22filename\22: \22reverb\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/allpass_comb:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/allpass_comb:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/allpass_comb:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22reverb\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 },{ \22reverbs.lib/name\22: \22Faust Reverb Library\22 },{ \22reverbs.lib/version\22: \221.6.2\22 },{ \22routes.lib/hadamard:author\22: \22Remy Muller, revised by Romain Michon\22 },{ \22routes.lib/name\22: \22Faust Signal Routing Library\22 },{ \22routes.lib/version\22: \221.4.1\22 },{ \22signals.lib/name\22: \22Faust Routing Library\22 },{ \22signals.lib/version\22: \221.8.3\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22reverb\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22Pre-delay\22,\22varname\22: \22fHslider5\22,\22shortname\22: \22Pre_delay\22,\22address\22: \22/reverb/Pre-delay\22,\22index\22: 65616,\22meta\22: [{ \220\22: \22\22 },{ \22unit\22: \22ms\22 }],\22init\22: 40,\22min\22: 20,\22max\22: 100,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low crossover\22,\22varname\22: \22fHslider2\22,\22shortname\22: \22Low_crossover\22,\22address\22: \22/reverb/Low_crossover\22,\22index\22: 65560,\22meta\22: [{ \221\22: \22\22 },{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 200,\22min\22: 50,\22max\22: 1000,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low decay\22,\22varname\22: \22fHslider4\22,\22shortname\22: \22Low_decay\22,\22address\22: \22/reverb/Low_decay\22,\22index\22: 65592,\22meta\22: [{ \222\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 3,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22Mid decay\22,\22varname\22: \22fHslider1\22,\22shortname\22: \22Mid_decay\22,\22address\22: \22/reverb/Mid_decay\22,\22index\22: 65544,\22meta\22: [{ \223\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 2,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22HF damping\22,\22varname\22: \22fHslider3\22,\22shortname\22: \22HF_damping\22,\22address\22: \22/reverb/HF_damping\22,\22index\22: 65580,\22meta\22: [{ \224\22: \22\22 },{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 6000,\22min\22: 1500,\22max\22: 23520,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Mix\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22Mix\22,\22address\22: \22/reverb/Mix\22,\22index\22: 0,\22meta\22: [{ \225\22: \22\22 },{ \22unit\22: \22%\22 }],\22init\22: 25,\22min\22: 0,\22max\22: 100,\22step\22: 1}]}]}\00"

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare float @sqrtf(float) local_unnamed_addr #0

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare float @tanf(float) local_unnamed_addr #0

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare float @floorf(float) local_unnamed_addr #0

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare float @expf(float) local_unnamed_addr #0

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare float @cosf(float) local_unnamed_addr #0

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define void @classInitreverb(i32 %sample_rate) local_unnamed_addr #1 {
entry_block:
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write)
define void @instanceClearreverb(ptr noalias nofree writeonly captures(none) initializes((4, 65544), (65564, 65572), (65596, 65612), (65620, 196692), (196700, 213084), (213088, 213104), (213112, 540808), (540816, 573584), (573588, 573604), (573612, 704700), (704708, 737476), (737480, 737496), (737504, 868592), (868600, 884984), (884988, 885004), (885012, 1147172), (1147180, 1179948), (1179952, 1179968), (1179976, 1442136), (1442144, 1474912), (1474916, 1474932), (1474940, 1737100), (1737108, 1769876), (1769880, 1769896), (1769904, 2032064), (2032072, 2048456), (2048460, 2048532)) %dsp) local_unnamed_addr #2 {
entry_block:
  %0 = getelementptr inbounds nuw i8, ptr %dsp, i64 4
  %1 = getelementptr inbounds nuw i8, ptr %dsp, i64 65564
  store i64 0, ptr %1, align 4
  %2 = getelementptr inbounds nuw i8, ptr %dsp, i64 65596
  %3 = getelementptr inbounds nuw i8, ptr %dsp, i64 65620
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(131072) %3, i8 0, i64 131072, i1 false)
  %4 = getelementptr inbounds nuw i8, ptr %dsp, i64 196700
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16384) %4, i8 0, i64 16384, i1 false)
  %5 = getelementptr inbounds nuw i8, ptr %dsp, i64 213088
  %6 = getelementptr inbounds nuw i8, ptr %dsp, i64 213112
  %7 = getelementptr inbounds nuw i8, ptr %dsp, i64 540816
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(32768) %7, i8 0, i64 32768, i1 false)
  %8 = getelementptr inbounds nuw i8, ptr %dsp, i64 573588
  %9 = getelementptr inbounds nuw i8, ptr %dsp, i64 573612
  %10 = getelementptr inbounds nuw i8, ptr %dsp, i64 704708
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(32768) %10, i8 0, i64 32768, i1 false)
  %11 = getelementptr inbounds nuw i8, ptr %dsp, i64 737480
  %12 = getelementptr inbounds nuw i8, ptr %dsp, i64 737504
  %13 = getelementptr inbounds nuw i8, ptr %dsp, i64 868600
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16384) %13, i8 0, i64 16384, i1 false)
  %14 = getelementptr inbounds nuw i8, ptr %dsp, i64 884988
  %15 = getelementptr inbounds nuw i8, ptr %dsp, i64 885012
  %16 = getelementptr inbounds nuw i8, ptr %dsp, i64 1147180
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(32768) %16, i8 0, i64 32768, i1 false)
  %17 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179952
  %18 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179976
  %19 = getelementptr inbounds nuw i8, ptr %dsp, i64 1442144
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(32768) %19, i8 0, i64 32768, i1 false)
  %20 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474916
  %21 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474940
  %22 = getelementptr inbounds nuw i8, ptr %dsp, i64 1737108
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(32768) %22, i8 0, i64 32768, i1 false)
  %23 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769880
  %24 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769904
  %25 = getelementptr inbounds nuw i8, ptr %dsp, i64 2032072
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16384) %25, i8 0, i64 16384, i1 false)
  %26 = getelementptr inbounds nuw i8, ptr %dsp, i64 2048460
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(65540) %0, i8 0, i64 65540, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %2, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %5, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(327696) %6, i8 0, i64 327696, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %8, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(131088) %9, i8 0, i64 131088, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %11, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(131088) %12, i8 0, i64 131088, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %14, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(262160) %15, i8 0, i64 262160, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %17, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(262160) %18, i8 0, i64 262160, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %20, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(262160) %21, i8 0, i64 262160, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %23, i8 0, i64 16, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(262160) %24, i8 0, i64 262160, i1 false)
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(72) %26, i8 0, i64 72, i1 false)
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write)
define void @instanceConstantsreverb(ptr noalias nofree writeonly captures(none) initializes((65548, 65560), (65572, 65580), (65584, 65592), (65612, 65616), (196692, 196700), (213084, 213088), (213104, 213112), (540808, 540816), (573584, 573588), (573604, 573612), (704700, 704708), (737476, 737480), (737496, 737504), (868592, 868600), (884984, 884988), (885004, 885012), (1147172, 1147180), (1179948, 1179952), (1179968, 1179976), (1442136, 1442144), (1474912, 1474916), (1474932, 1474940), (1737100, 1737108), (1769876, 1769880), (1769896, 1769904), (2032064, 2032072), (2048456, 2048460)) %dsp, i32 %sample_rate) local_unnamed_addr #2 {
entry_block:
  %0 = getelementptr inbounds nuw i8, ptr %dsp, i64 65548
  store i32 %sample_rate, ptr %0, align 4
  %1 = getelementptr inbounds nuw i8, ptr %dsp, i64 65552
  %2 = sitofp reassoc nnan ninf nsz arcp contract i32 %sample_rate to float
  %3 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %2, float 5.000000e+01)
  %4 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %3, float 1.920000e+05)
  store float %4, ptr %1, align 4
  %5 = getelementptr inbounds nuw i8, ptr %dsp, i64 65556
  %6 = fdiv reassoc nnan ninf nsz arcp contract float f0x40490FDB, %4
  store float %6, ptr %5, align 4
  %7 = getelementptr inbounds nuw i8, ptr %dsp, i64 65572
  %8 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.531290e-01
  %9 = fadd reassoc nnan ninf nsz arcp contract float %8, 5.000000e-01
  %10 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %9) #6
  store float %10, ptr %7, align 4
  %11 = getelementptr inbounds nuw i8, ptr %dsp, i64 65576
  %12 = fmul reassoc nnan ninf nsz arcp contract float %10, f0x40DD0C55
  %13 = fdiv reassoc nnan ninf nsz arcp contract float %12, %4
  store float %13, ptr %11, align 4
  %14 = getelementptr inbounds nuw i8, ptr %dsp, i64 65584
  %15 = fmul reassoc nnan ninf nsz arcp contract float %4, 4.900000e-01
  store float %15, ptr %14, align 4
  %16 = getelementptr inbounds nuw i8, ptr %dsp, i64 65588
  %17 = fdiv reassoc nnan ninf nsz arcp contract float f0x40C90FDB, %4
  store float %17, ptr %16, align 4
  %18 = getelementptr inbounds nuw i8, ptr %dsp, i64 65612
  %19 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.000000e-03
  store float %19, ptr %18, align 4
  %20 = getelementptr inbounds nuw i8, ptr %dsp, i64 196692
  %21 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.034600e-02
  %22 = fadd reassoc nnan ninf nsz arcp contract float %21, 5.000000e-01
  %23 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %22) #6
  store float %23, ptr %20, align 4
  %24 = getelementptr inbounds nuw i8, ptr %dsp, i64 196696
  %25 = fadd reassoc nnan ninf nsz arcp contract float %10, -1.000000e+00
  %26 = fsub reassoc nnan ninf nsz arcp contract float %25, %23
  %27 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %26, float 0.000000e+00)
  %28 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %27, float 3.276800e+04)
  %29 = fptosi float %28 to i32
  store i32 %29, ptr %24, align 4
  %30 = getelementptr inbounds nuw i8, ptr %dsp, i64 213084
  %31 = fadd reassoc nnan ninf nsz arcp contract float %23, -1.000000e+00
  %32 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %31, float 0.000000e+00)
  %33 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %32, float 4.096000e+03)
  %34 = fptosi float %33 to i32
  store i32 %34, ptr %30, align 4
  %35 = getelementptr inbounds nuw i8, ptr %dsp, i64 213104
  %36 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.747130e-01
  %37 = fadd reassoc nnan ninf nsz arcp contract float %36, 5.000000e-01
  %38 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %37) #6
  store float %38, ptr %35, align 4
  %39 = getelementptr inbounds nuw i8, ptr %dsp, i64 213108
  %40 = fmul reassoc nnan ninf nsz arcp contract float %38, f0x40DD0C55
  %41 = fdiv reassoc nnan ninf nsz arcp contract float %40, %4
  store float %41, ptr %39, align 4
  %42 = getelementptr inbounds nuw i8, ptr %dsp, i64 540808
  %43 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.290400e-02
  %44 = fadd reassoc nnan ninf nsz arcp contract float %43, 5.000000e-01
  %45 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %44) #6
  store float %45, ptr %42, align 4
  %46 = getelementptr inbounds nuw i8, ptr %dsp, i64 540812
  %47 = fadd reassoc nnan ninf nsz arcp contract float %38, -1.000000e+00
  %48 = fsub reassoc nnan ninf nsz arcp contract float %47, %45
  %49 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %48, float 0.000000e+00)
  %50 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %49, float 3.276800e+04)
  %51 = fptosi float %50 to i32
  store i32 %51, ptr %46, align 4
  %52 = getelementptr inbounds nuw i8, ptr %dsp, i64 573584
  %53 = fadd reassoc nnan ninf nsz arcp contract float %45, -1.000000e+00
  %54 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %53, float 0.000000e+00)
  %55 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %54, float 8.192000e+03)
  %56 = fptosi float %55 to i32
  store i32 %56, ptr %52, align 4
  %57 = getelementptr inbounds nuw i8, ptr %dsp, i64 573604
  %58 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.278370e-01
  %59 = fadd reassoc nnan ninf nsz arcp contract float %58, 5.000000e-01
  %60 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %59) #6
  store float %60, ptr %57, align 4
  %61 = getelementptr inbounds nuw i8, ptr %dsp, i64 573608
  %62 = fmul reassoc nnan ninf nsz arcp contract float %60, f0x40DD0C55
  %63 = fdiv reassoc nnan ninf nsz arcp contract float %62, %4
  store float %63, ptr %61, align 4
  %64 = getelementptr inbounds nuw i8, ptr %dsp, i64 704700
  %65 = fmul reassoc nnan ninf nsz arcp contract float %4, 3.160400e-02
  %66 = fadd reassoc nnan ninf nsz arcp contract float %65, 5.000000e-01
  %67 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %66) #6
  store float %67, ptr %64, align 4
  %68 = getelementptr inbounds nuw i8, ptr %dsp, i64 704704
  %69 = fadd reassoc nnan ninf nsz arcp contract float %60, -1.000000e+00
  %70 = fsub reassoc nnan ninf nsz arcp contract float %69, %67
  %71 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %70, float 0.000000e+00)
  %72 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %71, float 3.276800e+04)
  %73 = fptosi float %72 to i32
  store i32 %73, ptr %68, align 4
  %74 = getelementptr inbounds nuw i8, ptr %dsp, i64 737476
  %75 = fadd reassoc nnan ninf nsz arcp contract float %67, -1.000000e+00
  %76 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %75, float 0.000000e+00)
  %77 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %76, float 8.192000e+03)
  %78 = fptosi float %77 to i32
  store i32 %78, ptr %74, align 4
  %79 = getelementptr inbounds nuw i8, ptr %dsp, i64 737496
  %80 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.250000e-01
  %81 = fadd reassoc nnan ninf nsz arcp contract float %80, 5.000000e-01
  %82 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %81) #6
  store float %82, ptr %79, align 4
  %83 = getelementptr inbounds nuw i8, ptr %dsp, i64 737500
  %84 = fmul reassoc nnan ninf nsz arcp contract float %82, f0x40DD0C55
  %85 = fdiv reassoc nnan ninf nsz arcp contract float %84, %4
  store float %85, ptr %83, align 4
  %86 = getelementptr inbounds nuw i8, ptr %dsp, i64 868592
  %87 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.345800e-02
  %88 = fadd reassoc nnan ninf nsz arcp contract float %87, 5.000000e-01
  %89 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %88) #6
  store float %89, ptr %86, align 4
  %90 = getelementptr inbounds nuw i8, ptr %dsp, i64 868596
  %91 = fadd reassoc nnan ninf nsz arcp contract float %82, -1.000000e+00
  %92 = fsub reassoc nnan ninf nsz arcp contract float %91, %89
  %93 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %92, float 0.000000e+00)
  %94 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %93, float 3.276800e+04)
  %95 = fptosi float %94 to i32
  store i32 %95, ptr %90, align 4
  %96 = getelementptr inbounds nuw i8, ptr %dsp, i64 884984
  %97 = fadd reassoc nnan ninf nsz arcp contract float %89, -1.000000e+00
  %98 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %97, float 0.000000e+00)
  %99 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %98, float 4.096000e+03)
  %100 = fptosi float %99 to i32
  store i32 %100, ptr %96, align 4
  %101 = getelementptr inbounds nuw i8, ptr %dsp, i64 885004
  %102 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.103890e-01
  %103 = fadd reassoc nnan ninf nsz arcp contract float %102, 5.000000e-01
  %104 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %103) #6
  store float %104, ptr %101, align 4
  %105 = getelementptr inbounds nuw i8, ptr %dsp, i64 885008
  %106 = fmul reassoc nnan ninf nsz arcp contract float %104, f0x40DD0C55
  %107 = fdiv reassoc nnan ninf nsz arcp contract float %106, %4
  store float %107, ptr %105, align 4
  %108 = getelementptr inbounds nuw i8, ptr %dsp, i64 1147172
  %109 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.442100e-02
  %110 = fadd reassoc nnan ninf nsz arcp contract float %109, 5.000000e-01
  %111 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %110) #6
  store float %111, ptr %108, align 4
  %112 = getelementptr inbounds nuw i8, ptr %dsp, i64 1147176
  %113 = fadd reassoc nnan ninf nsz arcp contract float %104, -1.000000e+00
  %114 = fsub reassoc nnan ninf nsz arcp contract float %113, %111
  %115 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %114, float 0.000000e+00)
  %116 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %115, float 6.553600e+04)
  %117 = fptosi float %116 to i32
  store i32 %117, ptr %112, align 4
  %118 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179948
  %119 = fadd reassoc nnan ninf nsz arcp contract float %111, -1.000000e+00
  %120 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %119, float 0.000000e+00)
  %121 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %120, float 8.192000e+03)
  %122 = fptosi float %121 to i32
  store i32 %122, ptr %118, align 4
  %123 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179968
  %124 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.923030e-01
  %125 = fadd reassoc nnan ninf nsz arcp contract float %124, 5.000000e-01
  %126 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %125) #6
  store float %126, ptr %123, align 4
  %127 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179972
  %128 = fmul reassoc nnan ninf nsz arcp contract float %126, f0x40DD0C55
  %129 = fdiv reassoc nnan ninf nsz arcp contract float %128, %4
  store float %129, ptr %127, align 4
  %130 = getelementptr inbounds nuw i8, ptr %dsp, i64 1442136
  %131 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.929100e-02
  %132 = fadd reassoc nnan ninf nsz arcp contract float %131, 5.000000e-01
  %133 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %132) #6
  store float %133, ptr %130, align 4
  %134 = getelementptr inbounds nuw i8, ptr %dsp, i64 1442140
  %135 = fadd reassoc nnan ninf nsz arcp contract float %126, -1.000000e+00
  %136 = fsub reassoc nnan ninf nsz arcp contract float %135, %133
  %137 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %136, float 0.000000e+00)
  %138 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %137, float 3.276800e+04)
  %139 = fptosi float %138 to i32
  store i32 %139, ptr %134, align 4
  %140 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474912
  %141 = fadd reassoc nnan ninf nsz arcp contract float %133, -1.000000e+00
  %142 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %141, float 0.000000e+00)
  %143 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %142, float 8.192000e+03)
  %144 = fptosi float %143 to i32
  store i32 %144, ptr %140, align 4
  %145 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474932
  %146 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.568910e-01
  %147 = fadd reassoc nnan ninf nsz arcp contract float %146, 5.000000e-01
  %148 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %147) #6
  store float %148, ptr %145, align 4
  %149 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474936
  %150 = fmul reassoc nnan ninf nsz arcp contract float %148, f0x40DD0C55
  %151 = fdiv reassoc nnan ninf nsz arcp contract float %150, %4
  store float %151, ptr %149, align 4
  %152 = getelementptr inbounds nuw i8, ptr %dsp, i64 1737100
  %153 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.733300e-02
  %154 = fadd reassoc nnan ninf nsz arcp contract float %153, 5.000000e-01
  %155 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %154) #6
  store float %155, ptr %152, align 4
  %156 = getelementptr inbounds nuw i8, ptr %dsp, i64 1737104
  %157 = fadd reassoc nnan ninf nsz arcp contract float %148, -1.000000e+00
  %158 = fsub reassoc nnan ninf nsz arcp contract float %157, %155
  %159 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %158, float 0.000000e+00)
  %160 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %159, float 6.553600e+04)
  %161 = fptosi float %160 to i32
  store i32 %161, ptr %156, align 4
  %162 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769876
  %163 = fadd reassoc nnan ninf nsz arcp contract float %155, -1.000000e+00
  %164 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %163, float 0.000000e+00)
  %165 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %164, float 8.192000e+03)
  %166 = fptosi float %165 to i32
  store i32 %166, ptr %162, align 4
  %167 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769896
  %168 = fmul reassoc nnan ninf nsz arcp contract float %4, 2.199910e-01
  %169 = fadd reassoc nnan ninf nsz arcp contract float %168, 5.000000e-01
  %170 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %169) #6
  store float %170, ptr %167, align 4
  %171 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769900
  %172 = fmul reassoc nnan ninf nsz arcp contract float %170, f0x40DD0C55
  %173 = fdiv reassoc nnan ninf nsz arcp contract float %172, %4
  store float %173, ptr %171, align 4
  %174 = getelementptr inbounds nuw i8, ptr %dsp, i64 2032064
  %175 = fmul reassoc nnan ninf nsz arcp contract float %4, 1.912300e-02
  %176 = fadd reassoc nnan ninf nsz arcp contract float %175, 5.000000e-01
  %177 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %176) #6
  store float %177, ptr %174, align 4
  %178 = getelementptr inbounds nuw i8, ptr %dsp, i64 2032068
  %179 = fadd reassoc nnan ninf nsz arcp contract float %170, -1.000000e+00
  %180 = fsub reassoc nnan ninf nsz arcp contract float %179, %177
  %181 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %180, float 0.000000e+00)
  %182 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %181, float 6.553600e+04)
  %183 = fptosi float %182 to i32
  store i32 %183, ptr %178, align 4
  %184 = getelementptr inbounds nuw i8, ptr %dsp, i64 2048456
  %185 = fadd reassoc nnan ninf nsz arcp contract float %177, -1.000000e+00
  %186 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %185, float 0.000000e+00)
  %187 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %186, float 4.096000e+03)
  %188 = fptosi float %187 to i32
  store i32 %188, ptr %184, align 4
  ret void
}

; Function Attrs: mustprogress nocallback nocreateundeforpoison nofree nosync nounwind speculatable willreturn memory(none)
declare float @llvm.maxnum.f32(float, float) #3

; Function Attrs: mustprogress nocallback nocreateundeforpoison nofree nosync nounwind speculatable willreturn memory(none)
declare float @llvm.minnum.f32(float, float) #3

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define void @allocatereverb(ptr noalias nofree readnone captures(none) %dsp) local_unnamed_addr #1 {
entry_block:
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define void @destroyreverb(ptr noalias nofree readnone captures(none) %dsp) local_unnamed_addr #1 {
entry_block:
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define noundef nonnull ptr @getJSONreverb() local_unnamed_addr #1 {
return_block:
  ret ptr @"{\22name\22: \22reverb\22,\22filename\22: \22reverb\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22reverbs.lib\22,\22delays.lib\22,\22maths.lib\22,\22platform.lib\22,\22signals.lib\22,\22filters.lib\22,\22basics.lib\22,\22routes.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 2048532,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 65548,\22meta\22: [ { \22basics.lib/name\22: \22Faust Basic Element Library\22 },{ \22basics.lib/version\22: \221.23.10\22 },{ \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22delays.lib/name\22: \22Faust Delay Library\22 },{ \22delays.lib/version\22: \221.3.4\22 },{ \22filename\22: \22reverb\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/allpass_comb:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/allpass_comb:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/allpass_comb:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22reverb\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 },{ \22reverbs.lib/name\22: \22Faust Reverb Library\22 },{ \22reverbs.lib/version\22: \221.6.2\22 },{ \22routes.lib/hadamard:author\22: \22Remy Muller, revised by Romain Michon\22 },{ \22routes.lib/name\22: \22Faust Signal Routing Library\22 },{ \22routes.lib/version\22: \221.4.1\22 },{ \22signals.lib/name\22: \22Faust Routing Library\22 },{ \22signals.lib/version\22: \221.8.3\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22reverb\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22Pre-delay\22,\22varname\22: \22fHslider5\22,\22shortname\22: \22Pre_delay\22,\22address\22: \22/reverb/Pre-delay\22,\22index\22: 65616,\22meta\22: [{ \220\22: \22\22 },{ \22unit\22: \22ms\22 }],\22init\22: 40,\22min\22: 20,\22max\22: 100,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low crossover\22,\22varname\22: \22fHslider2\22,\22shortname\22: \22Low_crossover\22,\22address\22: \22/reverb/Low_crossover\22,\22index\22: 65560,\22meta\22: [{ \221\22: \22\22 },{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 200,\22min\22: 50,\22max\22: 1000,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low decay\22,\22varname\22: \22fHslider4\22,\22shortname\22: \22Low_decay\22,\22address\22: \22/reverb/Low_decay\22,\22index\22: 65592,\22meta\22: [{ \222\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 3,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22Mid decay\22,\22varname\22: \22fHslider1\22,\22shortname\22: \22Mid_decay\22,\22address\22: \22/reverb/Mid_decay\22,\22index\22: 65544,\22meta\22: [{ \223\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 2,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22HF damping\22,\22varname\22: \22fHslider3\22,\22shortname\22: \22HF_damping\22,\22address\22: \22/reverb/HF_damping\22,\22index\22: 65580,\22meta\22: [{ \224\22: \22\22 },{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 6000,\22min\22: 1500,\22max\22: 23520,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Mix\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22Mix\22,\22address\22: \22/reverb/Mix\22,\22index\22: 0,\22meta\22: [{ \225\22: \22\22 },{ \22unit\22: \22%\22 }],\22init\22: 25,\22min\22: 0,\22max\22: 100,\22step\22: 1}]}]}"
}

; Function Attrs: nofree norecurse nosync nounwind memory(readwrite, inaccessiblemem: none, target_mem: none)
define void @computereverb(ptr noalias nofree %dsp, i32 %count, ptr noalias nofree readonly captures(none) %inputs, ptr noalias nofree readonly captures(none) %outputs) local_unnamed_addr #4 {
entry_block:
  %0 = load ptr, ptr %inputs, align 8
  %1 = getelementptr inbounds nuw i8, ptr %inputs, i64 8
  %2 = load ptr, ptr %1, align 8
  %3 = load ptr, ptr %outputs, align 8
  %4 = getelementptr inbounds nuw i8, ptr %outputs, i64 8
  %5 = load ptr, ptr %4, align 8
  %6 = load float, ptr %dsp, align 4
  %7 = fcmp reassoc nnan ninf nsz arcp contract olt float %6, 1.000000e+02
  %8 = fmul reassoc nnan ninf nsz arcp contract float %6, f0x3C23D70A
  %9 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %8
  %select_res.0 = select i1 %7, float %9, float 0.000000e+00
  %10 = getelementptr inbounds nuw i8, ptr %dsp, i64 65544
  %11 = load float, ptr %10, align 4
  %12 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %11) #6
  %13 = fmul reassoc nnan ninf nsz arcp contract float %6, 5.250000e-03
  %14 = fdiv reassoc nnan ninf nsz arcp contract float %13, %12
  %15 = getelementptr inbounds nuw i8, ptr %dsp, i64 65556
  %16 = load float, ptr %15, align 4
  %17 = getelementptr inbounds nuw i8, ptr %dsp, i64 65560
  %18 = load float, ptr %17, align 4
  %19 = fmul reassoc nnan ninf nsz arcp contract float %18, %16
  %20 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %19, float f0x3FC8A8E9)
  %21 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %20, float 0.000000e+00)
  %22 = tail call reassoc nnan ninf nsz arcp contract float @tanf(float %21) #6
  %23 = fadd reassoc nnan ninf nsz arcp contract float %22, 1.000000e+00
  %24 = fdiv reassoc nnan ninf nsz arcp contract float %22, %23
  %25 = fmul reassoc nnan ninf nsz arcp contract float %24, 2.000000e+00
  %26 = getelementptr inbounds nuw i8, ptr %dsp, i64 65576
  %27 = load float, ptr %26, align 4
  %28 = fneg reassoc nnan ninf nsz arcp contract float %27
  %29 = fdiv reassoc nnan ninf nsz arcp contract float %28, %11
  %30 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %29) #6
  %31 = fmul reassoc nnan ninf nsz arcp contract float %30, %30
  %32 = getelementptr inbounds nuw i8, ptr %dsp, i64 65580
  %33 = load float, ptr %32, align 4
  %34 = getelementptr inbounds nuw i8, ptr %dsp, i64 65584
  %35 = load float, ptr %34, align 4
  %36 = fcmp reassoc nnan ninf nsz arcp contract ogt float %33, %35
  br i1 %36, label %select_merge_block5, label %select_else_block4

select_else_block4:                               ; preds = %entry_block
  %37 = getelementptr inbounds nuw i8, ptr %dsp, i64 65588
  %38 = load float, ptr %37, align 4
  %39 = fmul reassoc nnan ninf nsz arcp contract float %38, %33
  %40 = tail call reassoc nnan ninf nsz arcp contract float @cosf(float %39) #6
  br label %select_merge_block5

select_merge_block5:                              ; preds = %entry_block, %select_else_block4
  %select_res3.0 = phi float [ %40, %select_else_block4 ], [ -1.000000e+00, %entry_block ]
  %41 = fmul reassoc nnan ninf nsz arcp contract float %select_res3.0, %31
  %42 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %41
  %43 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %31
  %44 = fdiv reassoc nnan ninf nsz arcp contract float %42, %43
  %45 = fmul reassoc nnan ninf nsz arcp contract float %42, %42
  %46 = fmul reassoc nnan ninf nsz arcp contract float %43, %43
  %47 = fdiv reassoc nnan ninf nsz arcp contract float %45, %46
  %48 = fadd reassoc nnan ninf nsz arcp contract float %47, -1.000000e+00
  %49 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %48, float 0.000000e+00)
  %50 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %49) #6
  %51 = fsub reassoc nnan ninf nsz arcp contract float %44, %50
  %52 = getelementptr inbounds nuw i8, ptr %dsp, i64 65592
  %53 = load float, ptr %52, align 4
  %54 = fdiv reassoc nnan ninf nsz arcp contract float %28, %53
  %55 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %54) #6
  %56 = fdiv reassoc nnan ninf nsz arcp contract float %55, %30
  %57 = fadd reassoc nnan ninf nsz arcp contract float %56, -1.000000e+00
  %58 = getelementptr inbounds nuw i8, ptr %dsp, i64 65612
  %59 = load float, ptr %58, align 4
  %60 = getelementptr inbounds nuw i8, ptr %dsp, i64 65616
  %61 = load float, ptr %60, align 4
  %62 = fadd reassoc nnan ninf nsz arcp contract float %61, -2.000000e+01
  %63 = fmul reassoc nnan ninf nsz arcp contract float %62, %59
  %64 = fadd reassoc nnan ninf nsz arcp contract float %63, 5.000000e-01
  %65 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %64) #6
  %66 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %65, float 0.000000e+00)
  %67 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %66, float 3.276800e+04)
  %68 = fptosi float %67 to i32
  %69 = getelementptr inbounds nuw i8, ptr %dsp, i64 213108
  %70 = load float, ptr %69, align 4
  %71 = fneg reassoc nnan ninf nsz arcp contract float %70
  %72 = fdiv reassoc nnan ninf nsz arcp contract float %71, %11
  %73 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %72) #6
  %74 = fmul reassoc nnan ninf nsz arcp contract float %73, %73
  %75 = fmul reassoc nnan ninf nsz arcp contract float %74, %select_res3.0
  %76 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %75
  %77 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %74
  %78 = fdiv reassoc nnan ninf nsz arcp contract float %76, %77
  %79 = fmul reassoc nnan ninf nsz arcp contract float %76, %76
  %80 = fmul reassoc nnan ninf nsz arcp contract float %77, %77
  %81 = fdiv reassoc nnan ninf nsz arcp contract float %79, %80
  %82 = fadd reassoc nnan ninf nsz arcp contract float %81, -1.000000e+00
  %83 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %82, float 0.000000e+00)
  %84 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %83) #6
  %85 = fsub reassoc nnan ninf nsz arcp contract float %78, %84
  %86 = fdiv reassoc nnan ninf nsz arcp contract float %71, %53
  %87 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %86) #6
  %88 = fdiv reassoc nnan ninf nsz arcp contract float %87, %73
  %89 = fadd reassoc nnan ninf nsz arcp contract float %88, -1.000000e+00
  %90 = getelementptr inbounds nuw i8, ptr %dsp, i64 573608
  %91 = load float, ptr %90, align 4
  %92 = fneg reassoc nnan ninf nsz arcp contract float %91
  %93 = fdiv reassoc nnan ninf nsz arcp contract float %92, %11
  %94 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %93) #6
  %95 = fmul reassoc nnan ninf nsz arcp contract float %94, %94
  %96 = fmul reassoc nnan ninf nsz arcp contract float %95, %select_res3.0
  %97 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %96
  %98 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %95
  %99 = fdiv reassoc nnan ninf nsz arcp contract float %97, %98
  %100 = fmul reassoc nnan ninf nsz arcp contract float %97, %97
  %101 = fmul reassoc nnan ninf nsz arcp contract float %98, %98
  %102 = fdiv reassoc nnan ninf nsz arcp contract float %100, %101
  %103 = fadd reassoc nnan ninf nsz arcp contract float %102, -1.000000e+00
  %104 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %103, float 0.000000e+00)
  %105 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %104) #6
  %106 = fsub reassoc nnan ninf nsz arcp contract float %99, %105
  %107 = fdiv reassoc nnan ninf nsz arcp contract float %92, %53
  %108 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %107) #6
  %109 = fdiv reassoc nnan ninf nsz arcp contract float %108, %94
  %110 = fadd reassoc nnan ninf nsz arcp contract float %109, -1.000000e+00
  %111 = getelementptr inbounds nuw i8, ptr %dsp, i64 737500
  %112 = load float, ptr %111, align 4
  %113 = fneg reassoc nnan ninf nsz arcp contract float %112
  %114 = fdiv reassoc nnan ninf nsz arcp contract float %113, %11
  %115 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %114) #6
  %116 = fmul reassoc nnan ninf nsz arcp contract float %115, %115
  %117 = fmul reassoc nnan ninf nsz arcp contract float %116, %select_res3.0
  %118 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %117
  %119 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %116
  %120 = fdiv reassoc nnan ninf nsz arcp contract float %118, %119
  %121 = fmul reassoc nnan ninf nsz arcp contract float %118, %118
  %122 = fmul reassoc nnan ninf nsz arcp contract float %119, %119
  %123 = fdiv reassoc nnan ninf nsz arcp contract float %121, %122
  %124 = fadd reassoc nnan ninf nsz arcp contract float %123, -1.000000e+00
  %125 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %124, float 0.000000e+00)
  %126 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %125) #6
  %127 = fsub reassoc nnan ninf nsz arcp contract float %120, %126
  %128 = fdiv reassoc nnan ninf nsz arcp contract float %113, %53
  %129 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %128) #6
  %130 = fdiv reassoc nnan ninf nsz arcp contract float %129, %115
  %131 = fadd reassoc nnan ninf nsz arcp contract float %130, -1.000000e+00
  %132 = getelementptr inbounds nuw i8, ptr %dsp, i64 885008
  %133 = load float, ptr %132, align 4
  %134 = fneg reassoc nnan ninf nsz arcp contract float %133
  %135 = fdiv reassoc nnan ninf nsz arcp contract float %134, %11
  %136 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %135) #6
  %137 = fmul reassoc nnan ninf nsz arcp contract float %136, %136
  %138 = fmul reassoc nnan ninf nsz arcp contract float %137, %select_res3.0
  %139 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %138
  %140 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %137
  %141 = fdiv reassoc nnan ninf nsz arcp contract float %139, %140
  %142 = fmul reassoc nnan ninf nsz arcp contract float %139, %139
  %143 = fmul reassoc nnan ninf nsz arcp contract float %140, %140
  %144 = fdiv reassoc nnan ninf nsz arcp contract float %142, %143
  %145 = fadd reassoc nnan ninf nsz arcp contract float %144, -1.000000e+00
  %146 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %145, float 0.000000e+00)
  %147 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %146) #6
  %148 = fsub reassoc nnan ninf nsz arcp contract float %141, %147
  %149 = fdiv reassoc nnan ninf nsz arcp contract float %134, %53
  %150 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %149) #6
  %151 = fdiv reassoc nnan ninf nsz arcp contract float %150, %136
  %152 = fadd reassoc nnan ninf nsz arcp contract float %151, -1.000000e+00
  %153 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179972
  %154 = load float, ptr %153, align 4
  %155 = fneg reassoc nnan ninf nsz arcp contract float %154
  %156 = fdiv reassoc nnan ninf nsz arcp contract float %155, %11
  %157 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %156) #6
  %158 = fmul reassoc nnan ninf nsz arcp contract float %157, %157
  %159 = fmul reassoc nnan ninf nsz arcp contract float %158, %select_res3.0
  %160 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %159
  %161 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %158
  %162 = fdiv reassoc nnan ninf nsz arcp contract float %160, %161
  %163 = fmul reassoc nnan ninf nsz arcp contract float %160, %160
  %164 = fmul reassoc nnan ninf nsz arcp contract float %161, %161
  %165 = fdiv reassoc nnan ninf nsz arcp contract float %163, %164
  %166 = fadd reassoc nnan ninf nsz arcp contract float %165, -1.000000e+00
  %167 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %166, float 0.000000e+00)
  %168 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %167) #6
  %169 = fsub reassoc nnan ninf nsz arcp contract float %162, %168
  %170 = fdiv reassoc nnan ninf nsz arcp contract float %155, %53
  %171 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %170) #6
  %172 = fdiv reassoc nnan ninf nsz arcp contract float %171, %157
  %173 = fadd reassoc nnan ninf nsz arcp contract float %172, -1.000000e+00
  %174 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474936
  %175 = load float, ptr %174, align 4
  %176 = fneg reassoc nnan ninf nsz arcp contract float %175
  %177 = fdiv reassoc nnan ninf nsz arcp contract float %176, %11
  %178 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %177) #6
  %179 = fmul reassoc nnan ninf nsz arcp contract float %178, %178
  %180 = fmul reassoc nnan ninf nsz arcp contract float %179, %select_res3.0
  %181 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %180
  %182 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %179
  %183 = fdiv reassoc nnan ninf nsz arcp contract float %181, %182
  %184 = fmul reassoc nnan ninf nsz arcp contract float %181, %181
  %185 = fmul reassoc nnan ninf nsz arcp contract float %182, %182
  %186 = fdiv reassoc nnan ninf nsz arcp contract float %184, %185
  %187 = fadd reassoc nnan ninf nsz arcp contract float %186, -1.000000e+00
  %188 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %187, float 0.000000e+00)
  %189 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %188) #6
  %190 = fsub reassoc nnan ninf nsz arcp contract float %183, %189
  %191 = fdiv reassoc nnan ninf nsz arcp contract float %176, %53
  %192 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %191) #6
  %193 = fdiv reassoc nnan ninf nsz arcp contract float %192, %178
  %194 = fadd reassoc nnan ninf nsz arcp contract float %193, -1.000000e+00
  %195 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769900
  %196 = load float, ptr %195, align 4
  %197 = fneg reassoc nnan ninf nsz arcp contract float %196
  %198 = fdiv reassoc nnan ninf nsz arcp contract float %197, %11
  %199 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %198) #6
  %200 = fmul reassoc nnan ninf nsz arcp contract float %199, %199
  %201 = fmul reassoc nnan ninf nsz arcp contract float %200, %select_res3.0
  %202 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %201
  %203 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %200
  %204 = fdiv reassoc nnan ninf nsz arcp contract float %202, %203
  %205 = fmul reassoc nnan ninf nsz arcp contract float %202, %202
  %206 = fmul reassoc nnan ninf nsz arcp contract float %203, %203
  %207 = fdiv reassoc nnan ninf nsz arcp contract float %205, %206
  %208 = fadd reassoc nnan ninf nsz arcp contract float %207, -1.000000e+00
  %209 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %208, float 0.000000e+00)
  %210 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %209) #6
  %211 = fsub reassoc nnan ninf nsz arcp contract float %204, %210
  %212 = fdiv reassoc nnan ninf nsz arcp contract float %197, %53
  %213 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %212) #6
  %214 = fdiv reassoc nnan ninf nsz arcp contract float %213, %199
  %215 = fadd reassoc nnan ninf nsz arcp contract float %214, -1.000000e+00
  %216 = icmp sgt i32 %count, 0
  br i1 %216, label %code_block7.lr.ph, label %code_block8

code_block7.lr.ph:                                ; preds = %select_merge_block5
  %217 = getelementptr inbounds nuw i8, ptr %dsp, i64 4
  %218 = getelementptr inbounds nuw i8, ptr %dsp, i64 2048472
  %219 = getelementptr inbounds nuw i8, ptr %dsp, i64 65568
  %220 = getelementptr inbounds nuw i8, ptr %dsp, i64 65608
  %221 = getelementptr inbounds nuw i8, ptr %dsp, i64 65600
  %222 = getelementptr inbounds nuw i8, ptr %dsp, i64 213092
  %223 = getelementptr inbounds nuw i8, ptr %dsp, i64 2048504
  %224 = getelementptr inbounds nuw i8, ptr %dsp, i64 213100
  %225 = getelementptr inbounds nuw i8, ptr %dsp, i64 213124
  %226 = getelementptr inbounds nuw i8, ptr %dsp, i64 213116
  %227 = getelementptr inbounds nuw i8, ptr %dsp, i64 573592
  %wide.trip.count = zext nneg i32 %count to i64
  %.pre = load i32, ptr %217, align 4
  %.pre276 = load float, ptr %218, align 4
  %.pre277 = load float, ptr %219, align 4
  %.pre278 = load float, ptr %220, align 4
  %.pre279 = load float, ptr %221, align 4
  %.pre280 = load float, ptr %222, align 4
  %.pre281 = load float, ptr %223, align 4
  %.pre282 = load float, ptr %224, align 4
  %.pre283 = load float, ptr %225, align 4
  %.pre284 = load float, ptr %226, align 4
  %.pre285 = load float, ptr %227, align 4
  br label %code_block7

code_block7:                                      ; preds = %code_block7.lr.ph, %code_block7
  %228 = phi float [ %.pre285, %code_block7.lr.ph ], [ %608, %code_block7 ]
  %229 = phi float [ %.pre284, %code_block7.lr.ph ], [ %606, %code_block7 ]
  %230 = phi float [ %.pre283, %code_block7.lr.ph ], [ %607, %code_block7 ]
  %231 = phi float [ %.pre282, %code_block7.lr.ph ], [ %605, %code_block7 ]
  %232 = phi float [ %.pre281, %code_block7.lr.ph ], [ %637, %code_block7 ]
  %233 = phi float [ %.pre280, %code_block7.lr.ph ], [ %604, %code_block7 ]
  %234 = phi float [ %.pre279, %code_block7.lr.ph ], [ %602, %code_block7 ]
  %235 = phi float [ %.pre278, %code_block7.lr.ph ], [ %603, %code_block7 ]
  %236 = phi float [ %.pre277, %code_block7.lr.ph ], [ %601, %code_block7 ]
  %237 = phi float [ %.pre276, %code_block7.lr.ph ], [ %633, %code_block7 ]
  %238 = phi i32 [ %.pre, %code_block7.lr.ph ], [ %600, %code_block7 ]
  %indvars.iv = phi i64 [ 0, %code_block7.lr.ph ], [ %indvars.iv.next, %code_block7 ]
  %239 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep288 = getelementptr i8, ptr %0, i64 %239
  %240 = load float, ptr %scevgep288, align 4
  %241 = and i32 %238, 16383
  %242 = zext nneg i32 %241 to i64
  %sunkaddr = mul i64 %242, 4
  %sunkaddr289 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr
  %sunkaddr290 = getelementptr inbounds i8, ptr %sunkaddr289, i64 8
  store float %240, ptr %sunkaddr290, align 4
  %243 = fsub reassoc nnan ninf nsz arcp contract float %237, %236
  %244 = fmul reassoc nnan ninf nsz arcp contract float %243, %25
  %245 = fadd reassoc nnan ninf nsz arcp contract float %244, %236
  %sunkaddr291 = getelementptr inbounds i8, ptr %dsp, i64 65564
  store float %245, ptr %sunkaddr291, align 4
  %246 = fmul reassoc nnan ninf nsz arcp contract float %243, %24
  %247 = fadd reassoc nnan ninf nsz arcp contract float %246, %236
  %248 = fmul reassoc nnan ninf nsz arcp contract float %247, %57
  %249 = fadd reassoc nnan ninf nsz arcp contract float %248, %237
  %250 = fmul reassoc nnan ninf nsz arcp contract float %249, %30
  %sunkaddr292 = getelementptr inbounds i8, ptr %dsp, i64 65596
  store float %250, ptr %sunkaddr292, align 4
  %251 = fadd reassoc nnan ninf nsz arcp contract float %234, %235
  %252 = fsub reassoc nnan ninf nsz arcp contract float %251, %250
  %253 = fmul reassoc nnan ninf nsz arcp contract float %252, %51
  %sunkaddr293 = getelementptr inbounds i8, ptr %dsp, i64 65604
  store float %253, ptr %sunkaddr293, align 4
  %254 = sub i32 %238, %68
  %255 = and i32 %254, 16383
  %256 = zext nneg i32 %255 to i64
  %sunkaddr294 = mul i64 %256, 4
  %sunkaddr295 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr294
  %sunkaddr296 = getelementptr inbounds i8, ptr %sunkaddr295, i64 8
  %257 = load float, ptr %sunkaddr296, align 4
  %258 = fmul reassoc nnan ninf nsz arcp contract float %257, 3.000000e-01
  %259 = and i32 %238, 32767
  %260 = zext nneg i32 %259 to i64
  %261 = fadd reassoc nnan ninf nsz arcp contract float %253, %250
  %262 = fmul reassoc nnan ninf nsz arcp contract float %261, f0x3EB504F3
  %263 = fadd reassoc nnan ninf nsz arcp contract float %262, f0x1E3CE508
  %sunkaddr297 = mul i64 %260, 4
  %sunkaddr298 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr297
  %sunkaddr299 = getelementptr inbounds i8, ptr %sunkaddr298, i64 65620
  store float %263, ptr %sunkaddr299, align 4
  %264 = fmul reassoc nnan ninf nsz arcp contract float %233, 6.000000e-01
  %265 = fsub reassoc nnan ninf nsz arcp contract float %258, %264
  %sunkaddr300 = getelementptr inbounds i8, ptr %dsp, i64 196696
  %266 = load i32, ptr %sunkaddr300, align 4
  %267 = sub i32 %238, %266
  %268 = and i32 %267, 32767
  %269 = zext nneg i32 %268 to i64
  %sunkaddr301 = mul i64 %269, 4
  %sunkaddr302 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr301
  %sunkaddr303 = getelementptr inbounds i8, ptr %sunkaddr302, i64 65620
  %270 = load float, ptr %sunkaddr303, align 4
  %271 = fadd reassoc nnan ninf nsz arcp contract float %265, %270
  %272 = and i32 %238, 4095
  %273 = zext nneg i32 %272 to i64
  %sunkaddr304 = mul i64 %273, 4
  %sunkaddr305 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr304
  %sunkaddr306 = getelementptr inbounds i8, ptr %sunkaddr305, i64 196700
  store float %271, ptr %sunkaddr306, align 4
  %sunkaddr307 = getelementptr inbounds i8, ptr %dsp, i64 213084
  %274 = load i32, ptr %sunkaddr307, align 4
  %275 = sub i32 %238, %274
  %276 = and i32 %275, 4095
  %277 = zext nneg i32 %276 to i64
  %sunkaddr308 = mul i64 %277, 4
  %sunkaddr309 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr308
  %sunkaddr310 = getelementptr inbounds i8, ptr %sunkaddr309, i64 196700
  %278 = load float, ptr %sunkaddr310, align 4
  %sunkaddr311 = getelementptr inbounds i8, ptr %dsp, i64 213088
  store float %278, ptr %sunkaddr311, align 4
  %279 = fmul reassoc nnan ninf nsz arcp contract float %271, 6.000000e-01
  %280 = fsub reassoc nnan ninf nsz arcp contract float %232, %231
  %281 = fmul reassoc nnan ninf nsz arcp contract float %280, %25
  %282 = fadd reassoc nnan ninf nsz arcp contract float %281, %231
  %sunkaddr312 = getelementptr inbounds i8, ptr %dsp, i64 213096
  store float %282, ptr %sunkaddr312, align 4
  %283 = fmul reassoc nnan ninf nsz arcp contract float %280, %24
  %284 = fadd reassoc nnan ninf nsz arcp contract float %283, %231
  %285 = fmul reassoc nnan ninf nsz arcp contract float %284, %89
  %286 = fadd reassoc nnan ninf nsz arcp contract float %285, %232
  %287 = fmul reassoc nnan ninf nsz arcp contract float %286, %73
  %sunkaddr313 = getelementptr inbounds i8, ptr %dsp, i64 213112
  store float %287, ptr %sunkaddr313, align 4
  %288 = fadd reassoc nnan ninf nsz arcp contract float %229, %230
  %289 = fsub reassoc nnan ninf nsz arcp contract float %288, %287
  %290 = fmul reassoc nnan ninf nsz arcp contract float %289, %85
  %sunkaddr314 = getelementptr inbounds i8, ptr %dsp, i64 213120
  store float %290, ptr %sunkaddr314, align 4
  %291 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep287 = getelementptr i8, ptr %2, i64 %291
  %292 = load float, ptr %scevgep287, align 4
  %sunkaddr315 = mul i64 %242, 4
  %sunkaddr316 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr315
  %sunkaddr317 = getelementptr inbounds i8, ptr %sunkaddr316, i64 213128
  store float %292, ptr %sunkaddr317, align 4
  %sunkaddr318 = mul i64 %256, 4
  %sunkaddr319 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr318
  %sunkaddr320 = getelementptr inbounds i8, ptr %sunkaddr319, i64 213128
  %293 = load float, ptr %sunkaddr320, align 4
  %294 = fmul reassoc nnan ninf nsz arcp contract float %293, 3.000000e-01
  %295 = and i32 %238, 65535
  %296 = zext nneg i32 %295 to i64
  %297 = fadd reassoc nnan ninf nsz arcp contract float %290, %287
  %298 = fmul reassoc nnan ninf nsz arcp contract float %297, f0x3EB504F3
  %299 = fadd reassoc nnan ninf nsz arcp contract float %298, f0x1E3CE508
  %sunkaddr321 = mul i64 %296, 4
  %sunkaddr322 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr321
  %sunkaddr323 = getelementptr inbounds i8, ptr %sunkaddr322, i64 278664
  store float %299, ptr %sunkaddr323, align 4
  %300 = fmul reassoc nnan ninf nsz arcp contract float %228, 6.000000e-01
  %301 = fsub reassoc nnan ninf nsz arcp contract float %294, %300
  %sunkaddr324 = getelementptr inbounds i8, ptr %dsp, i64 540812
  %302 = load i32, ptr %sunkaddr324, align 4
  %303 = sub i32 %238, %302
  %304 = and i32 %303, 65535
  %305 = zext nneg i32 %304 to i64
  %sunkaddr325 = mul i64 %305, 4
  %sunkaddr326 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr325
  %sunkaddr327 = getelementptr inbounds i8, ptr %sunkaddr326, i64 278664
  %306 = load float, ptr %sunkaddr327, align 4
  %307 = fadd reassoc nnan ninf nsz arcp contract float %301, %306
  %308 = and i32 %238, 8191
  %309 = zext nneg i32 %308 to i64
  %sunkaddr328 = mul i64 %309, 4
  %sunkaddr329 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr328
  %sunkaddr330 = getelementptr inbounds i8, ptr %sunkaddr329, i64 540816
  store float %307, ptr %sunkaddr330, align 4
  %sunkaddr331 = getelementptr inbounds i8, ptr %dsp, i64 573584
  %310 = load i32, ptr %sunkaddr331, align 4
  %311 = sub i32 %238, %310
  %312 = and i32 %311, 8191
  %313 = zext nneg i32 %312 to i64
  %sunkaddr332 = mul i64 %313, 4
  %sunkaddr333 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr332
  %sunkaddr334 = getelementptr inbounds i8, ptr %sunkaddr333, i64 540816
  %314 = load float, ptr %sunkaddr334, align 4
  %sunkaddr335 = getelementptr inbounds i8, ptr %dsp, i64 573588
  store float %314, ptr %sunkaddr335, align 4
  %315 = fmul reassoc nnan ninf nsz arcp contract float %307, 6.000000e-01
  %sunkaddr336 = getelementptr inbounds i8, ptr %dsp, i64 2048488
  %316 = load float, ptr %sunkaddr336, align 4
  %sunkaddr337 = getelementptr inbounds i8, ptr %dsp, i64 573600
  %317 = load float, ptr %sunkaddr337, align 4
  %318 = fsub reassoc nnan ninf nsz arcp contract float %316, %317
  %319 = fmul reassoc nnan ninf nsz arcp contract float %318, %25
  %320 = fadd reassoc nnan ninf nsz arcp contract float %319, %317
  %sunkaddr338 = getelementptr inbounds i8, ptr %dsp, i64 573596
  store float %320, ptr %sunkaddr338, align 4
  %321 = fmul reassoc nnan ninf nsz arcp contract float %318, %24
  %322 = fadd reassoc nnan ninf nsz arcp contract float %321, %317
  %323 = fmul reassoc nnan ninf nsz arcp contract float %322, %110
  %324 = fadd reassoc nnan ninf nsz arcp contract float %323, %316
  %325 = fmul reassoc nnan ninf nsz arcp contract float %324, %94
  %sunkaddr339 = getelementptr inbounds i8, ptr %dsp, i64 573612
  store float %325, ptr %sunkaddr339, align 4
  %sunkaddr340 = getelementptr inbounds i8, ptr %dsp, i64 573624
  %326 = load float, ptr %sunkaddr340, align 4
  %sunkaddr341 = getelementptr inbounds i8, ptr %dsp, i64 573616
  %327 = load float, ptr %sunkaddr341, align 4
  %328 = fadd reassoc nnan ninf nsz arcp contract float %327, %326
  %329 = fsub reassoc nnan ninf nsz arcp contract float %328, %325
  %330 = fmul reassoc nnan ninf nsz arcp contract float %329, %106
  %sunkaddr342 = getelementptr inbounds i8, ptr %dsp, i64 573620
  store float %330, ptr %sunkaddr342, align 4
  %331 = fadd reassoc nnan ninf nsz arcp contract float %330, %325
  %332 = fmul reassoc nnan ninf nsz arcp contract float %331, f0x3EB504F3
  %333 = fadd reassoc nnan ninf nsz arcp contract float %332, f0x1E3CE508
  %sunkaddr343 = mul i64 %260, 4
  %sunkaddr344 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr343
  %sunkaddr345 = getelementptr inbounds i8, ptr %sunkaddr344, i64 573628
  store float %333, ptr %sunkaddr345, align 4
  %sunkaddr346 = getelementptr inbounds i8, ptr %dsp, i64 704704
  %334 = load i32, ptr %sunkaddr346, align 4
  %335 = sub i32 %238, %334
  %336 = and i32 %335, 32767
  %337 = zext nneg i32 %336 to i64
  %sunkaddr347 = mul i64 %337, 4
  %sunkaddr348 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr347
  %sunkaddr349 = getelementptr inbounds i8, ptr %sunkaddr348, i64 573628
  %338 = load float, ptr %sunkaddr349, align 4
  %sunkaddr350 = getelementptr inbounds i8, ptr %dsp, i64 737484
  %339 = load float, ptr %sunkaddr350, align 4
  %.neg208 = fmul reassoc nnan ninf nsz arcp contract float %339, -6.000000e-01
  %.neg209 = fsub reassoc nnan ninf nsz arcp contract float %338, %258
  %340 = fadd reassoc nnan ninf nsz arcp contract float %.neg209, %.neg208
  %sunkaddr351 = mul i64 %309, 4
  %sunkaddr352 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr351
  %sunkaddr353 = getelementptr inbounds i8, ptr %sunkaddr352, i64 704708
  store float %340, ptr %sunkaddr353, align 4
  %sunkaddr354 = getelementptr inbounds i8, ptr %dsp, i64 737476
  %341 = load i32, ptr %sunkaddr354, align 4
  %342 = sub i32 %238, %341
  %343 = and i32 %342, 8191
  %344 = zext nneg i32 %343 to i64
  %sunkaddr355 = mul i64 %344, 4
  %sunkaddr356 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr355
  %sunkaddr357 = getelementptr inbounds i8, ptr %sunkaddr356, i64 704708
  %345 = load float, ptr %sunkaddr357, align 4
  %sunkaddr358 = getelementptr inbounds i8, ptr %dsp, i64 737480
  store float %345, ptr %sunkaddr358, align 4
  %346 = fmul reassoc nnan ninf nsz arcp contract float %340, 6.000000e-01
  %sunkaddr359 = getelementptr inbounds i8, ptr %dsp, i64 2048520
  %347 = load float, ptr %sunkaddr359, align 4
  %sunkaddr360 = getelementptr inbounds i8, ptr %dsp, i64 737492
  %348 = load float, ptr %sunkaddr360, align 4
  %349 = fsub reassoc nnan ninf nsz arcp contract float %347, %348
  %350 = fmul reassoc nnan ninf nsz arcp contract float %349, %25
  %351 = fadd reassoc nnan ninf nsz arcp contract float %350, %348
  %sunkaddr361 = getelementptr inbounds i8, ptr %dsp, i64 737488
  store float %351, ptr %sunkaddr361, align 4
  %352 = fmul reassoc nnan ninf nsz arcp contract float %349, %24
  %353 = fadd reassoc nnan ninf nsz arcp contract float %352, %348
  %354 = fmul reassoc nnan ninf nsz arcp contract float %353, %131
  %355 = fadd reassoc nnan ninf nsz arcp contract float %354, %347
  %356 = fmul reassoc nnan ninf nsz arcp contract float %355, %115
  %sunkaddr362 = getelementptr inbounds i8, ptr %dsp, i64 737504
  store float %356, ptr %sunkaddr362, align 4
  %sunkaddr363 = getelementptr inbounds i8, ptr %dsp, i64 737516
  %357 = load float, ptr %sunkaddr363, align 4
  %sunkaddr364 = getelementptr inbounds i8, ptr %dsp, i64 737508
  %358 = load float, ptr %sunkaddr364, align 4
  %359 = fadd reassoc nnan ninf nsz arcp contract float %358, %357
  %360 = fsub reassoc nnan ninf nsz arcp contract float %359, %356
  %361 = fmul reassoc nnan ninf nsz arcp contract float %360, %127
  %sunkaddr365 = getelementptr inbounds i8, ptr %dsp, i64 737512
  store float %361, ptr %sunkaddr365, align 4
  %362 = fadd reassoc nnan ninf nsz arcp contract float %361, %356
  %363 = fmul reassoc nnan ninf nsz arcp contract float %362, f0x3EB504F3
  %364 = fadd reassoc nnan ninf nsz arcp contract float %363, f0x1E3CE508
  %sunkaddr366 = mul i64 %260, 4
  %sunkaddr367 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr366
  %sunkaddr368 = getelementptr inbounds i8, ptr %sunkaddr367, i64 737520
  store float %364, ptr %sunkaddr368, align 4
  %sunkaddr369 = getelementptr inbounds i8, ptr %dsp, i64 868596
  %365 = load i32, ptr %sunkaddr369, align 4
  %366 = sub i32 %238, %365
  %367 = and i32 %366, 32767
  %368 = zext nneg i32 %367 to i64
  %sunkaddr370 = mul i64 %368, 4
  %sunkaddr371 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr370
  %sunkaddr372 = getelementptr inbounds i8, ptr %sunkaddr371, i64 737520
  %369 = load float, ptr %sunkaddr372, align 4
  %sunkaddr373 = getelementptr inbounds i8, ptr %dsp, i64 884992
  %370 = load float, ptr %sunkaddr373, align 4
  %.neg212 = fmul reassoc nnan ninf nsz arcp contract float %370, -6.000000e-01
  %.neg213 = fsub reassoc nnan ninf nsz arcp contract float %369, %294
  %371 = fadd reassoc nnan ninf nsz arcp contract float %.neg213, %.neg212
  %sunkaddr374 = mul i64 %273, 4
  %sunkaddr375 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr374
  %sunkaddr376 = getelementptr inbounds i8, ptr %sunkaddr375, i64 868600
  store float %371, ptr %sunkaddr376, align 4
  %sunkaddr377 = getelementptr inbounds i8, ptr %dsp, i64 884984
  %372 = load i32, ptr %sunkaddr377, align 4
  %373 = sub i32 %238, %372
  %374 = and i32 %373, 4095
  %375 = zext nneg i32 %374 to i64
  %sunkaddr378 = mul i64 %375, 4
  %sunkaddr379 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr378
  %sunkaddr380 = getelementptr inbounds i8, ptr %sunkaddr379, i64 868600
  %376 = load float, ptr %sunkaddr380, align 4
  %sunkaddr381 = getelementptr inbounds i8, ptr %dsp, i64 884988
  store float %376, ptr %sunkaddr381, align 4
  %377 = fmul reassoc nnan ninf nsz arcp contract float %371, 6.000000e-01
  %sunkaddr382 = getelementptr inbounds i8, ptr %dsp, i64 2048480
  %378 = load float, ptr %sunkaddr382, align 4
  %sunkaddr383 = getelementptr inbounds i8, ptr %dsp, i64 885000
  %379 = load float, ptr %sunkaddr383, align 4
  %380 = fsub reassoc nnan ninf nsz arcp contract float %378, %379
  %381 = fmul reassoc nnan ninf nsz arcp contract float %380, %25
  %382 = fadd reassoc nnan ninf nsz arcp contract float %381, %379
  %sunkaddr384 = getelementptr inbounds i8, ptr %dsp, i64 884996
  store float %382, ptr %sunkaddr384, align 4
  %383 = fmul reassoc nnan ninf nsz arcp contract float %380, %24
  %384 = fadd reassoc nnan ninf nsz arcp contract float %383, %379
  %385 = fmul reassoc nnan ninf nsz arcp contract float %384, %152
  %386 = fadd reassoc nnan ninf nsz arcp contract float %385, %378
  %387 = fmul reassoc nnan ninf nsz arcp contract float %386, %136
  %sunkaddr385 = getelementptr inbounds i8, ptr %dsp, i64 885012
  store float %387, ptr %sunkaddr385, align 4
  %sunkaddr386 = getelementptr inbounds i8, ptr %dsp, i64 885024
  %388 = load float, ptr %sunkaddr386, align 4
  %sunkaddr387 = getelementptr inbounds i8, ptr %dsp, i64 885016
  %389 = load float, ptr %sunkaddr387, align 4
  %390 = fadd reassoc nnan ninf nsz arcp contract float %389, %388
  %391 = fsub reassoc nnan ninf nsz arcp contract float %390, %387
  %392 = fmul reassoc nnan ninf nsz arcp contract float %391, %148
  %sunkaddr388 = getelementptr inbounds i8, ptr %dsp, i64 885020
  store float %392, ptr %sunkaddr388, align 4
  %393 = fadd reassoc nnan ninf nsz arcp contract float %392, %387
  %394 = fmul reassoc nnan ninf nsz arcp contract float %393, f0x3EB504F3
  %395 = fadd reassoc nnan ninf nsz arcp contract float %394, f0x1E3CE508
  %sunkaddr389 = mul i64 %296, 4
  %sunkaddr390 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr389
  %sunkaddr391 = getelementptr inbounds i8, ptr %sunkaddr390, i64 885028
  store float %395, ptr %sunkaddr391, align 4
  %sunkaddr392 = getelementptr inbounds i8, ptr %dsp, i64 1179956
  %396 = load float, ptr %sunkaddr392, align 4
  %397 = fmul reassoc nnan ninf nsz arcp contract float %396, 6.000000e-01
  %sunkaddr393 = getelementptr inbounds i8, ptr %dsp, i64 1147176
  %398 = load i32, ptr %sunkaddr393, align 4
  %399 = sub i32 %238, %398
  %400 = and i32 %399, 65535
  %401 = zext nneg i32 %400 to i64
  %sunkaddr394 = mul i64 %401, 4
  %sunkaddr395 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr394
  %sunkaddr396 = getelementptr inbounds i8, ptr %sunkaddr395, i64 885028
  %402 = load float, ptr %sunkaddr396, align 4
  %403 = fadd reassoc nnan ninf nsz arcp contract float %397, %258
  %404 = fadd reassoc nnan ninf nsz arcp contract float %403, %402
  %sunkaddr397 = mul i64 %309, 4
  %sunkaddr398 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr397
  %sunkaddr399 = getelementptr inbounds i8, ptr %sunkaddr398, i64 1147180
  store float %404, ptr %sunkaddr399, align 4
  %sunkaddr400 = getelementptr inbounds i8, ptr %dsp, i64 1179948
  %405 = load i32, ptr %sunkaddr400, align 4
  %406 = sub i32 %238, %405
  %407 = and i32 %406, 8191
  %408 = zext nneg i32 %407 to i64
  %sunkaddr401 = mul i64 %408, 4
  %sunkaddr402 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr401
  %sunkaddr403 = getelementptr inbounds i8, ptr %sunkaddr402, i64 1147180
  %409 = load float, ptr %sunkaddr403, align 4
  %sunkaddr404 = getelementptr inbounds i8, ptr %dsp, i64 1179952
  store float %409, ptr %sunkaddr404, align 4
  %410 = fmul reassoc nnan ninf nsz arcp contract float %404, -6.000000e-01
  %sunkaddr405 = getelementptr inbounds i8, ptr %dsp, i64 2048512
  %411 = load float, ptr %sunkaddr405, align 4
  %sunkaddr406 = getelementptr inbounds i8, ptr %dsp, i64 1179964
  %412 = load float, ptr %sunkaddr406, align 4
  %413 = fsub reassoc nnan ninf nsz arcp contract float %411, %412
  %414 = fmul reassoc nnan ninf nsz arcp contract float %413, %25
  %415 = fadd reassoc nnan ninf nsz arcp contract float %414, %412
  %sunkaddr407 = getelementptr inbounds i8, ptr %dsp, i64 1179960
  store float %415, ptr %sunkaddr407, align 4
  %416 = fmul reassoc nnan ninf nsz arcp contract float %413, %24
  %417 = fadd reassoc nnan ninf nsz arcp contract float %416, %412
  %418 = fmul reassoc nnan ninf nsz arcp contract float %417, %173
  %419 = fadd reassoc nnan ninf nsz arcp contract float %418, %411
  %420 = fmul reassoc nnan ninf nsz arcp contract float %419, %157
  %sunkaddr408 = getelementptr inbounds i8, ptr %dsp, i64 1179976
  store float %420, ptr %sunkaddr408, align 4
  %sunkaddr409 = getelementptr inbounds i8, ptr %dsp, i64 1179988
  %421 = load float, ptr %sunkaddr409, align 4
  %sunkaddr410 = getelementptr inbounds i8, ptr %dsp, i64 1179980
  %422 = load float, ptr %sunkaddr410, align 4
  %423 = fadd reassoc nnan ninf nsz arcp contract float %422, %421
  %424 = fsub reassoc nnan ninf nsz arcp contract float %423, %420
  %425 = fmul reassoc nnan ninf nsz arcp contract float %424, %169
  %sunkaddr411 = getelementptr inbounds i8, ptr %dsp, i64 1179984
  store float %425, ptr %sunkaddr411, align 4
  %426 = fadd reassoc nnan ninf nsz arcp contract float %425, %420
  %427 = fmul reassoc nnan ninf nsz arcp contract float %426, f0x3EB504F3
  %428 = fadd reassoc nnan ninf nsz arcp contract float %427, f0x1E3CE508
  %sunkaddr412 = mul i64 %296, 4
  %sunkaddr413 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr412
  %sunkaddr414 = getelementptr inbounds i8, ptr %sunkaddr413, i64 1179992
  store float %428, ptr %sunkaddr414, align 4
  %sunkaddr415 = getelementptr inbounds i8, ptr %dsp, i64 1474920
  %429 = load float, ptr %sunkaddr415, align 4
  %430 = fmul reassoc nnan ninf nsz arcp contract float %429, 6.000000e-01
  %sunkaddr416 = getelementptr inbounds i8, ptr %dsp, i64 1442140
  %431 = load i32, ptr %sunkaddr416, align 4
  %432 = sub i32 %238, %431
  %433 = and i32 %432, 65535
  %434 = zext nneg i32 %433 to i64
  %sunkaddr417 = mul i64 %434, 4
  %sunkaddr418 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr417
  %sunkaddr419 = getelementptr inbounds i8, ptr %sunkaddr418, i64 1179992
  %435 = load float, ptr %sunkaddr419, align 4
  %436 = fadd reassoc nnan ninf nsz arcp contract float %430, %294
  %437 = fadd reassoc nnan ninf nsz arcp contract float %436, %435
  %sunkaddr420 = mul i64 %309, 4
  %sunkaddr421 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr420
  %sunkaddr422 = getelementptr inbounds i8, ptr %sunkaddr421, i64 1442144
  store float %437, ptr %sunkaddr422, align 4
  %sunkaddr423 = getelementptr inbounds i8, ptr %dsp, i64 1474912
  %438 = load i32, ptr %sunkaddr423, align 4
  %439 = sub i32 %238, %438
  %440 = and i32 %439, 8191
  %441 = zext nneg i32 %440 to i64
  %sunkaddr424 = mul i64 %441, 4
  %sunkaddr425 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr424
  %sunkaddr426 = getelementptr inbounds i8, ptr %sunkaddr425, i64 1442144
  %442 = load float, ptr %sunkaddr426, align 4
  %sunkaddr427 = getelementptr inbounds i8, ptr %dsp, i64 1474916
  store float %442, ptr %sunkaddr427, align 4
  %443 = fmul reassoc nnan ninf nsz arcp contract float %437, -6.000000e-01
  %sunkaddr428 = getelementptr inbounds i8, ptr %dsp, i64 2048496
  %444 = load float, ptr %sunkaddr428, align 4
  %sunkaddr429 = getelementptr inbounds i8, ptr %dsp, i64 1474928
  %445 = load float, ptr %sunkaddr429, align 4
  %446 = fsub reassoc nnan ninf nsz arcp contract float %444, %445
  %447 = fmul reassoc nnan ninf nsz arcp contract float %446, %25
  %448 = fadd reassoc nnan ninf nsz arcp contract float %447, %445
  %sunkaddr430 = getelementptr inbounds i8, ptr %dsp, i64 1474924
  store float %448, ptr %sunkaddr430, align 4
  %449 = fmul reassoc nnan ninf nsz arcp contract float %446, %24
  %450 = fadd reassoc nnan ninf nsz arcp contract float %449, %445
  %451 = fmul reassoc nnan ninf nsz arcp contract float %450, %194
  %452 = fadd reassoc nnan ninf nsz arcp contract float %451, %444
  %453 = fmul reassoc nnan ninf nsz arcp contract float %452, %178
  %sunkaddr431 = getelementptr inbounds i8, ptr %dsp, i64 1474940
  store float %453, ptr %sunkaddr431, align 4
  %sunkaddr432 = getelementptr inbounds i8, ptr %dsp, i64 1474952
  %454 = load float, ptr %sunkaddr432, align 4
  %sunkaddr433 = getelementptr inbounds i8, ptr %dsp, i64 1474944
  %455 = load float, ptr %sunkaddr433, align 4
  %456 = fadd reassoc nnan ninf nsz arcp contract float %455, %454
  %457 = fsub reassoc nnan ninf nsz arcp contract float %456, %453
  %458 = fmul reassoc nnan ninf nsz arcp contract float %457, %190
  %sunkaddr434 = getelementptr inbounds i8, ptr %dsp, i64 1474948
  store float %458, ptr %sunkaddr434, align 4
  %459 = fadd reassoc nnan ninf nsz arcp contract float %458, %453
  %460 = fmul reassoc nnan ninf nsz arcp contract float %459, f0x3EB504F3
  %461 = fadd reassoc nnan ninf nsz arcp contract float %460, f0x1E3CE508
  %sunkaddr435 = mul i64 %296, 4
  %sunkaddr436 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr435
  %sunkaddr437 = getelementptr inbounds i8, ptr %sunkaddr436, i64 1474956
  store float %461, ptr %sunkaddr437, align 4
  %sunkaddr438 = getelementptr inbounds i8, ptr %dsp, i64 1769884
  %462 = load float, ptr %sunkaddr438, align 4
  %463 = fmul reassoc nnan ninf nsz arcp contract float %462, 6.000000e-01
  %sunkaddr439 = getelementptr inbounds i8, ptr %dsp, i64 1737104
  %464 = load i32, ptr %sunkaddr439, align 4
  %465 = sub i32 %238, %464
  %466 = and i32 %465, 65535
  %467 = zext nneg i32 %466 to i64
  %sunkaddr440 = mul i64 %467, 4
  %sunkaddr441 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr440
  %sunkaddr442 = getelementptr inbounds i8, ptr %sunkaddr441, i64 1474956
  %468 = load float, ptr %sunkaddr442, align 4
  %469 = fadd reassoc nnan ninf nsz arcp contract float %468, %463
  %470 = fsub reassoc nnan ninf nsz arcp contract float %469, %258
  %sunkaddr443 = mul i64 %309, 4
  %sunkaddr444 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr443
  %sunkaddr445 = getelementptr inbounds i8, ptr %sunkaddr444, i64 1737108
  store float %470, ptr %sunkaddr445, align 4
  %sunkaddr446 = getelementptr inbounds i8, ptr %dsp, i64 1769876
  %471 = load i32, ptr %sunkaddr446, align 4
  %472 = sub i32 %238, %471
  %473 = and i32 %472, 8191
  %474 = zext nneg i32 %473 to i64
  %sunkaddr447 = mul i64 %474, 4
  %sunkaddr448 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr447
  %sunkaddr449 = getelementptr inbounds i8, ptr %sunkaddr448, i64 1737108
  %475 = load float, ptr %sunkaddr449, align 4
  %sunkaddr450 = getelementptr inbounds i8, ptr %dsp, i64 1769880
  store float %475, ptr %sunkaddr450, align 4
  %476 = fsub reassoc nnan ninf nsz arcp contract float %258, %469
  %477 = fmul reassoc nnan ninf nsz arcp contract float %476, 6.000000e-01
  %sunkaddr451 = getelementptr inbounds i8, ptr %dsp, i64 2048528
  %478 = load float, ptr %sunkaddr451, align 4
  %sunkaddr452 = getelementptr inbounds i8, ptr %dsp, i64 1769892
  %479 = load float, ptr %sunkaddr452, align 4
  %480 = fsub reassoc nnan ninf nsz arcp contract float %478, %479
  %481 = fmul reassoc nnan ninf nsz arcp contract float %480, %25
  %482 = fadd reassoc nnan ninf nsz arcp contract float %481, %479
  %sunkaddr453 = getelementptr inbounds i8, ptr %dsp, i64 1769888
  store float %482, ptr %sunkaddr453, align 4
  %483 = fmul reassoc nnan ninf nsz arcp contract float %480, %24
  %484 = fadd reassoc nnan ninf nsz arcp contract float %483, %479
  %485 = fmul reassoc nnan ninf nsz arcp contract float %484, %215
  %486 = fadd reassoc nnan ninf nsz arcp contract float %485, %478
  %487 = fmul reassoc nnan ninf nsz arcp contract float %486, %199
  %sunkaddr454 = getelementptr inbounds i8, ptr %dsp, i64 1769904
  store float %487, ptr %sunkaddr454, align 4
  %sunkaddr455 = getelementptr inbounds i8, ptr %dsp, i64 1769916
  %488 = load float, ptr %sunkaddr455, align 4
  %sunkaddr456 = getelementptr inbounds i8, ptr %dsp, i64 1769908
  %489 = load float, ptr %sunkaddr456, align 4
  %490 = fadd reassoc nnan ninf nsz arcp contract float %489, %488
  %491 = fsub reassoc nnan ninf nsz arcp contract float %490, %487
  %492 = fmul reassoc nnan ninf nsz arcp contract float %491, %211
  %sunkaddr457 = getelementptr inbounds i8, ptr %dsp, i64 1769912
  store float %492, ptr %sunkaddr457, align 4
  %493 = fadd reassoc nnan ninf nsz arcp contract float %492, %487
  %494 = fmul reassoc nnan ninf nsz arcp contract float %493, f0x3EB504F3
  %495 = fadd reassoc nnan ninf nsz arcp contract float %494, f0x1E3CE508
  %sunkaddr458 = mul i64 %296, 4
  %sunkaddr459 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr458
  %sunkaddr460 = getelementptr inbounds i8, ptr %sunkaddr459, i64 1769920
  store float %495, ptr %sunkaddr460, align 4
  %sunkaddr461 = getelementptr inbounds i8, ptr %dsp, i64 2048464
  %496 = load float, ptr %sunkaddr461, align 4
  %497 = fmul reassoc nnan ninf nsz arcp contract float %496, 6.000000e-01
  %sunkaddr462 = getelementptr inbounds i8, ptr %dsp, i64 2032068
  %498 = load i32, ptr %sunkaddr462, align 4
  %499 = sub i32 %238, %498
  %500 = and i32 %499, 65535
  %501 = zext nneg i32 %500 to i64
  %sunkaddr463 = mul i64 %501, 4
  %sunkaddr464 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr463
  %sunkaddr465 = getelementptr inbounds i8, ptr %sunkaddr464, i64 1769920
  %502 = load float, ptr %sunkaddr465, align 4
  %503 = fadd reassoc nnan ninf nsz arcp contract float %502, %497
  %504 = fsub reassoc nnan ninf nsz arcp contract float %503, %294
  %sunkaddr466 = mul i64 %273, 4
  %sunkaddr467 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr466
  %sunkaddr468 = getelementptr inbounds i8, ptr %sunkaddr467, i64 2032072
  store float %504, ptr %sunkaddr468, align 4
  %sunkaddr469 = getelementptr inbounds i8, ptr %dsp, i64 2048456
  %505 = load i32, ptr %sunkaddr469, align 4
  %506 = sub i32 %238, %505
  %507 = and i32 %506, 4095
  %508 = zext nneg i32 %507 to i64
  %sunkaddr470 = mul i64 %508, 4
  %sunkaddr471 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr470
  %sunkaddr472 = getelementptr inbounds i8, ptr %sunkaddr471, i64 2032072
  %509 = load float, ptr %sunkaddr472, align 4
  %sunkaddr473 = getelementptr inbounds i8, ptr %dsp, i64 2048460
  store float %509, ptr %sunkaddr473, align 4
  %510 = fsub reassoc nnan ninf nsz arcp contract float %294, %503
  %511 = fmul reassoc nnan ninf nsz arcp contract float %510, 6.000000e-01
  %512 = fadd reassoc nnan ninf nsz arcp contract float %228, %233
  %513 = fadd reassoc nnan ninf nsz arcp contract float %370, %339
  %514 = fadd reassoc nnan ninf nsz arcp contract float %513, %512
  %515 = fadd reassoc nnan ninf nsz arcp contract float %315, %279
  %516 = fadd reassoc nnan ninf nsz arcp contract float %515, %514
  %517 = fadd reassoc nnan ninf nsz arcp contract float %516, %346
  %518 = fadd reassoc nnan ninf nsz arcp contract float %517, %377
  %519 = fadd reassoc nnan ninf nsz arcp contract float %518, %396
  %520 = fadd reassoc nnan ninf nsz arcp contract float %519, %410
  %521 = fadd reassoc nnan ninf nsz arcp contract float %520, %429
  %522 = fadd reassoc nnan ninf nsz arcp contract float %521, %443
  %523 = fadd reassoc nnan ninf nsz arcp contract float %522, %462
  %524 = fadd reassoc nnan ninf nsz arcp contract float %523, %477
  %525 = fadd reassoc nnan ninf nsz arcp contract float %524, %496
  %526 = fadd reassoc nnan ninf nsz arcp contract float %525, %511
  %sunkaddr474 = getelementptr inbounds i8, ptr %dsp, i64 2048468
  store float %526, ptr %sunkaddr474, align 4
  %527 = fadd reassoc nnan ninf nsz arcp contract float %396, %410
  %528 = fadd reassoc nnan ninf nsz arcp contract float %527, %429
  %529 = fadd reassoc nnan ninf nsz arcp contract float %528, %443
  %530 = fadd reassoc nnan ninf nsz arcp contract float %529, %462
  %531 = fadd reassoc nnan ninf nsz arcp contract float %530, %477
  %532 = fadd reassoc nnan ninf nsz arcp contract float %531, %496
  %533 = fadd reassoc nnan ninf nsz arcp contract float %532, %511
  %534 = fsub reassoc nnan ninf nsz arcp contract float %518, %533
  %sunkaddr475 = getelementptr inbounds i8, ptr %dsp, i64 2048476
  store float %534, ptr %sunkaddr475, align 4
  %.neg236 = fadd reassoc nnan ninf nsz arcp contract float %512, %279
  %.neg237 = fadd reassoc nnan ninf nsz arcp contract float %.neg236, %315
  %535 = fadd reassoc nnan ninf nsz arcp contract float %346, %513
  %536 = fadd reassoc nnan ninf nsz arcp contract float %535, %377
  %.neg240 = fsub reassoc nnan ninf nsz arcp contract float %.neg237, %536
  %.neg241 = fadd reassoc nnan ninf nsz arcp contract float %.neg240, %396
  %537 = fadd reassoc nnan ninf nsz arcp contract float %.neg241, %410
  %538 = fadd reassoc nnan ninf nsz arcp contract float %537, %429
  %539 = fadd reassoc nnan ninf nsz arcp contract float %538, %443
  %540 = fadd reassoc nnan ninf nsz arcp contract float %462, %477
  %541 = fadd reassoc nnan ninf nsz arcp contract float %540, %496
  %542 = fadd reassoc nnan ninf nsz arcp contract float %541, %511
  %543 = fsub reassoc nnan ninf nsz arcp contract float %539, %542
  %sunkaddr476 = getelementptr inbounds i8, ptr %dsp, i64 2048484
  store float %543, ptr %sunkaddr476, align 4
  %544 = fadd reassoc nnan ninf nsz arcp contract float %536, %396
  %545 = fadd reassoc nnan ninf nsz arcp contract float %544, %410
  %546 = fadd reassoc nnan ninf nsz arcp contract float %545, %429
  %547 = fadd reassoc nnan ninf nsz arcp contract float %546, %443
  %548 = fsub reassoc nnan ninf nsz arcp contract float %.neg237, %547
  %549 = fadd reassoc nnan ninf nsz arcp contract float %548, %462
  %550 = fadd reassoc nnan ninf nsz arcp contract float %549, %477
  %551 = fadd reassoc nnan ninf nsz arcp contract float %550, %496
  %552 = fadd reassoc nnan ninf nsz arcp contract float %551, %511
  %sunkaddr477 = getelementptr inbounds i8, ptr %dsp, i64 2048492
  store float %552, ptr %sunkaddr477, align 4
  %553 = fadd reassoc nnan ninf nsz arcp contract float %339, %233
  %554 = fadd reassoc nnan ninf nsz arcp contract float %370, %228
  %.neg250 = fsub reassoc nnan ninf nsz arcp contract float %279, %315
  %.neg251 = fadd reassoc nnan ninf nsz arcp contract float %.neg250, %553
  %.neg252 = fadd reassoc nnan ninf nsz arcp contract float %.neg251, %346
  %555 = fadd reassoc nnan ninf nsz arcp contract float %554, %377
  %.neg254 = fsub reassoc nnan ninf nsz arcp contract float %.neg252, %555
  %.neg255 = fadd reassoc nnan ninf nsz arcp contract float %.neg254, %396
  %556 = fadd reassoc nnan ninf nsz arcp contract float %.neg255, %410
  %557 = fadd reassoc nnan ninf nsz arcp contract float %429, %443
  %558 = fsub reassoc nnan ninf nsz arcp contract float %556, %557
  %559 = fadd reassoc nnan ninf nsz arcp contract float %558, %462
  %560 = fadd reassoc nnan ninf nsz arcp contract float %559, %477
  %561 = fadd reassoc nnan ninf nsz arcp contract float %496, %511
  %562 = fsub reassoc nnan ninf nsz arcp contract float %560, %561
  %sunkaddr478 = getelementptr inbounds i8, ptr %dsp, i64 2048500
  store float %562, ptr %sunkaddr478, align 4
  %563 = fadd reassoc nnan ninf nsz arcp contract float %555, %396
  %564 = fadd reassoc nnan ninf nsz arcp contract float %563, %410
  %565 = fsub reassoc nnan ninf nsz arcp contract float %.neg252, %564
  %566 = fadd reassoc nnan ninf nsz arcp contract float %565, %429
  %567 = fadd reassoc nnan ninf nsz arcp contract float %566, %443
  %568 = fsub reassoc nnan ninf nsz arcp contract float %567, %540
  %569 = fadd reassoc nnan ninf nsz arcp contract float %568, %496
  %570 = fadd reassoc nnan ninf nsz arcp contract float %569, %511
  %sunkaddr479 = getelementptr inbounds i8, ptr %dsp, i64 2048508
  store float %570, ptr %sunkaddr479, align 4
  %571 = fadd reassoc nnan ninf nsz arcp contract float %370, %233
  %572 = fadd reassoc nnan ninf nsz arcp contract float %339, %228
  %573 = fadd reassoc nnan ninf nsz arcp contract float %315, %572
  %574 = fadd reassoc nnan ninf nsz arcp contract float %573, %346
  %.neg265 = fsub reassoc nnan ninf nsz arcp contract float %279, %574
  %.neg266 = fadd reassoc nnan ninf nsz arcp contract float %.neg265, %571
  %.neg267 = fadd reassoc nnan ninf nsz arcp contract float %.neg266, %377
  %.neg268 = fadd reassoc nnan ninf nsz arcp contract float %.neg267, %396
  %575 = fadd reassoc nnan ninf nsz arcp contract float %.neg268, %410
  %576 = fadd reassoc nnan ninf nsz arcp contract float %557, %462
  %577 = fadd reassoc nnan ninf nsz arcp contract float %576, %477
  %578 = fsub reassoc nnan ninf nsz arcp contract float %575, %577
  %579 = fadd reassoc nnan ninf nsz arcp contract float %578, %496
  %580 = fadd reassoc nnan ninf nsz arcp contract float %579, %511
  %sunkaddr480 = getelementptr inbounds i8, ptr %dsp, i64 2048516
  store float %580, ptr %sunkaddr480, align 4
  %581 = fsub reassoc nnan ninf nsz arcp contract float %.neg267, %527
  %582 = fadd reassoc nnan ninf nsz arcp contract float %581, %429
  %583 = fadd reassoc nnan ninf nsz arcp contract float %582, %443
  %584 = fadd reassoc nnan ninf nsz arcp contract float %583, %462
  %585 = fadd reassoc nnan ninf nsz arcp contract float %584, %477
  %586 = fsub reassoc nnan ninf nsz arcp contract float %585, %561
  %sunkaddr481 = getelementptr inbounds i8, ptr %dsp, i64 2048524
  store float %586, ptr %sunkaddr481, align 4
  %587 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep286 = getelementptr i8, ptr %3, i64 %587
  %588 = fmul reassoc nnan ninf nsz arcp contract float %240, %select_res.0
  %589 = fadd reassoc nnan ninf nsz arcp contract float %534, %543
  %590 = fmul reassoc nnan ninf nsz arcp contract float %589, %14
  %591 = fadd reassoc nnan ninf nsz arcp contract float %590, %588
  store float %591, ptr %scevgep286, align 4
  %592 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep = getelementptr i8, ptr %5, i64 %592
  %593 = fmul reassoc nnan ninf nsz arcp contract float %292, %select_res.0
  %594 = load float, ptr %sunkaddr475, align 4
  %595 = load float, ptr %sunkaddr476, align 4
  %596 = fsub reassoc nnan ninf nsz arcp contract float %594, %595
  %597 = fmul reassoc nnan ninf nsz arcp contract float %596, %14
  %598 = fadd reassoc nnan ninf nsz arcp contract float %597, %593
  store float %598, ptr %scevgep, align 4
  %sunkaddr482 = getelementptr inbounds i8, ptr %dsp, i64 4
  %599 = load i32, ptr %sunkaddr482, align 4
  %600 = add i32 %599, 1
  store i32 %600, ptr %sunkaddr482, align 4
  %601 = load float, ptr %sunkaddr291, align 4
  %sunkaddr483 = getelementptr inbounds i8, ptr %dsp, i64 65568
  store float %601, ptr %sunkaddr483, align 4
  %602 = load float, ptr %sunkaddr292, align 4
  %sunkaddr484 = getelementptr inbounds i8, ptr %dsp, i64 65600
  store float %602, ptr %sunkaddr484, align 4
  %603 = load float, ptr %sunkaddr293, align 4
  %sunkaddr485 = getelementptr inbounds i8, ptr %dsp, i64 65608
  store float %603, ptr %sunkaddr485, align 4
  %604 = load float, ptr %sunkaddr311, align 4
  %sunkaddr486 = getelementptr inbounds i8, ptr %dsp, i64 213092
  store float %604, ptr %sunkaddr486, align 4
  %605 = load float, ptr %sunkaddr312, align 4
  %sunkaddr487 = getelementptr inbounds i8, ptr %dsp, i64 213100
  store float %605, ptr %sunkaddr487, align 4
  %606 = load float, ptr %sunkaddr313, align 4
  %sunkaddr488 = getelementptr inbounds i8, ptr %dsp, i64 213116
  store float %606, ptr %sunkaddr488, align 4
  %607 = load float, ptr %sunkaddr314, align 4
  %sunkaddr489 = getelementptr inbounds i8, ptr %dsp, i64 213124
  store float %607, ptr %sunkaddr489, align 4
  %608 = load float, ptr %sunkaddr335, align 4
  %sunkaddr490 = getelementptr inbounds i8, ptr %dsp, i64 573592
  store float %608, ptr %sunkaddr490, align 4
  %609 = load float, ptr %sunkaddr338, align 4
  store float %609, ptr %sunkaddr337, align 4
  %610 = load float, ptr %sunkaddr339, align 4
  store float %610, ptr %sunkaddr341, align 4
  %611 = load float, ptr %sunkaddr342, align 4
  store float %611, ptr %sunkaddr340, align 4
  %612 = load float, ptr %sunkaddr358, align 4
  store float %612, ptr %sunkaddr350, align 4
  %613 = load float, ptr %sunkaddr361, align 4
  store float %613, ptr %sunkaddr360, align 4
  %614 = load float, ptr %sunkaddr362, align 4
  store float %614, ptr %sunkaddr364, align 4
  %615 = load float, ptr %sunkaddr365, align 4
  store float %615, ptr %sunkaddr363, align 4
  %616 = load float, ptr %sunkaddr381, align 4
  store float %616, ptr %sunkaddr373, align 4
  %617 = load float, ptr %sunkaddr384, align 4
  store float %617, ptr %sunkaddr383, align 4
  %618 = load float, ptr %sunkaddr385, align 4
  store float %618, ptr %sunkaddr387, align 4
  %619 = load float, ptr %sunkaddr388, align 4
  store float %619, ptr %sunkaddr386, align 4
  %620 = load float, ptr %sunkaddr404, align 4
  store float %620, ptr %sunkaddr392, align 4
  %621 = load float, ptr %sunkaddr407, align 4
  store float %621, ptr %sunkaddr406, align 4
  %622 = load float, ptr %sunkaddr408, align 4
  store float %622, ptr %sunkaddr410, align 4
  %623 = load float, ptr %sunkaddr411, align 4
  store float %623, ptr %sunkaddr409, align 4
  %624 = load float, ptr %sunkaddr427, align 4
  store float %624, ptr %sunkaddr415, align 4
  %625 = load float, ptr %sunkaddr430, align 4
  store float %625, ptr %sunkaddr429, align 4
  %626 = load float, ptr %sunkaddr431, align 4
  store float %626, ptr %sunkaddr433, align 4
  %627 = load float, ptr %sunkaddr434, align 4
  store float %627, ptr %sunkaddr432, align 4
  %628 = load float, ptr %sunkaddr450, align 4
  store float %628, ptr %sunkaddr438, align 4
  %629 = load float, ptr %sunkaddr453, align 4
  store float %629, ptr %sunkaddr452, align 4
  %630 = load float, ptr %sunkaddr454, align 4
  store float %630, ptr %sunkaddr456, align 4
  %631 = load float, ptr %sunkaddr457, align 4
  store float %631, ptr %sunkaddr455, align 4
  %632 = load float, ptr %sunkaddr473, align 4
  store float %632, ptr %sunkaddr461, align 4
  %633 = load float, ptr %sunkaddr474, align 4
  %sunkaddr491 = getelementptr inbounds i8, ptr %dsp, i64 2048472
  store float %633, ptr %sunkaddr491, align 4
  %634 = load float, ptr %sunkaddr475, align 4
  store float %634, ptr %sunkaddr382, align 4
  %635 = load float, ptr %sunkaddr476, align 4
  store float %635, ptr %sunkaddr336, align 4
  %636 = load float, ptr %sunkaddr477, align 4
  store float %636, ptr %sunkaddr428, align 4
  %637 = load float, ptr %sunkaddr478, align 4
  %sunkaddr492 = getelementptr inbounds i8, ptr %dsp, i64 2048504
  store float %637, ptr %sunkaddr492, align 4
  %638 = load float, ptr %sunkaddr479, align 4
  store float %638, ptr %sunkaddr405, align 4
  %639 = load float, ptr %sunkaddr480, align 4
  store float %639, ptr %sunkaddr359, align 4
  %640 = load float, ptr %sunkaddr481, align 4
  store float %640, ptr %sunkaddr451, align 4
  %indvars.iv.next = add nuw nsw i64 %indvars.iv, 1
  %exitcond.not = icmp eq i64 %wide.trip.count, %indvars.iv.next
  br i1 %exitcond.not, label %code_block8, label %code_block7

code_block8:                                      ; preds = %code_block7, %select_merge_block5
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: write)
declare void @llvm.memset.p0.i64(ptr writeonly captures(none), i8, i64, i1 immarg) #5

attributes #0 = { mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #1 = { mustprogress nofree norecurse nosync nounwind willreturn memory(none) }
attributes #2 = { mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write) }
attributes #3 = { mustprogress nocallback nocreateundeforpoison nofree nosync nounwind speculatable willreturn memory(none) }
attributes #4 = { nofree norecurse nosync nounwind memory(readwrite, inaccessiblemem: none, target_mem: none) }
attributes #5 = { nocallback nofree nosync nounwind willreturn memory(argmem: write) }
attributes #6 = { builtin }
