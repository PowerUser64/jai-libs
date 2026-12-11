// Fixture library beta: builds on alpha, which its jai-libs.toml lists in needs.
#import "alpha";

double_sum :: (a: int, b: int) -> int { return 2 * add(a, b); }
