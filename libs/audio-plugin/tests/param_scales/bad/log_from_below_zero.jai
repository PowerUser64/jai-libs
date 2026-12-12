// test: compile_fail("knob: scale=log needs min above 0, and min is -1")
// A logarithmic scale from below 0.
#import "audio-plugin";
Bad :: struct { knob: float = 1; @Param(min=-1,max=1,scale=log) }
#run collect_params(Bad);
main :: () {}
