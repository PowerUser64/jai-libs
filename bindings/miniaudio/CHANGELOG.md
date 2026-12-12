# Changes to miniaudio

Only what can break a program, newest first. Versions are those of the packages.

## After 0.11.26-1

- In the raw C API, the parameters `_context` and `device` are `audio_context` and `audio_device`. Only calls that name them have to change: `C.device_close(device = d)` is `C.device_close(audio_device = d)`.
