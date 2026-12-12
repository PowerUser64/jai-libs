// Example for delta: fails to compile because delta's module does.
#import "Basic";
#import "delta";

main :: () { print("%\n", broken_value()); }
