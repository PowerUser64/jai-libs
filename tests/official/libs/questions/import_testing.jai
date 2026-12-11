// Question: does `#import "Extensions/Testing"` find our module on the import path? (With Jacket, its own has that name too.)
#import "Basic";
#import "Extensions/Testing";
main :: () { print("PASS import_testing: found \"%\"\n", JAI_LIBS_TESTING); }
