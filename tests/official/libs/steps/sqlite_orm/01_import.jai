// The ORM can be imported, and a connection opened with it.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

main :: () {
    db, err := open_database(":memory:");
    if err.kind { print("FAIL %\n", err.message); return; }
    close(*db);
    print("PASS 01_import\n");
}
