# Changes to onnxruntime

Only what can break a program, newest first. Versions are those of the packages.

## 1.28.2-3

- In the raw C API, some enum values print a shorter name: `C.OrtMemType.OrtMemTypeDefault` prints `Default`. Both names work in code, and `enum_names` lists both, so it isn't a count of the values.
