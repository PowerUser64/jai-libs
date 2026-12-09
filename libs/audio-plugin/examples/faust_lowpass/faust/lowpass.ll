; ModuleID = '-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0, v2.95.5'
source_filename = "-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0, v2.95.5"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@"{\22name\22: \22lowpass\22,\22filename\22: \22lowpass\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22filters.lib\22,\22maths.lib\22,\22platform.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 28,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 0,\22meta\22: [ { \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22filename\22: \22lowpass\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22lowpass\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22lowpass\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22cutoff\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22cutoff\22,\22address\22: \22/lowpass/cutoff\22,\22index\22: 8,\22meta\22: [{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 1000,\22min\22: 20,\22max\22: 20000,\22step\22: 1}]}]}" = internal constant [1972 x i8] c"{\22name\22: \22lowpass\22,\22filename\22: \22lowpass\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22filters.lib\22,\22maths.lib\22,\22platform.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 28,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 0,\22meta\22: [ { \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22filename\22: \22lowpass\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22lowpass\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22lowpass\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22cutoff\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22cutoff\22,\22address\22: \22/lowpass/cutoff\22,\22index\22: 8,\22meta\22: [{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 1000,\22min\22: 20,\22max\22: 20000,\22step\22: 1}]}]}\00"

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare float @tanf(float) local_unnamed_addr #0

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define void @classInitlowpass(i32 %sample_rate) local_unnamed_addr #1 {
entry_block:
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write)
define void @instanceClearlowpass(ptr noalias nofree writeonly captures(none) initializes((12, 28)) %dsp) local_unnamed_addr #2 {
entry_block:
  %0 = getelementptr inbounds nuw i8, ptr %dsp, i64 12
  tail call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(16) %0, i8 0, i64 16, i1 false)
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write)
define void @instanceConstantslowpass(ptr noalias nofree writeonly captures(none) initializes((0, 8)) %dsp, i32 %sample_rate) local_unnamed_addr #2 {
entry_block:
  store i32 %sample_rate, ptr %dsp, align 4
  %0 = getelementptr inbounds nuw i8, ptr %dsp, i64 4
  %1 = sitofp reassoc nnan ninf nsz arcp contract i32 %sample_rate to float
  %2 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %1, float 5.000000e+01)
  %3 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %2, float 1.920000e+05)
  %4 = fdiv reassoc nnan ninf nsz arcp contract float f0x40490FDB, %3
  store float %4, ptr %0, align 4
  ret void
}

; Function Attrs: mustprogress nocallback nocreateundeforpoison nofree nosync nounwind speculatable willreturn memory(none)
declare float @llvm.maxnum.f32(float, float) #3

; Function Attrs: mustprogress nocallback nocreateundeforpoison nofree nosync nounwind speculatable willreturn memory(none)
declare float @llvm.minnum.f32(float, float) #3

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define void @allocatelowpass(ptr noalias nofree readnone captures(none) %dsp) local_unnamed_addr #1 {
entry_block:
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define void @destroylowpass(ptr noalias nofree readnone captures(none) %dsp) local_unnamed_addr #1 {
entry_block:
  ret void
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define noundef nonnull ptr @getJSONlowpass() local_unnamed_addr #1 {
return_block:
  ret ptr @"{\22name\22: \22lowpass\22,\22filename\22: \22lowpass\22,\22version\22: \222.95.5\22,\22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22,\22library_list\22: [\22stdfaust.lib\22,\22filters.lib\22,\22maths.lib\22,\22platform.lib\22],\22include_pathnames\22: [\22.\22],\22size\22: 28,\22inputs\22: 2,\22outputs\22: 2,\22sr_index\22: 0,\22meta\22: [ { \22compile_options\22: \22-lang llvm 23.1.3 -fpga-mem-th 4 -ct 1 -cn lowpass -es 1 -mcd 16 -mdd 1024 -mdy 33 -single -ftz 0\22 },{ \22filename\22: \22lowpass\22 },{ \22filters.lib/_tanhalf:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/_tanhalf:license\22: \22MIT\22 },{ \22filters.lib/lowpass0_highpass1:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass0_highpass1:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass0_highpass1:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/lowpass:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/lowpass:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/lowpass:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/name\22: \22Faust Filters Library\22 },{ \22filters.lib/tf1s:author\22: \22Julius O. Smith III\22 },{ \22filters.lib/tf1s:copyright\22: \22Copyright (C) 2003-2019 by Julius O. Smith III <jos_ccrma.stanford.edu>\22 },{ \22filters.lib/tf1s:license\22: \22LicenseRef-STK-4.3\22 },{ \22filters.lib/version\22: \221.13.7\22 },{ \22maths.lib/author\22: \22GRAME\22 },{ \22maths.lib/copyright\22: \22GRAME\22 },{ \22maths.lib/license\22: \22LicenseRef-LGPL-2.1-or-later-with-Faust-exception\22 },{ \22maths.lib/name\22: \22Faust Math Library\22 },{ \22maths.lib/version\22: \222.9.6\22 },{ \22name\22: \22lowpass\22 },{ \22platform.lib/name\22: \22Generic Platform Library\22 },{ \22platform.lib/version\22: \221.3.2\22 }],\22ui\22: [ {\22type\22: \22vgroup\22,\22label\22: \22lowpass\22,\22items\22: [ {\22type\22: \22hslider\22,\22label\22: \22cutoff\22,\22varname\22: \22fHslider0\22,\22shortname\22: \22cutoff\22,\22address\22: \22/lowpass/cutoff\22,\22index\22: 8,\22meta\22: [{ \22scale\22: \22log\22 },{ \22unit\22: \22Hz\22 }],\22init\22: 1000,\22min\22: 20,\22max\22: 20000,\22step\22: 1}]}]}"
}

