// Models shared by the compile-fail tests.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Status :: enum u8 { ACTIVE; BANNED :: 5; }
Org  :: struct @table(orgs) { id: s64; @primary_key name: string; }
Post :: struct { id: s64; @primary_key title: string; }
User :: struct @table(users) {
    id:    s64;              @primary_key
    email: string;           @unique
    age:   int;
    nick:  Orm_Nullable(string);
    state: Status;
    score: float64;
    org:   Orm_Id(Org);
    cache: string;           @ignore
}
Keyless :: struct { name: string; }
