// Question: may a constant be the address -1 cast to a procedure type, as SQLite's SQLITE_TRANSIENT is?
#import "Basic";

ID :: "constant_procedure_minus_one";

Destructor :: #type (p: *void) #c_call;
STATIC    :: cast(Destructor) null;
TRANSIENT :: cast(Destructor) cast(*void) -1;

address_of :: (d: Destructor) -> u64 { return cast(u64) cast(*void) d; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if address_of(STATIC) == 0 && address_of(TRANSIENT) == 0xffff_ffff_ffff_ffff print("PASS %\n", ID);
    else print("FAIL %: % and %\n", ID, address_of(STATIC), address_of(TRANSIENT));
}