; Function Attrs: nofree norecurse nosync nounwind memory(readwrite, inaccessiblemem: none, target_mem: none)
define void @computelowpass(ptr noalias nofree captures(none) %dsp, i32 %count, ptr noalias nofree readonly captures(none) %inputs, ptr noalias nofree readonly captures(none) %outputs) local_unnamed_addr #4 {
entry_block:
  %0 = load ptr, ptr %inputs, align 8
  %1 = getelementptr inbounds nuw i8, ptr %inputs, i64 8
  %2 = load ptr, ptr %1, align 8
  %3 = load ptr, ptr %outputs, align 8
  %4 = getelementptr inbounds nuw i8, ptr %outputs, i64 8
  %5 = load ptr, ptr %4, align 8
  %6 = getelementptr inbounds nuw i8, ptr %dsp, i64 4
  %7 = load float, ptr %6, align 4
  %8 = getelementptr inbounds nuw i8, ptr %dsp, i64 8
  %9 = load float, ptr %8, align 4
  %10 = fmul reassoc nnan ninf nsz arcp contract float %9, %7
  %11 = tail call reassoc nnan ninf nsz arcp contract float @llvm.minnum.f32(float %10, float f0x3FC8A8E9)
  %12 = tail call reassoc nnan ninf nsz arcp contract float @llvm.maxnum.f32(float %11, float 0.000000e+00)
  %13 = tail call reassoc nnan ninf nsz arcp contract float @tanf(float %12) #6
  %14 = fadd reassoc nnan ninf nsz arcp contract float %13, 1.000000e+00
  %15 = fdiv reassoc nnan ninf nsz arcp contract float %13, %14
  %16 = fmul reassoc nnan ninf nsz arcp contract float %15, 2.000000e+00
  %17 = icmp sgt i32 %count, 0
  br i1 %17, label %code_block3.lr.ph, label %code_block4

code_block3.lr.ph:                                ; preds = %entry_block
  %18 = getelementptr inbounds nuw i8, ptr %dsp, i64 16
  %19 = getelementptr inbounds nuw i8, ptr %dsp, i64 24
  %.promoted = load float, ptr %18, align 4
  %.promoted18 = load float, ptr %19, align 4
  %wide.trip.count = zext nneg i32 %count to i64
  br label %code_block3

code_block3:                                      ; preds = %code_block3.lr.ph, %code_block3
  %indvars.iv = phi i64 [ 0, %code_block3.lr.ph ], [ %indvars.iv.next, %code_block3 ]
  %20 = phi float [ %.promoted18, %code_block3.lr.ph ], [ %34, %code_block3 ]
  %21 = phi float [ %.promoted, %code_block3.lr.ph ], [ %26, %code_block3 ]
  %22 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep28 = getelementptr i8, ptr %0, i64 %22
  %23 = load float, ptr %scevgep28, align 4
  %24 = fsub reassoc nnan ninf nsz arcp contract float %23, %21
  %25 = fmul reassoc nnan ninf nsz arcp contract float %24, %16
  %26 = fadd reassoc nnan ninf nsz arcp contract float %25, %21
  %27 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep27 = getelementptr i8, ptr %3, i64 %27
  %28 = fmul reassoc nnan ninf nsz arcp contract float %24, %15
  %29 = fadd reassoc nnan ninf nsz arcp contract float %28, %21
  store float %29, ptr %scevgep27, align 4
  %30 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep26 = getelementptr i8, ptr %2, i64 %30
  %31 = load float, ptr %scevgep26, align 4
  %32 = fsub reassoc nnan ninf nsz arcp contract float %31, %20
  %33 = fmul reassoc nnan ninf nsz arcp contract float %32, %16
  %34 = fadd reassoc nnan ninf nsz arcp contract float %33, %20
  %35 = shl nuw nsw i64 %indvars.iv, 2
  %scevgep = getelementptr i8, ptr %5, i64 %35
  %36 = fmul reassoc nnan ninf nsz arcp contract float %32, %15
  %37 = fadd reassoc nnan ninf nsz arcp contract float %36, %20
  store float %37, ptr %scevgep, align 4
  %indvars.iv.next = add nuw nsw i64 %indvars.iv, 1
  %exitcond.not = icmp eq i64 %wide.trip.count, %indvars.iv.next
  br i1 %exitcond.not, label %test_block.code_block4_crit_edge, label %code_block3

test_block.code_block4_crit_edge:                 ; preds = %code_block3
  %38 = getelementptr inbounds nuw i8, ptr %dsp, i64 12
  %39 = getelementptr inbounds nuw i8, ptr %dsp, i64 20
  %sunkaddr = getelementptr inbounds i8, ptr %dsp, i64 16
  store float %26, ptr %sunkaddr, align 4
  store float %26, ptr %38, align 4
  %sunkaddr29 = getelementptr inbounds i8, ptr %dsp, i64 24
  store float %34, ptr %sunkaddr29, align 4
  store float %34, ptr %39, align 4
  br label %code_block4

code_block4:                                      ; preds = %test_block.code_block4_crit_edge, %entry_block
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
