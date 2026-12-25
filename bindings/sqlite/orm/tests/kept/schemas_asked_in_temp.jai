// The compile-time check keeps a connection for each schema, and finds it by the schema's SQL. That text isn't in the allocator of whoever asked first either,
// or the SQL of one schema is checked against the tables of another. The SQL of these two has the same length.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

First :: struct @table(a) { id: s64; @primary_key n: int; }
M     :: struct @table(m) { id: s64; @primary_key only_m: int; }
N     :: struct @table(n) { id: s64; @primary_key only_n: int; }

#run {
    check_model(First); check_model(M); check_model(N);
    check_sql(Type.[First], "select n from a");
    mark := get_temporary_storage_mark();
    check_sql(Type.[M], "select only_m from m",, temp); set_temporary_storage_mark(mark);
    check_sql(Type.[N], "select only_n from n",, temp); set_temporary_storage_mark(mark);
    check_sql(Type.[N], "select only_n from n",, temp);
}

main :: () { print("ok\n"); }
