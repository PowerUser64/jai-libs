; ModuleID = '-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0, v2.95.5'
source_filename = "-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0, v2.95.5"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@"{\22name\22: \22reverb\22,\22filename\22: \22reverb\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22reverbs.lib\22,\22delays.lib\22,\22maths.lib\22,\22platform.lib\22,\22signals.lib\22,\22filters.lib\22,\22basics.lib\22,\22routes.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 2048532,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 65548,\22meta\22: [ { \22basics.lib/name\22: \22Faust Basic Element Library\22 },{ \22basics.lib/version\22: \221.23.10\22 },{ \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22delays.lib/name\22: \22Faust Delay Library\22 },{ \22delays.lib/version\22: \221.3.4\22 },{ \22filename\22: \22reverb\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/allpass_comb:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/allpass_comb:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/allpass_comb:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22reverb\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 },{ \22reverbs.lib/name\22: \22Faust Reverb Library\22 },{ \22reverbs.lib/version\22: \221.6.2\22 },{ \22routes.lib/hadamard:author\22: \22Remy Muller, revised by Romain Michon\22 },{ \22routes.lib/name\22: \22Faust Signal Routing Library\22 },{ \22routes.lib/version\22: \221.4.1\22 },{ \22signals.lib/name\22: \22Faust Routing Library\22 },{ \22signals.lib/version\22: \221.8.3\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22reverb\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22Pre-delay\22,\22varname\22: \22fHslider5\22,\22shortname\22: \22Pre_delay\22,\22address\22: \22/reverb/Pre-delay\22,\22index\22: 65616,\22meta\22: [{ \220\22: \22\22 },{ \22unit\22: \22ms\22 }],\22init\22: 40,\22min\22: 20,\22max\22: 100,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low crossover\22,\22varname\22: \22fHslider2\22,\22shortname\22: \22Low_crossover\22,\22address\22: \22/reverb/Low_crossover\22,\22index\22: 65560,\22meta\22: [{ \221\22: \22\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 200,\22min\22: 50,\22max\22: 1000,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low decay\22,\22varname\22: \22fHslider4\22,\22shortname\22: \22Low_decay\22,\22address\22: \22/reverb/Low_decay\22,\22index\22: 65592,\22meta\22: [{ \222\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 3,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22Mid decay\22,\22varname\22: \22fHslider1\22,\22shortname\22: \22Mid_decay\22,\22address\22: \22/reverb/Mid_decay\22,\22index\22: 65544,\22meta\22: [{ \223\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 2,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22HF damping\22,\22varname\22: \22fHslider3\22,\22shortname\22: \22HF_damping\22,\22address\22: \22/reverb/HF_damping\22,\22index\22: 65580,\22meta\22: [{ \224\22: \22\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 6000,\22min\22: 1500,\22max\22: 23520,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Mix\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22Mix\22,\22address\22: \22/reverb/Mix\22,\22index\22: 0,\22meta\22: [{ \225\22: \22\22 },{ \22unit\22: \22%\22 }],\22init\22: 25,\22min\22: 0,\22max\22: 100,\22step\22: 1}]}]}" = internal constant [3864 x i8] c"{\22name\22: \22reverb\22,\22filename\22: \22reverb\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22reverbs.lib\22,\22delays.lib\22,\22maths.lib\22,\22platform.lib\22,\22signals.lib\22,\22filters.lib\22,\22basics.lib\22,\22routes.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 2048532,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 65548,\22meta\22: [ { \22basics.lib/name\22: \22Faust Basic Element Library\22 },{ \22basics.lib/version\22: \221.23.10\22 },{ \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22delays.lib/name\22: \22Faust Delay Library\22 },{ \22delays.lib/version\22: \221.3.4\22 },{ \22filename\22: \22reverb\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/allpass_comb:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/allpass_comb:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/allpass_comb:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22reverb\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 },{ \22reverbs.lib/name\22: \22Faust Reverb Library\22 },{ \22reverbs.lib/version\22: \221.6.2\22 },{ \22routes.lib/hadamard:author\22: \22Remy Muller, revised by Romain Michon\22 },{ \22routes.lib/name\22: \22Faust Signal Routing Library\22 },{ \22routes.lib/version\22: \221.4.1\22 },{ \22signals.lib/name\22: \22Faust Routing Library\22 },{ \22signals.lib/version\22: \221.8.3\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22reverb\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22Pre-delay\22,\22varname\22: \22fHslider5\22,\22shortname\22: \22Pre_delay\22,\22address\22: \22/reverb/Pre-delay\22,\22index\22: 65616,\22meta\22: [{ \220\22: \22\22 },{ \22unit\22: \22ms\22 }],\22init\22: 40,\22min\22: 20,\22max\22: 100,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low crossover\22,\22varname\22: \22fHslider2\22,\22shortname\22: \22Low_crossover\22,\22address\22: \22/reverb/Low_crossover\22,\22index\22: 65560,\22meta\22: [{ \221\22: \22\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 200,\22min\22: 50,\22max\22: 1000,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low decay\22,\22varname\22: \22fHslider4\22,\22shortname\22: \22Low_decay\22,\22address\22: \22/reverb/Low_decay\22,\22index\22: 65592,\22meta\22: [{ \222\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 3,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22Mid decay\22,\22varname\22: \22fHslider1\22,\22shortname\22: \22Mid_decay\22,\22address\22: \22/reverb/Mid_decay\22,\22index\22: 65544,\22meta\22: [{ \223\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 2,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22HF damping\22,\22varname\22: \22fHslider3\22,\22shortname\22: \22HF_damping\22,\22address\22: \22/reverb/HF_damping\22,\22index\22: 65580,\22meta\22: [{ \224\22: \22\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 6000,\22min\22: 1500,\22max\22: 23520,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Mix\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22Mix\22,\22address\22: \22/reverb/Mix\22,\22index\22: 0,\22meta\22: [{ \225\22: \22\22 },{ \22unit\22: \22%\22 }],\22init\22: 25,\22min\22: 0,\22max\22: 100,\22step\22: 1}]}]}\00"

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
  ret ptr @"{\22name\22: \22reverb\22,\22filename\22: \22reverb\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22reverbs.lib\22,\22delays.lib\22,\22maths.lib\22,\22platform.lib\22,\22signals.lib\22,\22filters.lib\22,\22basics.lib\22,\22routes.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 2048532,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 65548,\22meta\22: [ { \22basics.lib/name\22: \22Faust Basic Element Library\22 },{ \22basics.lib/version\22: \221.23.10\22 },{ \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn reverb -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22delays.lib/name\22: \22Faust Delay Library\22 },{ \22delays.lib/version\22: \221.3.4\22 },{ \22filename\22: \22reverb\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/allpass_comb:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/allpass_comb:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/allpass_comb:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22reverb\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 },{ \22reverbs.lib/name\22: \22Faust Reverb Library\22 },{ \22reverbs.lib/version\22: \221.6.2\22 },{ \22routes.lib/hadamard:author\22: \22Remy Muller, revised by Romain Michon\22 },{ \22routes.lib/name\22: \22Faust Signal Routing Library\22 },{ \22routes.lib/version\22: \221.4.1\22 },{ \22signals.lib/name\22: \22Faust Routing Library\22 },{ \22signals.lib/version\22: \221.8.3\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22reverb\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22Pre-delay\22,\22varname\22: \22fHslider5\22,\22shortname\22: \22Pre_delay\22,\22address\22: \22/reverb/Pre-delay\22,\22index\22: 65616,\22meta\22: [{ \220\22: \22\22 },{ \22unit\22: \22ms\22 }],\22init\22: 40,\22min\22: 20,\22max\22: 100,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low crossover\22,\22varname\22: \22fHslider2\22,\22shortname\22: \22Low_crossover\22,\22address\22: \22/reverb/Low_crossover\22,\22index\22: 65560,\22meta\22: [{ \221\22: \22\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 200,\22min\22: 50,\22max\22: 1000,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Low decay\22,\22varname\22: \22fHslider4\22,\22shortname\22: \22Low_decay\22,\22address\22: \22/reverb/Low_decay\22,\22index\22: 65592,\22meta\22: [{ \222\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 3,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22Mid decay\22,\22varname\22: \22fHslider1\22,\22shortname\22: \22Mid_decay\22,\22address\22: \22/reverb/Mid_decay\22,\22index\22: 65544,\22meta\22: [{ \223\22: \22\22 },{ \22unit\22: \22s\22 }],\22init\22: 2,\22min\22: 1,\22max\22: 8,\22step\22: 0.100000001},{\22type\22: \22hslider\22,\22label\22: \22HF damping\22,\22varname\22: \22fHslider3\22,\22shortname\22: \22HF_damping\22,\22address\22: \22/reverb/HF_damping\22,\22index\22: 65580,\22meta\22: [{ \224\22: \22\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 6000,\22min\22: 1500,\22max\22: 23520,\22step\22: 1},{\22type\22: \22hslider\22,\22label\22: \22Mix\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22Mix\22,\22address\22: \22/reverb/Mix\22,\22index\22: 0,\22meta\22: [{ \225\22: \22\22 },{ \22unit\22: \22%\22 }],\22init\22: 25,\22min\22: 0,\22max\22: 100,\22step\22: 1}]}]}"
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
  %7 = fmul reassoc nnan ninf nsz arcp contract float %6, f0x3C23D70A
  %8 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %7
  %9 = getelementptr inbounds nuw i8, ptr %dsp, i64 65544
  %10 = load float, ptr %9, align 4
  %11 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %10) #6
  %12 = fmul reassoc nnan ninf nsz arcp contract float %6, 5.250000e-03
  %13 = fdiv reassoc nnan ninf nsz arcp contract float %12, %11
  %14 = getelementptr inbounds nuw i8, ptr %dsp, i64 65556
  %15 = load float, ptr %14, align 4
  %16 = getelementptr inbounds nuw i8, ptr %dsp, i64 65560
  %17 = load float, ptr %16, align 4
  %18 = fmul reassoc nnan ninf nsz arcp contract float %17, %15
  %19 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %18, float f0x3FC8A8E9)
  %20 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %19, float 0.000000e+00)
  %21 = tail call reassoc nnan ninf nsz arcp contract float @tanf(float %20) #6
  %22 = fadd reassoc nnan ninf nsz arcp contract float %21, 1.000000e+00
  %23 = fdiv reassoc nnan ninf nsz arcp contract float %21, %22
  %24 = fmul reassoc nnan ninf nsz arcp contract float %23, 2.000000e+00
  %25 = getelementptr inbounds nuw i8, ptr %dsp, i64 65576
  %26 = load float, ptr %25, align 4
  %27 = fneg reassoc nnan ninf nsz arcp contract float %26
  %28 = fdiv reassoc nnan ninf nsz arcp contract float %27, %10
  %29 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %28) #6
  %30 = fmul reassoc nnan ninf nsz arcp contract float %29, %29
  %31 = getelementptr inbounds nuw i8, ptr %dsp, i64 65580
  %32 = load float, ptr %31, align 4
  %33 = getelementptr inbounds nuw i8, ptr %dsp, i64 65584
  %34 = load float, ptr %33, align 4
  %35 = fcmp reassoc nnan ninf nsz arcp contract ogt float %32, %34
  br i1 %35, label %select_merge_block, label %select_else_block

