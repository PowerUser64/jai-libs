// Question: does the official distribution have a module named Curl? (Entry 28, UNKNOWN.) Only imports it.
#import "Basic";
#import "Curl";

ID :: "curl_module";

main :: () { print("PASS %\n", ID); }
