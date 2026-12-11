// Fixture library alpha: two small procedures, no other fixture library.
#import "Basic";

add :: (a: int, b: int) -> int { return a + b; }

greeting :: (name: string) -> string { return tprint("hello, %", name); }