select_else_block:                                ; preds = %entry_block
  %36 = getelementptr inbounds nuw i8, ptr %dsp, i64 65588
  %37 = load float, ptr %36, align 4
  %38 = fmul reassoc nnan ninf nsz arcp contract float %37, %32
  %39 = tail call reassoc nnan ninf nsz arcp contract float @cosf(float %38) #6
  br label %select_merge_block

select_merge_block:                               ; preds = %entry_block, %select_else_block
  %select_res.0 = phi float [ %39, %select_else_block ], [ -1.000000e+00, %entry_block ]
  %40 = fmul reassoc nnan ninf nsz arcp contract float %select_res.0, %30
  %41 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %40
  %42 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %30
  %43 = fdiv reassoc nnan ninf nsz arcp contract float %41, %42
  %44 = fmul reassoc nnan ninf nsz arcp contract float %41, %41
  %45 = fmul reassoc nnan ninf nsz arcp contract float %42, %42
  %46 = fdiv reassoc nnan ninf nsz arcp contract float %44, %45
  %47 = fadd reassoc nnan ninf nsz arcp contract float %46, -1.000000e+00
  %48 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %47, float 0.000000e+00)
  %49 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %48) #6
  %50 = fsub reassoc nnan ninf nsz arcp contract float %43, %49
  %51 = getelementptr inbounds nuw i8, ptr %dsp, i64 65592
  %52 = load float, ptr %51, align 4
  %53 = fdiv reassoc nnan ninf nsz arcp contract float %27, %52
  %54 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %53) #6
  %55 = fdiv reassoc nnan ninf nsz arcp contract float %54, %29
  %56 = fadd reassoc nnan ninf nsz arcp contract float %55, -1.000000e+00
  %57 = getelementptr inbounds nuw i8, ptr %dsp, i64 65612
  %58 = load float, ptr %57, align 4
  %59 = getelementptr inbounds nuw i8, ptr %dsp, i64 65616
  %60 = load float, ptr %59, align 4
  %61 = fadd reassoc nnan ninf nsz arcp contract float %60, -2.000000e+01
  %62 = fmul reassoc nnan ninf nsz arcp contract float %61, %58
  %63 = fadd reassoc nnan ninf nsz arcp contract float %62, 5.000000e-01
  %64 = tail call reassoc nnan ninf nsz arcp contract float @floorf(float %63) #6
  %65 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %64, float 0.000000e+00)
  %66 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %65, float 3.276800e+04)
  %67 = fptosi float %66 to i32
  %68 = getelementptr inbounds nuw i8, ptr %dsp, i64 213108
  %69 = load float, ptr %68, align 4
  %70 = fneg reassoc nnan ninf nsz arcp contract float %69
  %71 = fdiv reassoc nnan ninf nsz arcp contract float %70, %10
  %72 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %71) #6
  %73 = fmul reassoc nnan ninf nsz arcp contract float %72, %72
  %74 = fmul reassoc nnan ninf nsz arcp contract float %73, %select_res.0
  %75 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %74
  %76 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %73
  %77 = fdiv reassoc nnan ninf nsz arcp contract float %75, %76
  %78 = fmul reassoc nnan ninf nsz arcp contract float %75, %75
  %79 = fmul reassoc nnan ninf nsz arcp contract float %76, %76
  %80 = fdiv reassoc nnan ninf nsz arcp contract float %78, %79
  %81 = fadd reassoc nnan ninf nsz arcp contract float %80, -1.000000e+00
  %82 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %81, float 0.000000e+00)
  %83 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %82) #6
  %84 = fsub reassoc nnan ninf nsz arcp contract float %77, %83
  %85 = fdiv reassoc nnan ninf nsz arcp contract float %70, %52
  %86 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %85) #6
  %87 = fdiv reassoc nnan ninf nsz arcp contract float %86, %72
  %88 = fadd reassoc nnan ninf nsz arcp contract float %87, -1.000000e+00
  %89 = getelementptr inbounds nuw i8, ptr %dsp, i64 573608
  %90 = load float, ptr %89, align 4
  %91 = fneg reassoc nnan ninf nsz arcp contract float %90
  %92 = fdiv reassoc nnan ninf nsz arcp contract float %91, %10
  %93 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %92) #6
  %94 = fmul reassoc nnan ninf nsz arcp contract float %93, %93
  %95 = fmul reassoc nnan ninf nsz arcp contract float %94, %select_res.0
  %96 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %95
  %97 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %94
  %98 = fdiv reassoc nnan ninf nsz arcp contract float %96, %97
  %99 = fmul reassoc nnan ninf nsz arcp contract float %96, %96
  %100 = fmul reassoc nnan ninf nsz arcp contract float %97, %97
  %101 = fdiv reassoc nnan ninf nsz arcp contract float %99, %100
  %102 = fadd reassoc nnan ninf nsz arcp contract float %101, -1.000000e+00
  %103 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %102, float 0.000000e+00)
  %104 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %103) #6
  %105 = fsub reassoc nnan ninf nsz arcp contract float %98, %104
  %106 = fdiv reassoc nnan ninf nsz arcp contract float %91, %52
  %107 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %106) #6
  %108 = fdiv reassoc nnan ninf nsz arcp contract float %107, %93
  %109 = fadd reassoc nnan ninf nsz arcp contract float %108, -1.000000e+00
  %110 = getelementptr inbounds nuw i8, ptr %dsp, i64 737500
  %111 = load float, ptr %110, align 4
  %112 = fneg reassoc nnan ninf nsz arcp contract float %111
  %113 = fdiv reassoc nnan ninf nsz arcp contract float %112, %10
  %114 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %113) #6
  %115 = fmul reassoc nnan ninf nsz arcp contract float %114, %114
  %116 = fmul reassoc nnan ninf nsz arcp contract float %115, %select_res.0
  %117 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %116
  %118 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %115
  %119 = fdiv reassoc nnan ninf nsz arcp contract float %117, %118
  %120 = fmul reassoc nnan ninf nsz arcp contract float %117, %117
  %121 = fmul reassoc nnan ninf nsz arcp contract float %118, %118
  %122 = fdiv reassoc nnan ninf nsz arcp contract float %120, %121
  %123 = fadd reassoc nnan ninf nsz arcp contract float %122, -1.000000e+00
  %124 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %123, float 0.000000e+00)
  %125 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %124) #6
  %126 = fsub reassoc nnan ninf nsz arcp contract float %119, %125
  %127 = fdiv reassoc nnan ninf nsz arcp contract float %112, %52
  %128 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %127) #6
  %129 = fdiv reassoc nnan ninf nsz arcp contract float %128, %114
  %130 = fadd reassoc nnan ninf nsz arcp contract float %129, -1.000000e+00
  %131 = getelementptr inbounds nuw i8, ptr %dsp, i64 885008
  %132 = load float, ptr %131, align 4
  %133 = fneg reassoc nnan ninf nsz arcp contract float %132
  %134 = fdiv reassoc nnan ninf nsz arcp contract float %133, %10
  %135 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %134) #6
  %136 = fmul reassoc nnan ninf nsz arcp contract float %135, %135
  %137 = fmul reassoc nnan ninf nsz arcp contract float %136, %select_res.0
  %138 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %137
  %139 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %136
  %140 = fdiv reassoc nnan ninf nsz arcp contract float %138, %139
  %141 = fmul reassoc nnan ninf nsz arcp contract float %138, %138
  %142 = fmul reassoc nnan ninf nsz arcp contract float %139, %139
  %143 = fdiv reassoc nnan ninf nsz arcp contract float %141, %142
  %144 = fadd reassoc nnan ninf nsz arcp contract float %143, -1.000000e+00
  %145 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %144, float 0.000000e+00)
  %146 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %145) #6
  %147 = fsub reassoc nnan ninf nsz arcp contract float %140, %146
  %148 = fdiv reassoc nnan ninf nsz arcp contract float %133, %52
  %149 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %148) #6
  %150 = fdiv reassoc nnan ninf nsz arcp contract float %149, %135
  %151 = fadd reassoc nnan ninf nsz arcp contract float %150, -1.000000e+00
  %152 = getelementptr inbounds nuw i8, ptr %dsp, i64 1179972
  %153 = load float, ptr %152, align 4
  %154 = fneg reassoc nnan ninf nsz arcp contract float %153
  %155 = fdiv reassoc nnan ninf nsz arcp contract float %154, %10
  %156 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %155) #6
  %157 = fmul reassoc nnan ninf nsz arcp contract float %156, %156
  %158 = fmul reassoc nnan ninf nsz arcp contract float %157, %select_res.0
  %159 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %158
  %160 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %157
  %161 = fdiv reassoc nnan ninf nsz arcp contract float %159, %160
  %162 = fmul reassoc nnan ninf nsz arcp contract float %159, %159
  %163 = fmul reassoc nnan ninf nsz arcp contract float %160, %160
  %164 = fdiv reassoc nnan ninf nsz arcp contract float %162, %163
  %165 = fadd reassoc nnan ninf nsz arcp contract float %164, -1.000000e+00
  %166 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %165, float 0.000000e+00)
  %167 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %166) #6
  %168 = fsub reassoc nnan ninf nsz arcp contract float %161, %167
  %169 = fdiv reassoc nnan ninf nsz arcp contract float %154, %52
  %170 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %169) #6
  %171 = fdiv reassoc nnan ninf nsz arcp contract float %170, %156
  %172 = fadd reassoc nnan ninf nsz arcp contract float %171, -1.000000e+00
  %173 = getelementptr inbounds nuw i8, ptr %dsp, i64 1474936
  %174 = load float, ptr %173, align 4
  %175 = fneg reassoc nnan ninf nsz arcp contract float %174
  %176 = fdiv reassoc nnan ninf nsz arcp contract float %175, %10
  %177 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %176) #6
  %178 = fmul reassoc nnan ninf nsz arcp contract float %177, %177
  %179 = fmul reassoc nnan ninf nsz arcp contract float %178, %select_res.0
  %180 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %179
  %181 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %178
  %182 = fdiv reassoc nnan ninf nsz arcp contract float %180, %181
  %183 = fmul reassoc nnan ninf nsz arcp contract float %180, %180
  %184 = fmul reassoc nnan ninf nsz arcp contract float %181, %181
  %185 = fdiv reassoc nnan ninf nsz arcp contract float %183, %184
  %186 = fadd reassoc nnan ninf nsz arcp contract float %185, -1.000000e+00
  %187 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %186, float 0.000000e+00)
  %188 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %187) #6
  %189 = fsub reassoc nnan ninf nsz arcp contract float %182, %188
  %190 = fdiv reassoc nnan ninf nsz arcp contract float %175, %52
  %191 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %190) #6
  %192 = fdiv reassoc nnan ninf nsz arcp contract float %191, %177
  %193 = fadd reassoc nnan ninf nsz arcp contract float %192, -1.000000e+00
  %194 = getelementptr inbounds nuw i8, ptr %dsp, i64 1769900
  %195 = load float, ptr %194, align 4
  %196 = fneg reassoc nnan ninf nsz arcp contract float %195
  %197 = fdiv reassoc nnan ninf nsz arcp contract float %196, %10
  %198 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %197) #6
  %199 = fmul reassoc nnan ninf nsz arcp contract float %198, %198
  %200 = fmul reassoc nnan ninf nsz arcp contract float %199, %select_res.0
  %201 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %200
  %202 = fsub reassoc nnan ninf nsz arcp contract float 1.000000e+00, %199
  %203 = fdiv reassoc nnan ninf nsz arcp contract float %201, %202
  %204 = fmul reassoc nnan ninf nsz arcp contract float %201, %201
  %205 = fmul reassoc nnan ninf nsz arcp contract float %202, %202
  %206 = fdiv reassoc nnan ninf nsz arcp contract float %204, %205
  %207 = fadd reassoc nnan ninf nsz arcp contract float %206, -1.000000e+00
  %208 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %207, float 0.000000e+00)
  %209 = tail call reassoc nnan ninf nsz arcp contract float @sqrtf(float %208) #6
  %210 = fsub reassoc nnan ninf nsz arcp contract float %203, %209
  %211 = fdiv reassoc nnan ninf nsz arcp contract float %196, %52
  %212 = tail call reassoc nnan ninf nsz arcp contract float @expf(float %211) #6
  %213 = fdiv reassoc nnan ninf nsz arcp contract float %212, %198
  %214 = fadd reassoc nnan ninf nsz arcp contract float %213, -1.000000e+00
  %215 = icmp sgt i32 %count, 0
  br i1 %215, label %code_block3.lr.ph, label %code_block4

