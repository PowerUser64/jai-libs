// test: compile_fail("knob: scale=log is for continuous (float) parameters")
// A scale on a whole number.
#import "audio-plugin";
Bad :: struct { knob: s32 = 1; @Param(min=1,max=8,scale=log) }
#run collect_params(Bad);
main :: () {}
