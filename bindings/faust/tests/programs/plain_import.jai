// A plain import leaves generic names to the program.
#import "Basic";
#import "faust";
#assert !#exists(C) && !#exists(version);
main :: () { print("%\n", ifx faust_version().count then "has a version" else "has none"); }
