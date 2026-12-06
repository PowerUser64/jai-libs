// ONNX Runtime's one C entry point, under a name of this binding's own. tools/build_libs.jai compiles this into the
// archive and, on Linux and macOS, makes every other symbol local. Programs that also link another copy of ONNX Runtime,
// such as the one inside sherpa-onnx's archive, which exports `OrtGetApiBase` on macOS and Windows, so never reach the
// wrong copy through this binding.
#include "onnxruntime_c_api.h"

const OrtApiBase* OrtJaiGetApiBase(void) {
    return OrtGetApiBase();
}
