// The compile-time check keeps a connection for each list of migrations and of functions, and finds it by their text.
// That text isn't in the allocator of whoever asked first either, or the SQL of one list is checked against the tables of
// another. The lists here are made in temporary storage, and the two of each kind have texts of the same length.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Unused :: struct @table(unused) { id: s64; @primary_key }

migrations_in_temp :: (table: string) -> [] Orm_Migration {
    list := NewArray(1, Orm_Migration,, temp);
    list[0] = .{1, tprint("0001_%.sql", table), tprint("CREATE TABLE % (only_% INTEGER);", table, table)};
    return list;
}

functions_in_temp :: (name: string) -> [] Orm_Function {
    list := NewArray(1, Orm_Function,, temp);
    list[0] = .{tprint("f_%", name), 1};
    return list;
}

#run {
    check_model(Unused);
    SCHEMA :: Type.[Unused];
    mark := get_temporary_storage_mark();
    check_sql(SCHEMA, "select only_m from m", migrations = migrations_in_temp("m"),, temp); set_temporary_storage_mark(mark);
    check_sql(SCHEMA, "select only_n from n", migrations = migrations_in_temp("n"),, temp); set_temporary_storage_mark(mark);
    check_sql(SCHEMA, "select only_m from m", migrations = migrations_in_temp("m"),, temp); set_temporary_storage_mark(mark);
    check_sql(SCHEMA, "select only_n from n", migrations = migrations_in_temp("n"),, temp); set_temporary_storage_mark(mark);

    check_sql(SCHEMA, "select f_m(id) from unused", functions = functions_in_temp("m"),, temp); set_temporary_storage_mark(mark);
    check_sql(SCHEMA, "select f_n(id) from unused", functions = functions_in_temp("n"),, temp); set_temporary_storage_mark(mark);
    check_sql(SCHEMA, "select f_m(id) from unused", functions = functions_in_temp("m"),, temp); set_temporary_storage_mark(mark);
    check_sql(SCHEMA, "select f_n(id) from unused", functions = functions_in_temp("n"),, temp);
}

main :: () { print("ok\n"); }
