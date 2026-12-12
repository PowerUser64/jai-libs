# Changes to dsp

Only what can break a program, newest first. Versions are those of the packages.

## After 0.2.0

- `Complex(T)` is `Dsp_Complex(T)`, also where the type's name is printed and in compile errors. `Complex(T)` still works on Jacket. `Complex32` and `Complex64` are the same as before.
- `design_rbj` gives an error for an infinite `q`, such as `rbj_q_from_bandwidth` gives for 0 octaves. **In 0.2.0 and before, it returns a filter that rings for ever.**
