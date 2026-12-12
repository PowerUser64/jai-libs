// A program that has Jacket's own JSON module beside the ORM, both imported plainly: no name of one gets in the other's way. Only Jacket has that
// module, so leave this folder out on another compiler.
#import "Basic";
#import "Extensions/Json";
#import "sqlite";
#import "sqlite/orm";

Event :: struct { id: s64; @primary_key data: Orm_Json; @json }

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    create_table(db, Event);

    // Written by one, read by the other, both ways.
    theirs, error := from_json(Json_Value, "{\"b\":1.50,\"a\":[12345678901234567890123]}");
    exec(db, "insert into Event(id, data) values (1, ?)", to_json(theirs));
    event, found := find(db, Event, 1);
    json_put(*event.data, "c", make_json("x"));
    print("% %\n", found, json_to_string(event.data));
    back, error2 := from_json(Json_Value, json_to_string(event.data));
    print("% %\n", error2.kind, to_json(back));
    print("% %\n", json_as(json_find(*event.data, "b").*, float64), json_as_float64(json_get(*back, "b")));
}
