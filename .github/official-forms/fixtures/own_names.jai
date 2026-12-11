// Names only Jacket has, declared here by the program itself: its own, so never found.
Box :: struct { black_box: bool; }
make :: () -> bool { b := Box.{ black_box = true }; return b.black_box; }
black_box :: (x: int) { finished = x; }
call :: () { black_box(3); }
Kind :: enum { BUILD_OS; OTHER; }
kind :: () -> Kind { k: Kind = .BUILD_OS; return ifx k == .OTHER then Kind.BUILD_OS else k; }
