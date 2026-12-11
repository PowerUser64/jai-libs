// Example for gamma. Its own imports are fine; gamma's module brings in alpha, which gamma doesn't declare.
#import "Basic";
#import "gamma";

main :: () { print("triple of 7 = %\n", triple(7)); }
