// Question: does a "loc := #caller_location" default give the caller's line and file? (Entry 20; 76 lines.)
#import "Basic";

ID :: "caller_location";

where :: (loc := #caller_location) -> Source_Code_Location { return loc; }

main :: () {
    a := where();
    b := where();
    name := "caller_location.jai";
    path := a.fully_pathed_filename;
    ends := path.count >= name.count;
    if ends for i: 0..name.count-1 if path[path.count - name.count + i] != name[i] { ends = false; break; }
    if b.line_number == a.line_number + 1 && ends print("PASS %\n", ID);
    else print("FAIL %: lines % and %, file name matches %\n", ID, a.line_number, b.line_number, ends);
}