code_block3.lr.ph:                                ; preds = %select_merge_block
  %216 = getelementptr inbounds nuw i8, ptr %dsp, i64 4
  %217 = getelementptr inbounds nuw i8, ptr %dsp, i64 2048472
  %218 = getelementptr inbounds nuw i8, ptr %dsp, i64 65568
  %219 = getelementptr inbounds nuw i8, ptr %dsp, i64 65608
  %220 = getelementptr inbounds nuw i8, ptr %dsp, i64 65600
  %221 = getelementptr inbounds nuw i8, ptr %dsp, i64 213092
  %222 = getelementptr inbounds nuw i8, ptr %dsp, i64 2048504
  %223 = getelementptr inbounds nuw i8, ptr %dsp, i64 213100
  %224 = getelementptr inbounds nuw i8, ptr %dsp, i64 213124
  %225 = getelementptr inbounds nuw i8, ptr %dsp, i64 213116
  %226 = getelementptr inbounds nuw i8, ptr %dsp, i64 573592
  %wide.trip.count = zext nneg i32 %count to i64
  %.pre = load i32, ptr %216, align 4
  %.pre270 = load float, ptr %217, align 4
  %.pre271 = load float, ptr %218, align 4
  %.pre272 = load float, ptr %219, align 4
  %.pre273 = load float, ptr %220, align 4
  %.pre274 = load float, ptr %221, align 4
  %.pre275 = load float, ptr %222, align 4
  %.pre276 = load float, ptr %223, align 4
  %.pre277 = load float, ptr %224, align 4
  %.pre278 = load float, ptr %225, align 4
  %.pre279 = load float, ptr %226, align 4
  br label %code_block3

