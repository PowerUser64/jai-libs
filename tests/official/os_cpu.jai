// Question: what are OS and CPU, and does "#if OS == ..." pick the right branch? (Entry 20 and 24; #if OS is in 212
// files.) Also tells us which platform the other answers come from.
#import "Basic";

ID :: "os_cpu";

#if OS == .LINUX        BRANCH :: "linux";
else #if OS == .MACOS   BRANCH :: "macos";
else #if OS == .WINDOWS BRANCH :: "windows";
else                    BRANCH :: "other";

main :: () { print("INFO %: OS=% CPU=% branch=%\n", ID, OS, CPU, BRANCH); }
