inner :: (x: int) -> int { return hidden(x); }

#scope_module

hidden :: (x: int) -> int { return x * 2; }
