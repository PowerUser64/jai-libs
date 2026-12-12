// `#import "sqlite/c"` gives the module the binding uses, as it says in the README. That holds on Jacket only: the official compiler
// takes it for another module, with types of its own, so leave this file out there.
By_Path :: #import "sqlite/c";

the_raw_module_by_its_path_is_the_same_on_jacket :: (t: *Test) {
    db := memory_db(); defer close(*db);
    raw: *By_Path.sqlite3 = db.handle;
    expect_equal(By_Path.get_autocommit(raw), 1);
} @test
