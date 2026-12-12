// Question: is `#if #exists(NAME)` at file scope false, rather than an error, for a name nothing declares?
// Library code could then pick a Jacket-only name such as BUILD_OS where it exists. The line also says whether BUILD_OS does.
#import "Basic";

ID :: "exists_builtin";

#if #exists(surely_no_such_name_1234) { WRONG :: true; } else { WRONG :: false; }
#if #exists(BUILD_OS) { HAS_BUILD_OS :: true; } else { HAS_BUILD_OS :: false; }

main :: () {
    if WRONG print("FAIL %: #exists is true for a name nobody declares\n", ID);
    else print("PASS %: false for a name nobody declares; BUILD_OS exists: %\n", ID, HAS_BUILD_OS);
}
