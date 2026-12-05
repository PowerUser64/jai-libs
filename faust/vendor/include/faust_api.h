// Everything tools/generate.jai binds, in one translation unit so that declarations shared between headers bind once.
#include "faust/dsp/libfaust-c.h"
#include "faust/dsp/llvm-dsp-c.h"
#include "faust/dsp/interpreter-dsp-c.h"
#include "faust/dsp/libfaust-signal-c.h"
#include "faust/dsp/libfaust-box-c.h"
#include "faust_jai.h"
