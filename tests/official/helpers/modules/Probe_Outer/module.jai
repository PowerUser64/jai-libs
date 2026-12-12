outer :: (x: int) -> int { return Inner.inner(x) + 1; }

#scope_module

Inner :: #import,dir "inner";
