# Changes to sherpa-onnx

Only what can break a program, newest first. Versions are those of the packages.

## After 2.0.3-8

**A folder's model in 32-bit floats is taken, not the int8 one, when it has both,** by `offline_config_from_folder`, `online_config_from_folder`, `keyword_config_from_folder` and `tts_config_from_folder`. Pass `prefer_int8 = true` for what they did before. An int8 model can lose words on some computers: see [Int8 models](README.md#int8-models), which also says what the floats cost.