code_block3:                                      ; preds = %code_block3.lr.ph, %code_block3
  %227 = phi float [ %.pre279, %code_block3.lr.ph ], [ %607, %code_block3 ]
  %228 = phi float [ %.pre278, %code_block3.lr.ph ], [ %605, %code_block3 ]
  %229 = phi float [ %.pre277, %code_block3.lr.ph ], [ %606, %code_block3 ]
  %230 = phi float [ %.pre276, %code_block3.lr.ph ], [ %604, %code_block3 ]
  %231 = phi float [ %.pre275, %code_block3.lr.ph ], [ %636, %code_block3 ]
  %232 = phi float [ %.pre274, %code_block3.lr.ph ], [ %603, %code_block3 ]
  %233 = phi float [ %.pre273, %code_block3.lr.ph ], [ %601, %code_block3 ]
  %234 = phi float [ %.pre272, %code_block3.lr.ph ], [ %602, %code_block3 ]
  %235 = phi float [ %.pre271, %code_block3.lr.ph ], [ %600, %code_block3 ]
  %236 = phi float [ %.pre270, %code_block3.lr.ph ], [ %632, %code_block3 ]
  %237 = phi i32 [ %.pre, %code_block3.lr.ph ], [ %599, %code_block3 ]
  %indvars.iv = phi i64 [ 0, %code_block3.lr.ph ], [ %indvars.iv.next, %code_block3 ]
  %238 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep282 = getelementptr i8, ptr %0, i64 %238
  %239 = load float, ptr %scevgep282, align 4
  %240 = and i32 %237, 16383
  %241 = zext nneg i32 %240 to i64
  %sunkaddr = mul i64 %241, 4
  %sunkaddr283 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr
  %sunkaddr284 = getelementptr inbounds i8, ptr %sunkaddr283, i64 8
  store float %239, ptr %sunkaddr284, align 4
  %242 = fsub reassoc nnan ninf nsz arcp contract float %236, %235
  %243 = fmul reassoc nnan ninf nsz arcp contract float %242, %24
  %244 = fadd reassoc nnan ninf nsz arcp contract float %243, %235
  %sunkaddr285 = getelementptr inbounds i8, ptr %dsp, i64 65564
  store float %244, ptr %sunkaddr285, align 4
  %245 = fmul reassoc nnan ninf nsz arcp contract float %242, %23
  %246 = fadd reassoc nnan ninf nsz arcp contract float %245, %235
  %247 = fmul reassoc nnan ninf nsz arcp contract float %246, %56
  %248 = fadd reassoc nnan ninf nsz arcp contract float %247, %236
  %249 = fmul reassoc nnan ninf nsz arcp contract float %248, %29
  %sunkaddr286 = getelementptr inbounds i8, ptr %dsp, i64 65596
  store float %249, ptr %sunkaddr286, align 4
  %250 = fadd reassoc nnan ninf nsz arcp contract float %233, %234
  %251 = fsub reassoc nnan ninf nsz arcp contract float %250, %249
  %252 = fmul reassoc nnan ninf nsz arcp contract float %251, %50
  %sunkaddr287 = getelementptr inbounds i8, ptr %dsp, i64 65604
  store float %252, ptr %sunkaddr287, align 4
  %253 = sub i32 %237, %67
  %254 = and i32 %253, 16383
  %255 = zext nneg i32 %254 to i64
  %sunkaddr288 = mul i64 %255, 4
  %sunkaddr289 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr288
  %sunkaddr290 = getelementptr inbounds i8, ptr %sunkaddr289, i64 8
  %256 = load float, ptr %sunkaddr290, align 4
  %257 = fmul reassoc nnan ninf nsz arcp contract float %256, 3.000000e-01
  %258 = and i32 %237, 32767
  %259 = zext nneg i32 %258 to i64
  %260 = fadd reassoc nnan ninf nsz arcp contract float %252, %249
  %261 = fmul reassoc nnan ninf nsz arcp contract float %260, f0x3EB504F3
  %262 = fadd reassoc nnan ninf nsz arcp contract float %261, f0x1E3CE508
  %sunkaddr291 = mul i64 %259, 4
  %sunkaddr292 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr291
  %sunkaddr293 = getelementptr inbounds i8, ptr %sunkaddr292, i64 65620
  store float %262, ptr %sunkaddr293, align 4
  %263 = fmul reassoc nnan ninf nsz arcp contract float %232, 6.000000e-01
  %264 = fsub reassoc nnan ninf nsz arcp contract float %257, %263
  %sunkaddr294 = getelementptr inbounds i8, ptr %dsp, i64 196696
  %265 = load i32, ptr %sunkaddr294, align 4
  %266 = sub i32 %237, %265
  %267 = and i32 %266, 32767
  %268 = zext nneg i32 %267 to i64
  %sunkaddr295 = mul i64 %268, 4
  %sunkaddr296 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr295
  %sunkaddr297 = getelementptr inbounds i8, ptr %sunkaddr296, i64 65620
  %269 = load float, ptr %sunkaddr297, align 4
  %270 = fadd reassoc nnan ninf nsz arcp contract float %264, %269
  %271 = and i32 %237, 4095
  %272 = zext nneg i32 %271 to i64
  %sunkaddr298 = mul i64 %272, 4
  %sunkaddr299 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr298
  %sunkaddr300 = getelementptr inbounds i8, ptr %sunkaddr299, i64 196700
  store float %270, ptr %sunkaddr300, align 4
  %sunkaddr301 = getelementptr inbounds i8, ptr %dsp, i64 213084
  %273 = load i32, ptr %sunkaddr301, align 4
  %274 = sub i32 %237, %273
  %275 = and i32 %274, 4095
  %276 = zext nneg i32 %275 to i64
  %sunkaddr302 = mul i64 %276, 4
  %sunkaddr303 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr302
  %sunkaddr304 = getelementptr inbounds i8, ptr %sunkaddr303, i64 196700
  %277 = load float, ptr %sunkaddr304, align 4
  %sunkaddr305 = getelementptr inbounds i8, ptr %dsp, i64 213088
  store float %277, ptr %sunkaddr305, align 4
  %278 = fmul reassoc nnan ninf nsz arcp contract float %270, 6.000000e-01
  %279 = fsub reassoc nnan ninf nsz arcp contract float %231, %230
  %280 = fmul reassoc nnan ninf nsz arcp contract float %279, %24
  %281 = fadd reassoc nnan ninf nsz arcp contract float %280, %230
  %sunkaddr306 = getelementptr inbounds i8, ptr %dsp, i64 213096
  store float %281, ptr %sunkaddr306, align 4
  %282 = fmul reassoc nnan ninf nsz arcp contract float %279, %23
  %283 = fadd reassoc nnan ninf nsz arcp contract float %282, %230
  %284 = fmul reassoc nnan ninf nsz arcp contract float %283, %88
  %285 = fadd reassoc nnan ninf nsz arcp contract float %284, %231
  %286 = fmul reassoc nnan ninf nsz arcp contract float %285, %72
  %sunkaddr307 = getelementptr inbounds i8, ptr %dsp, i64 213112
  store float %286, ptr %sunkaddr307, align 4
  %287 = fadd reassoc nnan ninf nsz arcp contract float %228, %229
  %288 = fsub reassoc nnan ninf nsz arcp contract float %287, %286
  %289 = fmul reassoc nnan ninf nsz arcp contract float %288, %84
  %sunkaddr308 = getelementptr inbounds i8, ptr %dsp, i64 213120
  store float %289, ptr %sunkaddr308, align 4
  %290 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep281 = getelementptr i8, ptr %2, i64 %290
  %291 = load float, ptr %scevgep281, align 4
  %sunkaddr309 = mul i64 %241, 4
  %sunkaddr310 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr309
  %sunkaddr311 = getelementptr inbounds i8, ptr %sunkaddr310, i64 213128
  store float %291, ptr %sunkaddr311, align 4
  %sunkaddr312 = mul i64 %255, 4
  %sunkaddr313 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr312
  %sunkaddr314 = getelementptr inbounds i8, ptr %sunkaddr313, i64 213128
  %292 = load float, ptr %sunkaddr314, align 4
  %293 = fmul reassoc nnan ninf nsz arcp contract float %292, 3.000000e-01
  %294 = and i32 %237, 65535
  %295 = zext nneg i32 %294 to i64
  %296 = fadd reassoc nnan ninf nsz arcp contract float %289, %286
  %297 = fmul reassoc nnan ninf nsz arcp contract float %296, f0x3EB504F3
  %298 = fadd reassoc nnan ninf nsz arcp contract float %297, f0x1E3CE508
  %sunkaddr315 = mul i64 %295, 4
  %sunkaddr316 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr315
  %sunkaddr317 = getelementptr inbounds i8, ptr %sunkaddr316, i64 278664
  store float %298, ptr %sunkaddr317, align 4
  %299 = fmul reassoc nnan ninf nsz arcp contract float %227, 6.000000e-01
  %300 = fsub reassoc nnan ninf nsz arcp contract float %293, %299
  %sunkaddr318 = getelementptr inbounds i8, ptr %dsp, i64 540812
  %301 = load i32, ptr %sunkaddr318, align 4
  %302 = sub i32 %237, %301
  %303 = and i32 %302, 65535
  %304 = zext nneg i32 %303 to i64
  %sunkaddr319 = mul i64 %304, 4
  %sunkaddr320 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr319
  %sunkaddr321 = getelementptr inbounds i8, ptr %sunkaddr320, i64 278664
  %305 = load float, ptr %sunkaddr321, align 4
  %306 = fadd reassoc nnan ninf nsz arcp contract float %300, %305
  %307 = and i32 %237, 8191
  %308 = zext nneg i32 %307 to i64
  %sunkaddr322 = mul i64 %308, 4
  %sunkaddr323 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr322
  %sunkaddr324 = getelementptr inbounds i8, ptr %sunkaddr323, i64 540816
  store float %306, ptr %sunkaddr324, align 4
  %sunkaddr325 = getelementptr inbounds i8, ptr %dsp, i64 573584
  %309 = load i32, ptr %sunkaddr325, align 4
  %310 = sub i32 %237, %309
  %311 = and i32 %310, 8191
  %312 = zext nneg i32 %311 to i64
  %sunkaddr326 = mul i64 %312, 4
  %sunkaddr327 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr326
  %sunkaddr328 = getelementptr inbounds i8, ptr %sunkaddr327, i64 540816
  %313 = load float, ptr %sunkaddr328, align 4
  %sunkaddr329 = getelementptr inbounds i8, ptr %dsp, i64 573588
  store float %313, ptr %sunkaddr329, align 4
  %314 = fmul reassoc nnan ninf nsz arcp contract float %306, 6.000000e-01
  %sunkaddr330 = getelementptr inbounds i8, ptr %dsp, i64 2048488
  %315 = load float, ptr %sunkaddr330, align 4
  %sunkaddr331 = getelementptr inbounds i8, ptr %dsp, i64 573600
  %316 = load float, ptr %sunkaddr331, align 4
  %317 = fsub reassoc nnan ninf nsz arcp contract float %315, %316
  %318 = fmul reassoc nnan ninf nsz arcp contract float %317, %24
  %319 = fadd reassoc nnan ninf nsz arcp contract float %318, %316
  %sunkaddr332 = getelementptr inbounds i8, ptr %dsp, i64 573596
  store float %319, ptr %sunkaddr332, align 4
  %320 = fmul reassoc nnan ninf nsz arcp contract float %317, %23
  %321 = fadd reassoc nnan ninf nsz arcp contract float %320, %316
  %322 = fmul reassoc nnan ninf nsz arcp contract float %321, %109
  %323 = fadd reassoc nnan ninf nsz arcp contract float %322, %315
  %324 = fmul reassoc nnan ninf nsz arcp contract float %323, %93
  %sunkaddr333 = getelementptr inbounds i8, ptr %dsp, i64 573612
  store float %324, ptr %sunkaddr333, align 4
  %sunkaddr334 = getelementptr inbounds i8, ptr %dsp, i64 573624
  %325 = load float, ptr %sunkaddr334, align 4
  %sunkaddr335 = getelementptr inbounds i8, ptr %dsp, i64 573616
  %326 = load float, ptr %sunkaddr335, align 4
  %327 = fadd reassoc nnan ninf nsz arcp contract float %326, %325
  %328 = fsub reassoc nnan ninf nsz arcp contract float %327, %324
  %329 = fmul reassoc nnan ninf nsz arcp contract float %328, %105
  %sunkaddr336 = getelementptr inbounds i8, ptr %dsp, i64 573620
  store float %329, ptr %sunkaddr336, align 4
  %330 = fadd reassoc nnan ninf nsz arcp contract float %329, %324
  %331 = fmul reassoc nnan ninf nsz arcp contract float %330, f0x3EB504F3
  %332 = fadd reassoc nnan ninf nsz arcp contract float %331, f0x1E3CE508
  %sunkaddr337 = mul i64 %259, 4
  %sunkaddr338 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr337
  %sunkaddr339 = getelementptr inbounds i8, ptr %sunkaddr338, i64 573628
  store float %332, ptr %sunkaddr339, align 4
  %sunkaddr340 = getelementptr inbounds i8, ptr %dsp, i64 704704
  %333 = load i32, ptr %sunkaddr340, align 4
  %334 = sub i32 %237, %333
  %335 = and i32 %334, 32767
  %336 = zext nneg i32 %335 to i64
  %sunkaddr341 = mul i64 %336, 4
  %sunkaddr342 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr341
  %sunkaddr343 = getelementptr inbounds i8, ptr %sunkaddr342, i64 573628
  %337 = load float, ptr %sunkaddr343, align 4
  %sunkaddr344 = getelementptr inbounds i8, ptr %dsp, i64 737484
  %338 = load float, ptr %sunkaddr344, align 4
  %.neg202 = fmul reassoc nnan ninf nsz arcp contract float %338, -6.000000e-01
  %.neg203 = fsub reassoc nnan ninf nsz arcp contract float %337, %257
  %339 = fadd reassoc nnan ninf nsz arcp contract float %.neg203, %.neg202
  %sunkaddr345 = mul i64 %308, 4
  %sunkaddr346 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr345
  %sunkaddr347 = getelementptr inbounds i8, ptr %sunkaddr346, i64 704708
  store float %339, ptr %sunkaddr347, align 4
  %sunkaddr348 = getelementptr inbounds i8, ptr %dsp, i64 737476
  %340 = load i32, ptr %sunkaddr348, align 4
  %341 = sub i32 %237, %340
  %342 = and i32 %341, 8191
  %343 = zext nneg i32 %342 to i64
  %sunkaddr349 = mul i64 %343, 4
  %sunkaddr350 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr349
  %sunkaddr351 = getelementptr inbounds i8, ptr %sunkaddr350, i64 704708
  %344 = load float, ptr %sunkaddr351, align 4
  %sunkaddr352 = getelementptr inbounds i8, ptr %dsp, i64 737480
  store float %344, ptr %sunkaddr352, align 4
  %345 = fmul reassoc nnan ninf nsz arcp contract float %339, 6.000000e-01
  %sunkaddr353 = getelementptr inbounds i8, ptr %dsp, i64 2048520
  %346 = load float, ptr %sunkaddr353, align 4
  %sunkaddr354 = getelementptr inbounds i8, ptr %dsp, i64 737492
  %347 = load float, ptr %sunkaddr354, align 4
  %348 = fsub reassoc nnan ninf nsz arcp contract float %346, %347
  %349 = fmul reassoc nnan ninf nsz arcp contract float %348, %24
  %350 = fadd reassoc nnan ninf nsz arcp contract float %349, %347
  %sunkaddr355 = getelementptr inbounds i8, ptr %dsp, i64 737488
  store float %350, ptr %sunkaddr355, align 4
  %351 = fmul reassoc nnan ninf nsz arcp contract float %348, %23
  %352 = fadd reassoc nnan ninf nsz arcp contract float %351, %347
  %353 = fmul reassoc nnan ninf nsz arcp contract float %352, %130
  %354 = fadd reassoc nnan ninf nsz arcp contract float %353, %346
  %355 = fmul reassoc nnan ninf nsz arcp contract float %354, %114
  %sunkaddr356 = getelementptr inbounds i8, ptr %dsp, i64 737504
  store float %355, ptr %sunkaddr356, align 4
  %sunkaddr357 = getelementptr inbounds i8, ptr %dsp, i64 737516
  %356 = load float, ptr %sunkaddr357, align 4
  %sunkaddr358 = getelementptr inbounds i8, ptr %dsp, i64 737508
  %357 = load float, ptr %sunkaddr358, align 4
  %358 = fadd reassoc nnan ninf nsz arcp contract float %357, %356
  %359 = fsub reassoc nnan ninf nsz arcp contract float %358, %355
  %360 = fmul reassoc nnan ninf nsz arcp contract float %359, %126
  %sunkaddr359 = getelementptr inbounds i8, ptr %dsp, i64 737512
  store float %360, ptr %sunkaddr359, align 4
  %361 = fadd reassoc nnan ninf nsz arcp contract float %360, %355
  %362 = fmul reassoc nnan ninf nsz arcp contract float %361, f0x3EB504F3
  %363 = fadd reassoc nnan ninf nsz arcp contract float %362, f0x1E3CE508
  %sunkaddr360 = mul i64 %259, 4
  %sunkaddr361 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr360
  %sunkaddr362 = getelementptr inbounds i8, ptr %sunkaddr361, i64 737520
  store float %363, ptr %sunkaddr362, align 4
  %sunkaddr363 = getelementptr inbounds i8, ptr %dsp, i64 868596
  %364 = load i32, ptr %sunkaddr363, align 4
  %365 = sub i32 %237, %364
  %366 = and i32 %365, 32767
  %367 = zext nneg i32 %366 to i64
  %sunkaddr364 = mul i64 %367, 4
  %sunkaddr365 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr364
  %sunkaddr366 = getelementptr inbounds i8, ptr %sunkaddr365, i64 737520
  %368 = load float, ptr %sunkaddr366, align 4
  %sunkaddr367 = getelementptr inbounds i8, ptr %dsp, i64 884992
  %369 = load float, ptr %sunkaddr367, align 4
  %.neg206 = fmul reassoc nnan ninf nsz arcp contract float %369, -6.000000e-01
  %.neg207 = fsub reassoc nnan ninf nsz arcp contract float %368, %293
  %370 = fadd reassoc nnan ninf nsz arcp contract float %.neg207, %.neg206
  %sunkaddr368 = mul i64 %272, 4
  %sunkaddr369 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr368
  %sunkaddr370 = getelementptr inbounds i8, ptr %sunkaddr369, i64 868600
  store float %370, ptr %sunkaddr370, align 4
  %sunkaddr371 = getelementptr inbounds i8, ptr %dsp, i64 884984
  %371 = load i32, ptr %sunkaddr371, align 4
  %372 = sub i32 %237, %371
  %373 = and i32 %372, 4095
  %374 = zext nneg i32 %373 to i64
  %sunkaddr372 = mul i64 %374, 4
  %sunkaddr373 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr372
  %sunkaddr374 = getelementptr inbounds i8, ptr %sunkaddr373, i64 868600
  %375 = load float, ptr %sunkaddr374, align 4
  %sunkaddr375 = getelementptr inbounds i8, ptr %dsp, i64 884988
  store float %375, ptr %sunkaddr375, align 4
  %376 = fmul reassoc nnan ninf nsz arcp contract float %370, 6.000000e-01
  %sunkaddr376 = getelementptr inbounds i8, ptr %dsp, i64 2048480
  %377 = load float, ptr %sunkaddr376, align 4
  %sunkaddr377 = getelementptr inbounds i8, ptr %dsp, i64 885000
  %378 = load float, ptr %sunkaddr377, align 4
  %379 = fsub reassoc nnan ninf nsz arcp contract float %377, %378
  %380 = fmul reassoc nnan ninf nsz arcp contract float %379, %24
  %381 = fadd reassoc nnan ninf nsz arcp contract float %380, %378
  %sunkaddr378 = getelementptr inbounds i8, ptr %dsp, i64 884996
  store float %381, ptr %sunkaddr378, align 4
  %382 = fmul reassoc nnan ninf nsz arcp contract float %379, %23
  %383 = fadd reassoc nnan ninf nsz arcp contract float %382, %378
  %384 = fmul reassoc nnan ninf nsz arcp contract float %383, %151
  %385 = fadd reassoc nnan ninf nsz arcp contract float %384, %377
  %386 = fmul reassoc nnan ninf nsz arcp contract float %385, %135
  %sunkaddr379 = getelementptr inbounds i8, ptr %dsp, i64 885012
  store float %386, ptr %sunkaddr379, align 4
  %sunkaddr380 = getelementptr inbounds i8, ptr %dsp, i64 885024
  %387 = load float, ptr %sunkaddr380, align 4
  %sunkaddr381 = getelementptr inbounds i8, ptr %dsp, i64 885016
  %388 = load float, ptr %sunkaddr381, align 4
  %389 = fadd reassoc nnan ninf nsz arcp contract float %388, %387
  %390 = fsub reassoc nnan ninf nsz arcp contract float %389, %386
  %391 = fmul reassoc nnan ninf nsz arcp contract float %390, %147
  %sunkaddr382 = getelementptr inbounds i8, ptr %dsp, i64 885020
  store float %391, ptr %sunkaddr382, align 4
  %392 = fadd reassoc nnan ninf nsz arcp contract float %391, %386
  %393 = fmul reassoc nnan ninf nsz arcp contract float %392, f0x3EB504F3
  %394 = fadd reassoc nnan ninf nsz arcp contract float %393, f0x1E3CE508
  %sunkaddr383 = mul i64 %295, 4
  %sunkaddr384 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr383
  %sunkaddr385 = getelementptr inbounds i8, ptr %sunkaddr384, i64 885028
  store float %394, ptr %sunkaddr385, align 4
  %sunkaddr386 = getelementptr inbounds i8, ptr %dsp, i64 1179956
  %395 = load float, ptr %sunkaddr386, align 4
  %396 = fmul reassoc nnan ninf nsz arcp contract float %395, 6.000000e-01
  %sunkaddr387 = getelementptr inbounds i8, ptr %dsp, i64 1147176
  %397 = load i32, ptr %sunkaddr387, align 4
  %398 = sub i32 %237, %397
  %399 = and i32 %398, 65535
  %400 = zext nneg i32 %399 to i64
  %sunkaddr388 = mul i64 %400, 4
  %sunkaddr389 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr388
  %sunkaddr390 = getelementptr inbounds i8, ptr %sunkaddr389, i64 885028
  %401 = load float, ptr %sunkaddr390, align 4
  %402 = fadd reassoc nnan ninf nsz arcp contract float %396, %257
  %403 = fadd reassoc nnan ninf nsz arcp contract float %402, %401
  %sunkaddr391 = mul i64 %308, 4
  %sunkaddr392 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr391
  %sunkaddr393 = getelementptr inbounds i8, ptr %sunkaddr392, i64 1147180
  store float %403, ptr %sunkaddr393, align 4
  %sunkaddr394 = getelementptr inbounds i8, ptr %dsp, i64 1179948
  %404 = load i32, ptr %sunkaddr394, align 4
  %405 = sub i32 %237, %404
  %406 = and i32 %405, 8191
  %407 = zext nneg i32 %406 to i64
  %sunkaddr395 = mul i64 %407, 4
  %sunkaddr396 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr395
  %sunkaddr397 = getelementptr inbounds i8, ptr %sunkaddr396, i64 1147180
  %408 = load float, ptr %sunkaddr397, align 4
  %sunkaddr398 = getelementptr inbounds i8, ptr %dsp, i64 1179952
  store float %408, ptr %sunkaddr398, align 4
  %409 = fmul reassoc nnan ninf nsz arcp contract float %403, -6.000000e-01
  %sunkaddr399 = getelementptr inbounds i8, ptr %dsp, i64 2048512
  %410 = load float, ptr %sunkaddr399, align 4
  %sunkaddr400 = getelementptr inbounds i8, ptr %dsp, i64 1179964
  %411 = load float, ptr %sunkaddr400, align 4
  %412 = fsub reassoc nnan ninf nsz arcp contract float %410, %411
  %413 = fmul reassoc nnan ninf nsz arcp contract float %412, %24
  %414 = fadd reassoc nnan ninf nsz arcp contract float %413, %411
  %sunkaddr401 = getelementptr inbounds i8, ptr %dsp, i64 1179960
  store float %414, ptr %sunkaddr401, align 4
  %415 = fmul reassoc nnan ninf nsz arcp contract float %412, %23
  %416 = fadd reassoc nnan ninf nsz arcp contract float %415, %411
  %417 = fmul reassoc nnan ninf nsz arcp contract float %416, %172
  %418 = fadd reassoc nnan ninf nsz arcp contract float %417, %410
  %419 = fmul reassoc nnan ninf nsz arcp contract float %418, %156
  %sunkaddr402 = getelementptr inbounds i8, ptr %dsp, i64 1179976
  store float %419, ptr %sunkaddr402, align 4
  %sunkaddr403 = getelementptr inbounds i8, ptr %dsp, i64 1179988
  %420 = load float, ptr %sunkaddr403, align 4
  %sunkaddr404 = getelementptr inbounds i8, ptr %dsp, i64 1179980
  %421 = load float, ptr %sunkaddr404, align 4
  %422 = fadd reassoc nnan ninf nsz arcp contract float %421, %420
  %423 = fsub reassoc nnan ninf nsz arcp contract float %422, %419
  %424 = fmul reassoc nnan ninf nsz arcp contract float %423, %168
  %sunkaddr405 = getelementptr inbounds i8, ptr %dsp, i64 1179984
  store float %424, ptr %sunkaddr405, align 4
  %425 = fadd reassoc nnan ninf nsz arcp contract float %424, %419
  %426 = fmul reassoc nnan ninf nsz arcp contract float %425, f0x3EB504F3
  %427 = fadd reassoc nnan ninf nsz arcp contract float %426, f0x1E3CE508
  %sunkaddr406 = mul i64 %295, 4
  %sunkaddr407 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr406
  %sunkaddr408 = getelementptr inbounds i8, ptr %sunkaddr407, i64 1179992
  store float %427, ptr %sunkaddr408, align 4
  %sunkaddr409 = getelementptr inbounds i8, ptr %dsp, i64 1474920
  %428 = load float, ptr %sunkaddr409, align 4
  %429 = fmul reassoc nnan ninf nsz arcp contract float %428, 6.000000e-01
  %sunkaddr410 = getelementptr inbounds i8, ptr %dsp, i64 1442140
  %430 = load i32, ptr %sunkaddr410, align 4
  %431 = sub i32 %237, %430
  %432 = and i32 %431, 65535
  %433 = zext nneg i32 %432 to i64
  %sunkaddr411 = mul i64 %433, 4
  %sunkaddr412 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr411
  %sunkaddr413 = getelementptr inbounds i8, ptr %sunkaddr412, i64 1179992
  %434 = load float, ptr %sunkaddr413, align 4
  %435 = fadd reassoc nnan ninf nsz arcp contract float %429, %293
  %436 = fadd reassoc nnan ninf nsz arcp contract float %435, %434
  %sunkaddr414 = mul i64 %308, 4
  %sunkaddr415 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr414
  %sunkaddr416 = getelementptr inbounds i8, ptr %sunkaddr415, i64 1442144
  store float %436, ptr %sunkaddr416, align 4
  %sunkaddr417 = getelementptr inbounds i8, ptr %dsp, i64 1474912
  %437 = load i32, ptr %sunkaddr417, align 4
  %438 = sub i32 %237, %437
  %439 = and i32 %438, 8191
  %440 = zext nneg i32 %439 to i64
  %sunkaddr418 = mul i64 %440, 4
  %sunkaddr419 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr418
  %sunkaddr420 = getelementptr inbounds i8, ptr %sunkaddr419, i64 1442144
  %441 = load float, ptr %sunkaddr420, align 4
  %sunkaddr421 = getelementptr inbounds i8, ptr %dsp, i64 1474916
  store float %441, ptr %sunkaddr421, align 4
  %442 = fmul reassoc nnan ninf nsz arcp contract float %436, -6.000000e-01
  %sunkaddr422 = getelementptr inbounds i8, ptr %dsp, i64 2048496
  %443 = load float, ptr %sunkaddr422, align 4
  %sunkaddr423 = getelementptr inbounds i8, ptr %dsp, i64 1474928
  %444 = load float, ptr %sunkaddr423, align 4
  %445 = fsub reassoc nnan ninf nsz arcp contract float %443, %444
  %446 = fmul reassoc nnan ninf nsz arcp contract float %445, %24
  %447 = fadd reassoc nnan ninf nsz arcp contract float %446, %444
  %sunkaddr424 = getelementptr inbounds i8, ptr %dsp, i64 1474924
  store float %447, ptr %sunkaddr424, align 4
  %448 = fmul reassoc nnan ninf nsz arcp contract float %445, %23
  %449 = fadd reassoc nnan ninf nsz arcp contract float %448, %444
  %450 = fmul reassoc nnan ninf nsz arcp contract float %449, %193
  %451 = fadd reassoc nnan ninf nsz arcp contract float %450, %443
  %452 = fmul reassoc nnan ninf nsz arcp contract float %451, %177
  %sunkaddr425 = getelementptr inbounds i8, ptr %dsp, i64 1474940
  store float %452, ptr %sunkaddr425, align 4
  %sunkaddr426 = getelementptr inbounds i8, ptr %dsp, i64 1474952
  %453 = load float, ptr %sunkaddr426, align 4
  %sunkaddr427 = getelementptr inbounds i8, ptr %dsp, i64 1474944
  %454 = load float, ptr %sunkaddr427, align 4
  %455 = fadd reassoc nnan ninf nsz arcp contract float %454, %453
  %456 = fsub reassoc nnan ninf nsz arcp contract float %455, %452
  %457 = fmul reassoc nnan ninf nsz arcp contract float %456, %189
  %sunkaddr428 = getelementptr inbounds i8, ptr %dsp, i64 1474948
  store float %457, ptr %sunkaddr428, align 4
  %458 = fadd reassoc nnan ninf nsz arcp contract float %457, %452
  %459 = fmul reassoc nnan ninf nsz arcp contract float %458, f0x3EB504F3
  %460 = fadd reassoc nnan ninf nsz arcp contract float %459, f0x1E3CE508
  %sunkaddr429 = mul i64 %295, 4
  %sunkaddr430 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr429
  %sunkaddr431 = getelementptr inbounds i8, ptr %sunkaddr430, i64 1474956
  store float %460, ptr %sunkaddr431, align 4
  %sunkaddr432 = getelementptr inbounds i8, ptr %dsp, i64 1769884
  %461 = load float, ptr %sunkaddr432, align 4
  %462 = fmul reassoc nnan ninf nsz arcp contract float %461, 6.000000e-01
  %sunkaddr433 = getelementptr inbounds i8, ptr %dsp, i64 1737104
  %463 = load i32, ptr %sunkaddr433, align 4
  %464 = sub i32 %237, %463
  %465 = and i32 %464, 65535
  %466 = zext nneg i32 %465 to i64
  %sunkaddr434 = mul i64 %466, 4
  %sunkaddr435 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr434
  %sunkaddr436 = getelementptr inbounds i8, ptr %sunkaddr435, i64 1474956
  %467 = load float, ptr %sunkaddr436, align 4
  %468 = fadd reassoc nnan ninf nsz arcp contract float %467, %462
  %469 = fsub reassoc nnan ninf nsz arcp contract float %468, %257
  %sunkaddr437 = mul i64 %308, 4
  %sunkaddr438 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr437
  %sunkaddr439 = getelementptr inbounds i8, ptr %sunkaddr438, i64 1737108
  store float %469, ptr %sunkaddr439, align 4
  %sunkaddr440 = getelementptr inbounds i8, ptr %dsp, i64 1769876
  %470 = load i32, ptr %sunkaddr440, align 4
  %471 = sub i32 %237, %470
  %472 = and i32 %471, 8191
  %473 = zext nneg i32 %472 to i64
  %sunkaddr441 = mul i64 %473, 4
  %sunkaddr442 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr441
  %sunkaddr443 = getelementptr inbounds i8, ptr %sunkaddr442, i64 1737108
  %474 = load float, ptr %sunkaddr443, align 4
  %sunkaddr444 = getelementptr inbounds i8, ptr %dsp, i64 1769880
  store float %474, ptr %sunkaddr444, align 4
  %475 = fsub reassoc nnan ninf nsz arcp contract float %257, %468
  %476 = fmul reassoc nnan ninf nsz arcp contract float %475, 6.000000e-01
  %sunkaddr445 = getelementptr inbounds i8, ptr %dsp, i64 2048528
  %477 = load float, ptr %sunkaddr445, align 4
  %sunkaddr446 = getelementptr inbounds i8, ptr %dsp, i64 1769892
  %478 = load float, ptr %sunkaddr446, align 4
  %479 = fsub reassoc nnan ninf nsz arcp contract float %477, %478
  %480 = fmul reassoc nnan ninf nsz arcp contract float %479, %24
  %481 = fadd reassoc nnan ninf nsz arcp contract float %480, %478
  %sunkaddr447 = getelementptr inbounds i8, ptr %dsp, i64 1769888
  store float %481, ptr %sunkaddr447, align 4
  %482 = fmul reassoc nnan ninf nsz arcp contract float %479, %23
  %483 = fadd reassoc nnan ninf nsz arcp contract float %482, %478
  %484 = fmul reassoc nnan ninf nsz arcp contract float %483, %214
  %485 = fadd reassoc nnan ninf nsz arcp contract float %484, %477
  %486 = fmul reassoc nnan ninf nsz arcp contract float %485, %198
  %sunkaddr448 = getelementptr inbounds i8, ptr %dsp, i64 1769904
  store float %486, ptr %sunkaddr448, align 4
  %sunkaddr449 = getelementptr inbounds i8, ptr %dsp, i64 1769916
  %487 = load float, ptr %sunkaddr449, align 4
  %sunkaddr450 = getelementptr inbounds i8, ptr %dsp, i64 1769908
  %488 = load float, ptr %sunkaddr450, align 4
  %489 = fadd reassoc nnan ninf nsz arcp contract float %488, %487
  %490 = fsub reassoc nnan ninf nsz arcp contract float %489, %486
  %491 = fmul reassoc nnan ninf nsz arcp contract float %490, %210
  %sunkaddr451 = getelementptr inbounds i8, ptr %dsp, i64 1769912
  store float %491, ptr %sunkaddr451, align 4
  %492 = fadd reassoc nnan ninf nsz arcp contract float %491, %486
  %493 = fmul reassoc nnan ninf nsz arcp contract float %492, f0x3EB504F3
  %494 = fadd reassoc nnan ninf nsz arcp contract float %493, f0x1E3CE508
  %sunkaddr452 = mul i64 %295, 4
  %sunkaddr453 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr452
  %sunkaddr454 = getelementptr inbounds i8, ptr %sunkaddr453, i64 1769920
  store float %494, ptr %sunkaddr454, align 4
  %sunkaddr455 = getelementptr inbounds i8, ptr %dsp, i64 2048464
  %495 = load float, ptr %sunkaddr455, align 4
  %496 = fmul reassoc nnan ninf nsz arcp contract float %495, 6.000000e-01
  %sunkaddr456 = getelementptr inbounds i8, ptr %dsp, i64 2032068
  %497 = load i32, ptr %sunkaddr456, align 4
  %498 = sub i32 %237, %497
  %499 = and i32 %498, 65535
  %500 = zext nneg i32 %499 to i64
  %sunkaddr457 = mul i64 %500, 4
  %sunkaddr458 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr457
  %sunkaddr459 = getelementptr inbounds i8, ptr %sunkaddr458, i64 1769920
  %501 = load float, ptr %sunkaddr459, align 4
  %502 = fadd reassoc nnan ninf nsz arcp contract float %501, %496
  %503 = fsub reassoc nnan ninf nsz arcp contract float %502, %293
  %sunkaddr460 = mul i64 %272, 4
  %sunkaddr461 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr460
  %sunkaddr462 = getelementptr inbounds i8, ptr %sunkaddr461, i64 2032072
  store float %503, ptr %sunkaddr462, align 4
  %sunkaddr463 = getelementptr inbounds i8, ptr %dsp, i64 2048456
  %504 = load i32, ptr %sunkaddr463, align 4
  %505 = sub i32 %237, %504
  %506 = and i32 %505, 4095
  %507 = zext nneg i32 %506 to i64
  %sunkaddr464 = mul i64 %507, 4
  %sunkaddr465 = getelementptr inbounds i8, ptr %dsp, i64 %sunkaddr464
  %sunkaddr466 = getelementptr inbounds i8, ptr %sunkaddr465, i64 2032072
  %508 = load float, ptr %sunkaddr466, align 4
  %sunkaddr467 = getelementptr inbounds i8, ptr %dsp, i64 2048460
  store float %508, ptr %sunkaddr467, align 4
  %509 = fsub reassoc nnan ninf nsz arcp contract float %293, %502
  %510 = fmul reassoc nnan ninf nsz arcp contract float %509, 6.000000e-01
  %511 = fadd reassoc nnan ninf nsz arcp contract float %227, %232
  %512 = fadd reassoc nnan ninf nsz arcp contract float %369, %338
  %513 = fadd reassoc nnan ninf nsz arcp contract float %512, %511
  %514 = fadd reassoc nnan ninf nsz arcp contract float %314, %278
  %515 = fadd reassoc nnan ninf nsz arcp contract float %514, %513
  %516 = fadd reassoc nnan ninf nsz arcp contract float %515, %345
  %517 = fadd reassoc nnan ninf nsz arcp contract float %516, %376
  %518 = fadd reassoc nnan ninf nsz arcp contract float %517, %395
  %519 = fadd reassoc nnan ninf nsz arcp contract float %518, %409
  %520 = fadd reassoc nnan ninf nsz arcp contract float %519, %428
  %521 = fadd reassoc nnan ninf nsz arcp contract float %520, %442
  %522 = fadd reassoc nnan ninf nsz arcp contract float %521, %461
  %523 = fadd reassoc nnan ninf nsz arcp contract float %522, %476
  %524 = fadd reassoc nnan ninf nsz arcp contract float %523, %495
  %525 = fadd reassoc nnan ninf nsz arcp contract float %524, %510
  %sunkaddr468 = getelementptr inbounds i8, ptr %dsp, i64 2048468
  store float %525, ptr %sunkaddr468, align 4
  %526 = fadd reassoc nnan ninf nsz arcp contract float %395, %409
  %527 = fadd reassoc nnan ninf nsz arcp contract float %526, %428
  %528 = fadd reassoc nnan ninf nsz arcp contract float %527, %442
  %529 = fadd reassoc nnan ninf nsz arcp contract float %528, %461
  %530 = fadd reassoc nnan ninf nsz arcp contract float %529, %476
  %531 = fadd reassoc nnan ninf nsz arcp contract float %530, %495
  %532 = fadd reassoc nnan ninf nsz arcp contract float %531, %510
  %533 = fsub reassoc nnan ninf nsz arcp contract float %517, %532
  %sunkaddr469 = getelementptr inbounds i8, ptr %dsp, i64 2048476
  store float %533, ptr %sunkaddr469, align 4
  %.neg230 = fadd reassoc nnan ninf nsz arcp contract float %511, %278
  %.neg231 = fadd reassoc nnan ninf nsz arcp contract float %.neg230, %314
  %534 = fadd reassoc nnan ninf nsz arcp contract float %345, %512
  %535 = fadd reassoc nnan ninf nsz arcp contract float %534, %376
  %.neg234 = fsub reassoc nnan ninf nsz arcp contract float %.neg231, %535
  %.neg235 = fadd reassoc nnan ninf nsz arcp contract float %.neg234, %395
  %536 = fadd reassoc nnan ninf nsz arcp contract float %.neg235, %409
  %537 = fadd reassoc nnan ninf nsz arcp contract float %536, %428
  %538 = fadd reassoc nnan ninf nsz arcp contract float %537, %442
  %539 = fadd reassoc nnan ninf nsz arcp contract float %461, %476
  %540 = fadd reassoc nnan ninf nsz arcp contract float %539, %495
  %541 = fadd reassoc nnan ninf nsz arcp contract float %540, %510
  %542 = fsub reassoc nnan ninf nsz arcp contract float %538, %541
  %sunkaddr470 = getelementptr inbounds i8, ptr %dsp, i64 2048484
  store float %542, ptr %sunkaddr470, align 4
  %543 = fadd reassoc nnan ninf nsz arcp contract float %535, %395
  %544 = fadd reassoc nnan ninf nsz arcp contract float %543, %409
  %545 = fadd reassoc nnan ninf nsz arcp contract float %544, %428
  %546 = fadd reassoc nnan ninf nsz arcp contract float %545, %442
  %547 = fsub reassoc nnan ninf nsz arcp contract float %.neg231, %546
  %548 = fadd reassoc nnan ninf nsz arcp contract float %547, %461
  %549 = fadd reassoc nnan ninf nsz arcp contract float %548, %476
  %550 = fadd reassoc nnan ninf nsz arcp contract float %549, %495
  %551 = fadd reassoc nnan ninf nsz arcp contract float %550, %510
  %sunkaddr471 = getelementptr inbounds i8, ptr %dsp, i64 2048492
  store float %551, ptr %sunkaddr471, align 4
  %552 = fadd reassoc nnan ninf nsz arcp contract float %338, %232
  %553 = fadd reassoc nnan ninf nsz arcp contract float %369, %227
  %.neg244 = fsub reassoc nnan ninf nsz arcp contract float %278, %314
  %.neg245 = fadd reassoc nnan ninf nsz arcp contract float %.neg244, %552
  %.neg246 = fadd reassoc nnan ninf nsz arcp contract float %.neg245, %345
  %554 = fadd reassoc nnan ninf nsz arcp contract float %553, %376
  %.neg248 = fsub reassoc nnan ninf nsz arcp contract float %.neg246, %554
  %.neg249 = fadd reassoc nnan ninf nsz arcp contract float %.neg248, %395
  %555 = fadd reassoc nnan ninf nsz arcp contract float %.neg249, %409
  %556 = fadd reassoc nnan ninf nsz arcp contract float %428, %442
  %557 = fsub reassoc nnan ninf nsz arcp contract float %555, %556
  %558 = fadd reassoc nnan ninf nsz arcp contract float %557, %461
  %559 = fadd reassoc nnan ninf nsz arcp contract float %558, %476
  %560 = fadd reassoc nnan ninf nsz arcp contract float %495, %510
  %561 = fsub reassoc nnan ninf nsz arcp contract float %559, %560
  %sunkaddr472 = getelementptr inbounds i8, ptr %dsp, i64 2048500
  store float %561, ptr %sunkaddr472, align 4
  %562 = fadd reassoc nnan ninf nsz arcp contract float %554, %395
  %563 = fadd reassoc nnan ninf nsz arcp contract float %562, %409
  %564 = fsub reassoc nnan ninf nsz arcp contract float %.neg246, %563
  %565 = fadd reassoc nnan ninf nsz arcp contract float %564, %428
  %566 = fadd reassoc nnan ninf nsz arcp contract float %565, %442
  %567 = fsub reassoc nnan ninf nsz arcp contract float %566, %539
  %568 = fadd reassoc nnan ninf nsz arcp contract float %567, %495
  %569 = fadd reassoc nnan ninf nsz arcp contract float %568, %510
  %sunkaddr473 = getelementptr inbounds i8, ptr %dsp, i64 2048508
  store float %569, ptr %sunkaddr473, align 4
  %570 = fadd reassoc nnan ninf nsz arcp contract float %369, %232
  %571 = fadd reassoc nnan ninf nsz arcp contract float %338, %227
  %572 = fadd reassoc nnan ninf nsz arcp contract float %314, %571
  %573 = fadd reassoc nnan ninf nsz arcp contract float %572, %345
  %.neg259 = fsub reassoc nnan ninf nsz arcp contract float %278, %573
  %.neg260 = fadd reassoc nnan ninf nsz arcp contract float %.neg259, %570
  %.neg261 = fadd reassoc nnan ninf nsz arcp contract float %.neg260, %376
  %.neg262 = fadd reassoc nnan ninf nsz arcp contract float %.neg261, %395
  %574 = fadd reassoc nnan ninf nsz arcp contract float %.neg262, %409
  %575 = fadd reassoc nnan ninf nsz arcp contract float %556, %461
  %576 = fadd reassoc nnan ninf nsz arcp contract float %575, %476
  %577 = fsub reassoc nnan ninf nsz arcp contract float %574, %576
  %578 = fadd reassoc nnan ninf nsz arcp contract float %577, %495
  %579 = fadd reassoc nnan ninf nsz arcp contract float %578, %510
  %sunkaddr474 = getelementptr inbounds i8, ptr %dsp, i64 2048516
  store float %579, ptr %sunkaddr474, align 4
  %580 = fsub reassoc nnan ninf nsz arcp contract float %.neg261, %526
  %581 = fadd reassoc nnan ninf nsz arcp contract float %580, %428
  %582 = fadd reassoc nnan ninf nsz arcp contract float %581, %442
  %583 = fadd reassoc nnan ninf nsz arcp contract float %582, %461
  %584 = fadd reassoc nnan ninf nsz arcp contract float %583, %476
  %585 = fsub reassoc nnan ninf nsz arcp contract float %584, %560
  %sunkaddr475 = getelementptr inbounds i8, ptr %dsp, i64 2048524
  store float %585, ptr %sunkaddr475, align 4
  %586 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep280 = getelementptr i8, ptr %3, i64 %586
  %587 = fmul reassoc nnan ninf nsz arcp contract float %239, %8
  %588 = fadd reassoc nnan ninf nsz arcp contract float %533, %542
  %589 = fmul reassoc nnan ninf nsz arcp contract float %588, %13
  %590 = fadd reassoc nnan ninf nsz arcp contract float %589, %587
  store float %590, ptr %scevgep280, align 4
  %591 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep = getelementptr i8, ptr %5, i64 %591
  %592 = fmul reassoc nnan ninf nsz arcp contract float %291, %8
  %593 = load float, ptr %sunkaddr469, align 4
  %594 = load float, ptr %sunkaddr470, align 4
  %595 = fsub reassoc nnan ninf nsz arcp contract float %593, %594
  %596 = fmul reassoc nnan ninf nsz arcp contract float %595, %13
  %597 = fadd reassoc nnan ninf nsz arcp contract float %596, %592
  store float %597, ptr %scevgep, align 4
  %sunkaddr476 = getelementptr inbounds i8, ptr %dsp, i64 4
  %598 = load i32, ptr %sunkaddr476, align 4
  %599 = add i32 %598, 1
  store i32 %599, ptr %sunkaddr476, align 4
  %600 = load float, ptr %sunkaddr285, align 4
  %sunkaddr477 = getelementptr inbounds i8, ptr %dsp, i64 65568
  store float %600, ptr %sunkaddr477, align 4
  %601 = load float, ptr %sunkaddr286, align 4
  %sunkaddr478 = getelementptr inbounds i8, ptr %dsp, i64 65600
  store float %601, ptr %sunkaddr478, align 4
  %602 = load float, ptr %sunkaddr287, align 4
  %sunkaddr479 = getelementptr inbounds i8, ptr %dsp, i64 65608
  store float %602, ptr %sunkaddr479, align 4
  %603 = load float, ptr %sunkaddr305, align 4
  %sunkaddr480 = getelementptr inbounds i8, ptr %dsp, i64 213092
  store float %603, ptr %sunkaddr480, align 4
  %604 = load float, ptr %sunkaddr306, align 4
  %sunkaddr481 = getelementptr inbounds i8, ptr %dsp, i64 213100
  store float %604, ptr %sunkaddr481, align 4
  %605 = load float, ptr %sunkaddr307, align 4
  %sunkaddr482 = getelementptr inbounds i8, ptr %dsp, i64 213116
  store float %605, ptr %sunkaddr482, align 4
  %606 = load float, ptr %sunkaddr308, align 4
  %sunkaddr483 = getelementptr inbounds i8, ptr %dsp, i64 213124
  store float %606, ptr %sunkaddr483, align 4
  %607 = load float, ptr %sunkaddr329, align 4
  %sunkaddr484 = getelementptr inbounds i8, ptr %dsp, i64 573592
  store float %607, ptr %sunkaddr484, align 4
  %608 = load float, ptr %sunkaddr332, align 4
  store float %608, ptr %sunkaddr331, align 4
  %609 = load float, ptr %sunkaddr333, align 4
  store float %609, ptr %sunkaddr335, align 4
  %610 = load float, ptr %sunkaddr336, align 4
  store float %610, ptr %sunkaddr334, align 4
  %611 = load float, ptr %sunkaddr352, align 4
  store float %611, ptr %sunkaddr344, align 4
  %612 = load float, ptr %sunkaddr355, align 4
  store float %612, ptr %sunkaddr354, align 4
  %613 = load float, ptr %sunkaddr356, align 4
  store float %613, ptr %sunkaddr358, align 4
  %614 = load float, ptr %sunkaddr359, align 4
  store float %614, ptr %sunkaddr357, align 4
  %615 = load float, ptr %sunkaddr375, align 4
  store float %615, ptr %sunkaddr367, align 4
  %616 = load float, ptr %sunkaddr378, align 4
  store float %616, ptr %sunkaddr377, align 4
  %617 = load float, ptr %sunkaddr379, align 4
  store float %617, ptr %sunkaddr381, align 4
  %618 = load float, ptr %sunkaddr382, align 4
  store float %618, ptr %sunkaddr380, align 4
  %619 = load float, ptr %sunkaddr398, align 4
  store float %619, ptr %sunkaddr386, align 4
  %620 = load float, ptr %sunkaddr401, align 4
  store float %620, ptr %sunkaddr400, align 4
  %621 = load float, ptr %sunkaddr402, align 4
  store float %621, ptr %sunkaddr404, align 4
  %622 = load float, ptr %sunkaddr405, align 4
  store float %622, ptr %sunkaddr403, align 4
  %623 = load float, ptr %sunkaddr421, align 4
  store float %623, ptr %sunkaddr409, align 4
  %624 = load float, ptr %sunkaddr424, align 4
  store float %624, ptr %sunkaddr423, align 4
  %625 = load float, ptr %sunkaddr425, align 4
  store float %625, ptr %sunkaddr427, align 4
  %626 = load float, ptr %sunkaddr428, align 4
  store float %626, ptr %sunkaddr426, align 4
  %627 = load float, ptr %sunkaddr444, align 4
  store float %627, ptr %sunkaddr432, align 4
  %628 = load float, ptr %sunkaddr447, align 4
  store float %628, ptr %sunkaddr446, align 4
  %629 = load float, ptr %sunkaddr448, align 4
  store float %629, ptr %sunkaddr450, align 4
  %630 = load float, ptr %sunkaddr451, align 4
  store float %630, ptr %sunkaddr449, align 4
  %631 = load float, ptr %sunkaddr467, align 4
  store float %631, ptr %sunkaddr455, align 4
  %632 = load float, ptr %sunkaddr468, align 4
  %sunkaddr485 = getelementptr inbounds i8, ptr %dsp, i64 2048472
  store float %632, ptr %sunkaddr485, align 4
  %633 = load float, ptr %sunkaddr469, align 4
  store float %633, ptr %sunkaddr376, align 4
  %634 = load float, ptr %sunkaddr470, align 4
  store float %634, ptr %sunkaddr330, align 4
  %635 = load float, ptr %sunkaddr471, align 4
  store float %635, ptr %sunkaddr422, align 4
  %636 = load float, ptr %sunkaddr472, align 4
  %sunkaddr486 = getelementptr inbounds i8, ptr %dsp, i64 2048504
  store float %636, ptr %sunkaddr486, align 4
  %637 = load float, ptr %sunkaddr473, align 4
  store float %637, ptr %sunkaddr399, align 4
  %638 = load float, ptr %sunkaddr474, align 4
  store float %638, ptr %sunkaddr353, align 4
  %639 = load float, ptr %sunkaddr475, align 4
  store float %639, ptr %sunkaddr445, align 4
  %indvars.iv.next = add nuw nsw i64 %indvars.iv, 1
  %exitcond.not = icmp eq i64 %wide.trip.count, %indvars.iv.next
  br i1 %exitcond.not, label %code_block4, label %code_block3

code_block4:                                      ; preds = %code_block3, %select_merge_block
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
