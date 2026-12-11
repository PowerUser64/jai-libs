#module_parameters(N := 0);
VALUE :: N;
global := 0;
count :: () -> int { global += 1; return global; }
