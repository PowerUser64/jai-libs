# Changes to dsp

Only what can break a program, newest first. Versions are those of the packages.

## After 0.2.0

- `design_rbj` gives an error for an infinite `q`, such as `rbj_q_from_bandwidth` gives for 0 octaves. **In 0.2.0 and before, it returns a filter that rings for ever.**
