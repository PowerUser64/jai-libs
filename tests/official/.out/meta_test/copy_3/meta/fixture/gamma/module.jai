// Fixture library gamma: imports alpha without declaring it in jai-libs.toml (on purpose).
#import "alpha";

triple :: (a: int) -> int { return add(a, add(a, a)); }
