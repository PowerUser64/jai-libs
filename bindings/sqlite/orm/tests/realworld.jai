// Tasks taken from real programs that use an ORM with SQLite. Each test names where its task came from, and everything
// asserted about what's stored goes through raw SQL.

// ---- Text keys: vaultwarden src/db/models (every key a UUID), karakeep packages/db/schema.ts, pingvin-share schema.prisma ----

Vault_User :: struct @table(vault_users) {
    uuid:  string; @primary_key
    email: string; @unique
}

Vault_Folder :: struct @table(vault_folders) {
    uuid:   string;                 @primary_key
    name:   string;
    owner:  Orm_Id(Vault_User, string);     @on_delete(cascade)
    parent: Orm_Nullable(Orm_Id(Vault_Folder, string));
}

Cipher_Key :: #type,distinct string;

Vault_Cipher :: struct @table(vault_ciphers) {
    uuid:   Cipher_Key; @primary_key
    folder: Orm_Nullable(Orm_Id(Vault_Folder, string)); @on_delete(set_null)
}

VAULT :: Type.[Vault_User, Vault_Folder, Vault_Cipher];

// A quote and a backslash, which have to survive the JSON array that carries ids.
ODD_KEY :: "u\"2\\";

vault_db :: () -> Sqlite_Db {
    db := memory_db();
    err := create_tables(db, VAULT);
    assert(err.kind == .NONE, err.message);
    exec(db, "insert into vault_users(uuid, email) values ('u-1', 'ann'), (?, 'bob'), ('u-3', 'cy')", ODD_KEY);
    exec(db, "insert into vault_folders(uuid, name, owner, parent) values ('f-1', 'root', 'u-1', null), ('f-2', 'kid', ?, 'f-1'), ('f-3', 'also', 'u-1', 'f-1')", ODD_KEY);
    exec(db, "insert into vault_ciphers(uuid, folder) values ('c-1', 'f-2'), ('c-2', null)");
    return db;
}

text_key_schema_is_text_with_a_foreign_key :: (t: *Test) {
    sql := create_table_sql(Vault_Folder,, temp);
    expect(contains(sql, "\"owner\" TEXT NOT NULL REFERENCES \"vault_users\"(\"uuid\") ON DELETE CASCADE"), sql);
    expect(contains(sql, "\"parent\" TEXT REFERENCES \"vault_folders\"(\"uuid\")"), sql);

    db := vault_db(); defer close(*db);
    // Enforced by SQLite, so the column really is a foreign key.
    _, err := insert_id(db, Vault_Folder.{uuid = "f-9", name = "x", owner = .{"nobody"}});
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from vault_folders where uuid = 'f-9'"), 0);
    // The planner sees the same types as the DDL it wrote.
    plan, plan_err := plan_schema(db, VAULT);
    defer free_plan(*plan);
    expect_equal(plan_err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(plan.steps.count, 0);
} @test

text_key_insert_returns_the_given_key :: (t: *Test) {
    db := vault_db(); defer close(*db);
    id, err := insert_id(db, Vault_User.{uuid = "u-9", email = "new"});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(id.value, "u-9");
    #assert type_of(id) == Orm_Id(Vault_User, string);
    expect_equal(raw_text(db, "select email from vault_users where uuid = 'u-9'"), "new");
} @test

text_key_id_of_works_through_a_distinct_string :: (t: *Test) {
    row := Vault_Cipher.{uuid = cast(Cipher_Key) "c-7"};
    id := id_of(row);
    #assert type_of(id) == Orm_Id(Vault_Cipher, string);
    expect_equal(id.value, "c-7");
} @test

text_key_find_three_ways :: (t: *Test) {
    db := vault_db(); defer close(*db);
    id := Orm_Id(Vault_User, string).{"u-1"};

    a, found_a, err_a := find(db, id);
    defer free_row(*a);
    expect(found_a && err_a.kind == .NONE, err_a.message);
    expect_equal(a.email, "ann");

    b, found_b := find(db, Vault_User, id);
    defer free_row(*b);
    expect(found_b);
    expect_equal(b.email, "ann");

    c, found_c := find(db, Vault_User, ODD_KEY);
    defer free_row(*c);
    expect(found_c);
    expect_equal(c.email, "bob");

    _, found_d := find(db, Vault_User, "missing");
    expect(!found_d);
} @test

text_key_filters :: (t: *Test) {
    db := vault_db(); defer close(*db);
    ann := Orm_Id(Vault_User, string).{"u-1"};
    root := Orm_Id(Vault_Folder, string).{"f-1"};
    plain := "u-1";

    by_id, e1 := select(db, Vault_Folder, #code it.owner == ann, order_by = #code it.uuid);
    defer free_rows(by_id);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE);
    expect_equal(by_id.count, 2);
    expect_equal(by_id[0].uuid, "f-1");
    expect_equal(by_id[1].owner.value, "u-1");

    by_text, e2 := select(db, Vault_Folder, #code it.owner == plain);
    defer free_rows(by_text);
    expect_equal(by_text.count, 2);

    by_literal, e3 := select(db, Vault_Folder, #code it.owner == "u-1");
    defer free_rows(by_literal);
    expect_equal(by_literal.count, 2);

    by_parent, e4 := select(db, Vault_Folder, #code it.parent == root, order_by = #code it.uuid);
    defer free_rows(by_parent);
    expect_equal(by_parent.count, 2);
    expect(by_parent[0].parent.has_value);
    expect_equal(by_parent[0].parent.value.value, "f-1");

    no_parent := count(db, Vault_Folder, #code it.parent == null);
    expect_equal(no_parent, 1);

    ids := Orm_Id(Vault_User, string).[ann, .{ODD_KEY}];
    listed, e5 := select(db, Vault_Folder, #code in(it.owner, ids));
    defer free_rows(listed);
    expect_equal(e5.kind, Sqlite_Error_Kind.NONE);
    expect_equal(listed.count, 3);

    strings := string.[ODD_KEY];
    by_strings, e6 := select(db, Vault_Folder, #code in(it.owner, strings));
    defer free_rows(by_strings);
    expect_equal(by_strings.count, 1);
    expect_equal(by_strings[0].name, "kid");

    raw, e7 := fetch(db, Vault_Folder, "select * from vault_folders where owner = ?", ann);
    defer free_rows(raw);
    expect_equal(raw.count, 2);

    Folders: Orm_Columns(Vault_Folder);
    dynamic, e8 := select_dynamic(db, Vault_Folder, Folders.owner == ann);
    defer free_rows(dynamic);
    expect_equal(e8.kind, Sqlite_Error_Kind.NONE);
    expect_equal(dynamic.count, 2);
} @test

text_key_rows_own_their_ids :: (t: *Test) {
    db := vault_db(); defer close(*db);
    rows, err := select(db, Vault_Folder, order_by = #code it.uuid);
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    // A borrowed view would point at memory SQLite has reused by now.
    exec(db, "update vault_folders set owner = 'u-3'");
    other := select(db, Vault_User); defer free_rows(other);
    expect_equal(rows[0].owner.value, "u-1");
    expect_equal(rows[1].parent.value.value, "f-1");
} @test

text_key_relations :: (t: *Test) {
    db := vault_db(); defer close(*db);
    users := select(db, Vault_User, order_by = #code it.email); defer free_rows(users);   // ann, bob, cy.

    folders, e1 := load_many(db, users, Vault_Folder, order_by = #code it.uuid);
    defer free_loaded(*folders);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE);
    expect_equal(folders.groups[0].count, 2);
    expect_equal(folders.groups[0][1].name, "also");
    expect_equal(folders.groups[1].count, 1);
    expect_equal(folders.groups[1][0].name, "kid");
    expect_equal(folders.groups[2].count, 0);

    owners, e2 := load_one(db, folders.rows, Vault_User);
    defer free_loaded(*owners);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE);
    for folders.rows {
        expect(owners.of[it_index] != null);
        expect_equal(owners.of[it_index].uuid, it.owner.value);
    }

    // A self-reference, with a NULL.
    all := select(db, Vault_Folder, order_by = #code it.uuid); defer free_rows(all);
    parents, e3 := load_one(db, all, Vault_Folder);
    defer free_loaded(*parents);
    expect_equal(e3.kind, Sqlite_Error_Kind.NONE);
    expect(parents.of[0] == null);
    expect_equal(parents.of[1].name, "root");
    children, e4 := load_many(db, all, Vault_Folder, order_by = #code it.uuid);
    defer free_loaded(*children);
    expect_equal(children.groups[0].count, 2);
    expect_equal(children.groups[1].count, 0);

    // A parent whose key is a distinct string, and a nullable foreign key.
    ciphers := select(db, Vault_Cipher, order_by = #code it.uuid); defer free_rows(ciphers);
    of_cipher, e5 := load_one(db, ciphers, Vault_Folder);
    defer free_loaded(*of_cipher);
    expect_equal(e5.kind, Sqlite_Error_Kind.NONE);
    expect_equal(of_cipher.of[0].name, "kid");
    expect(of_cipher.of[1] == null);
} @test

text_key_relations_with_many_parents_hit_the_right_ones :: (t: *Test) {
    // Enough keys that some share a slot in the lookup, so a wrong probe gives a parent someone else's rows.
    db := vault_db(); defer close(*db);
    exec(db, "delete from vault_users; delete from vault_folders");
    exec(db, #string SQL
        with recursive n(i) as (select 1 union all select i + 1 from n where i < 500)
        insert into vault_users(uuid, email) select 'user-' || i, 'mail-' || i from n;
        insert into vault_folders(uuid, name, owner) select 'f-' || rowid, 'folder of ' || uuid, uuid from vault_users;
    SQL);
    users := select(db, Vault_User); defer free_rows(users);
    expect_equal(users.count, 500);
    folders, e1 := load_many(db, users, Vault_Folder);
    defer free_loaded(*folders);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE, e1.message);
    wrong := 0;
    for users {
        group := folders.groups[it_index];
        if group.count != 1 || group[0].owner.value != it.uuid wrong += 1;
    }
    expect_equal(wrong, 0);
    owners, e2 := load_one(db, folders.rows, Vault_User);
    defer free_loaded(*owners);
    wrong = 0;
    for folders.rows {
        owner := owners.of[it_index];
        if !owner || owner.uuid != it.owner.value wrong += 1;
    }
    expect_equal(wrong, 0);
} @test

Checked_Vault :: Type.[Vault_User, Vault_Folder, Vault_Cipher];

checked_sql_knows_a_text_id_column :: (t: *Test) {
    #run check_sql(Checked_Vault, "select uuid from vault_folders where owner = ?");
    checked :: #bake_arguments fetch_checked(schema = Checked_Vault);
    db := vault_db(); defer close(*db);
    Row :: struct { uuid: string; owner: Orm_Id(Vault_User, string); }
    rows, err := checked(db, Row, "select uuid, owner from vault_folders where owner = ? order by uuid", "u-1");
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(rows.count, 2);
    expect_equal(rows[1].owner.value, "u-1");
} @test

// ---- A key that is itself an Orm_Id: one row per parent, as in vaultwarden's two_factor and paperless's UiSettings ----

Org_Profile :: struct @table(profiles) {
    owner: Orm_Id(Org); @primary_key
    bio:   string;
}

Org_Note :: struct @table(profile_notes) {
    id:      s64; @primary_key
    profile: Orm_Id(Org_Profile);
    text:    string;
}

load_many_from_a_parent_keyed_by_an_orm_id :: (t: *Test) {
    db := memory_db(); defer close(*db);
    err := create_tables(db, Type.[Org, Org_Profile, Org_Note]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    exec(db, "insert into orgs(id, name) values (7, 'a'), (8, 'b'); insert into profiles(owner, bio) values (7, 'p7'), (8, 'p8'); insert into profile_notes(profile, text) values (8, 'n8'), (7, 'n7')");
    profiles := select(db, Org_Profile, order_by = #code it.owner); defer free_rows(profiles);
    notes, e := load_many(db, profiles, Org_Note);
    defer free_loaded(*notes);
    expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
    expect_equal(notes.groups[0].count, 1);
    expect_equal(notes.groups[0][0].text, "n7");
    expect_equal(notes.groups[1][0].text, "n8");
} @test

// ---- Conflicts ignored: karakeep .onConflictDoNothing() (tags.ts:268, lists.ts:1363), newpipe OnConflictStrategy.IGNORE, campfire room.rb insert_all ----

Attached :: struct @table(attached) @primary_key(item,tag) {
    item: int;
    tag:  int;
    note: string;
}

Ignored_Tag :: struct @table(ignored_tags) {
    id:   s64;    @primary_key
    name: string; @unique
    org:  Orm_Nullable(Orm_Id(Org));
}

insert_or_ignore_keeps_what_is_there_and_counts_what_went_in :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Org, Attached, Ignored_Tag]);

    n, err := insert_or_ignore(db, Attached.[.{1, 1, "first"}, .{1, 2, "first"}, .{1, 1, "again in one call"}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(n, 2);
    n, err = insert_or_ignore(db, Attached.[.{1, 2, "second"}, .{2, 2, "second"}]);
    expect_equal(n, 1);
    expect_equal(raw_int(db, "select count(*) from attached"), 3);
    expect_equal(raw_text(db, "select note from attached where item = 1 and tag = 2"), "first");

    // A rowid key is assigned, and a unique column conflicts just as a key does.
    n, err = insert_or_ignore(db, Ignored_Tag.[.{name = "a"}, .{name = "b"}, .{name = "a"}]);
    expect_equal(n, 2);
    expect_equal(raw_int(db, "select max(id) from ignored_tags"), 2);
} @test

insert_or_ignore_still_fails_on_other_constraints_and_undoes_itself :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Org, Attached, Ignored_Tag]);
    rows := Ignored_Tag.[.{name = "a"}, .{name = "b", org = some(Orm_Id(Org).{99})}];
    n, err := insert_or_ignore(db, rows);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(n, 0);
    expect_equal(raw_int(db, "select count(*) from ignored_tags"), 0);
    expect(!in_transaction(db));

    // Inside a transaction of yours, it undoes only its own rows.
    outer: Sqlite_Error;
    for transaction(db, *outer) {
        insert_or_ignore(db, Ignored_Tag.[.{name = "kept"}]);
        _, inner := insert_or_ignore(db, rows);
        expect_equal(inner.kind, Sqlite_Error_Kind.CONSTRAINT);
        expect(in_transaction(db));
    }
    expect_equal(outer.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from ignored_tags"), 1);
    expect_equal(raw_text(db, "select name from ignored_tags"), "kept");
} @test

// ---- A list of one thing: paperless values_list (123 uses), campfire pluck, karakeep .select({ id }) ----

list_db :: () -> Sqlite_Db {
    db := memory_db();
    create_tables(db, Type.[Org, Person]);
    exec(db, #string SQL
        insert into orgs(id, name) values (1, 'o');
        insert into people(id, email_address, age, nick, state, perm, org, score) values
            (1, 'a@x', 30, 'A', 0, 0, 1, 0), (2, 'b@x', 40, null, 0, 0, null, 0), (3, 'c@x', 50, 'C', 5, 0, 1, 0);
    SQL);
    return db;
}

select_values_reads_one_thing_from_each_row :: (t: *Test) {
    db := list_db(); defer close(*db);
    min := 35;

    ids, e1 := select_values(db, s64, Person, #code it.id, #code it.age > min, order_by = #code desc(it.id));
    defer free_values(ids);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE);
    expect_equal(ids.count, 2);
    expect_equal(ids[0], 3);
    expect_equal(ids[1], 2);

    // An expression, with strings that outlive the statement.
    names, e2 := select_values(db, string, Person, #code upper(it.email), order_by = #code it.id);
    defer free_values(names);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE);
    exec(db, "delete from people");
    expect_equal(names.count, 3);
    expect_equal(names[2], "C@X");
} @test

select_values_pages_and_takes_any_value_type :: (t: *Test) {
    db := list_db(); defer close(*db);
    page, e1 := select_values(db, int, Person, #code it.age, order_by = #code it.age, limit = 1, offset = 1);
    defer free_values(page);
    expect_equal(page.count, 1);
    expect_equal(page[0], 40);

    nicks, e2 := select_values(db, Orm_Nullable(string), Person, #code it.nick, order_by = #code it.id);
    defer free_values(nicks);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(nicks[0].value, "A");
    expect(!nicks[1].has_value);

    orgs, e3 := select_values(db, Orm_Id(Org), Person, #code it.org, #code it.org != null);
    defer free_values(orgs);
    expect_equal(e3.kind, Sqlite_Error_Kind.NONE);
    expect_equal(orgs.count, 2);
    expect_equal(orgs[0].value, 1);

    // Ready to go straight into another filter.
    again, e4 := select(db, Person, #code in(it.org, orgs));
    defer free_rows(again);
    expect_equal(again.count, 2);

    // Reads are as strict here as everywhere: a NULL into something that can't hold one.
    bad, e5 := select_values(db, string, Person, #code it.nick);
    expect_equal(e5.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(bad.count, 0);
} @test

fetch_values_reads_one_raw_column :: (t: *Test) {
    db := list_db(); defer close(*db);
    ages, e1 := fetch_values(db, int, "select age from people where age > ? order by age", 35);
    defer free_values(ages);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE);
    expect_equal(ages.count, 2);
    expect_equal(ages[1], 50);

    mails, e2 := fetch_values(db, string, "select email_address from people order by id");
    defer free_values(mails);
    exec(db, "delete from people");
    expect_equal(mails[1], "b@x");

    two, e3 := fetch_values(db, int, "select id, age from people");
    expect_equal(e3.kind, Sqlite_Error_Kind.MISMATCH);
    expect(contains(e3.message, "returns 2"), e3.message);

    missing, e4 := fetch_values(db, int, "select age from people where id = ?");
    expect_equal(e4.kind, Sqlite_Error_Kind.RANGE);

    broken, e5 := fetch_values(db, int, "select nope from people");
    expect_equal(e5.kind, Sqlite_Error_Kind.ERROR);
} @test

// ---- A search form: paperless filters.py, calibre-web cps/db.py fill_indexpage (filter, then count, then page) ----

Form_State :: enum u8 { OPEN; DONE = 5; }

Form_Doc :: struct @table(form_docs) {
    id:      s64;    @primary_key
    title:   string;
    state:   Form_State; @as_text
    level:   Form_State;
    deleted: Orm_Nullable(s64);
}

form_db :: () -> Sqlite_Db {
    db := memory_db();
    create_table(db, Form_Doc);
    exec(db, #string SQL
        create table form_tags(doc int, tag int);
        insert into form_docs(id, title, state, level, deleted) values
            (1, 'alpha', 'DONE', 5, null), (2, 'beta', 'OPEN', 0, null), (3, 'gamma', 'DONE', 0, 9), (4, 'delta', 'OPEN', 5, null);
        insert into form_tags values (1, 7), (2, 7), (3, 7), (4, 8);
    SQL);
    return db;
}

dynamic_ids :: (db: Sqlite_Db, q: Orm_Expr(Form_Doc)) -> string, Sqlite_Error {
    rows, err := select_dynamic(db, Form_Doc, sorted(q, Orm_Columns(Form_Doc).{}.id));
    defer free_rows(rows);
    b: String_Builder;
    for rows print_to_builder(*b, "%,", it.id);
    return builder_to_string(*b,, temp), err;
}

a_form_can_start_from_every_row_or_nothing :: (t: *Test) {
    db := form_db(); defer close(*db);
    Docs: Orm_Columns(Form_Doc);

    q := every_row(Form_Doc);
    text, err := dynamic_ids(db, q);
    expect_equal(text, "1,2,3,4,");
    q = q & is_null(Docs.deleted);
    expect_equal(q.sql, "(\"deleted\" IS NULL)");
    text, err = dynamic_ids(db, q);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,2,4,");
    q = q & (Docs.title == "beta");
    text, err = dynamic_ids(db, q);
    expect_equal(text, "2,");

    // The zero value starts the same way.
    z: Orm_Expr(Form_Doc);
    z = z & is_null(Docs.deleted);
    text, err = dynamic_ids(db, z);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,2,4,");
    z = (Docs.title == "gamma") & every_row(Form_Doc);
    text, err = dynamic_ids(db, z);
    expect_equal(text, "3,");

    // Or: anything or every row is every row, and adding nothing to a condition leaves it.
    text, err = dynamic_ids(db, every_row(Form_Doc) | (Docs.title == "beta"));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,2,3,4,");
    text, err = dynamic_ids(db, (Docs.title == "beta") | every_row(Form_Doc));
    expect_equal(text, "1,2,3,4,");
    empty: Orm_Expr(Form_Doc);
    text, err = dynamic_ids(db, empty | (Docs.title == "beta"));
    expect_equal(text, "2,");

    // Not every row is no row.
    text, err = dynamic_ids(db, not_of(every_row(Form_Doc)));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "");

    // And a condition never got is still refused, rather than matching every row.
    _, refused := select_dynamic(db, Form_Doc, empty & empty);
    expect_equal(refused.kind, Sqlite_Error_Kind.MISUSE);
    _, refused2 := select_dynamic(db, Form_Doc, not_of(empty));
    expect_equal(refused2.kind, Sqlite_Error_Kind.MISUSE);
} @test

dynamic_values_of_a_condition_stay_in_order :: (t: *Test) {
    db := form_db(); defer close(*db);
    Docs: Orm_Columns(Form_Doc);
    q := every_row(Form_Doc) & (Docs.title == "alpha") | (Docs.title == "delta");
    q = (q & is_null(Docs.deleted)) & (Docs.level == Form_State.DONE);
    text, err := dynamic_ids(db, q);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,4,");
} @test

dynamic_filter_on_an_enum_stored_as_text_compares_its_name :: (t: *Test) {
    db := form_db(); defer close(*db);
    Docs: Orm_Columns(Form_Doc);
    text, err := dynamic_ids(db, Docs.state == Form_State.DONE);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,3,");
    // One stored as a number stays a number.
    text, err = dynamic_ids(db, Docs.level == Form_State.DONE);
    expect_equal(text, "1,4,");
    text, err = dynamic_ids(db, is_in(Docs.state, Form_State.[.OPEN]));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "2,4,");
    text, err = dynamic_ids(db, is_in(Docs.level, Form_State.[.OPEN]));
    expect_equal(text, "2,3,");
} @test

is_in_takes_a_list_and_an_empty_one_matches_nothing :: (t: *Test) {
    db := form_db(); defer close(*db);
    Docs: Orm_Columns(Form_Doc);
    text, err := dynamic_ids(db, is_in(Docs.title, string.["beta", "gamma", "no \" such"]));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "2,3,");
    text, err = dynamic_ids(db, is_in(Docs.id, s64.[4, 1]) & is_null(Docs.deleted));
    expect_equal(text, "1,4,");
    none: [] string;
    text, err = dynamic_ids(db, is_in(Docs.title, none));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "");
} @test

sql_condition_reaches_what_columns_cannot :: (t: *Test) {
    db := form_db(); defer close(*db);
    Docs: Orm_Columns(Form_Doc);
    tag := 7;
    has_tag := sql_condition(Form_Doc, "id IN (SELECT doc FROM form_tags WHERE tag = ?)", tag);
    text, err := dynamic_ids(db, is_null(Docs.deleted) & has_tag);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,2,");

    // Each kind of argument, in order, with what comes before it.
    nothing: Orm_Nullable(int);
    id := Orm_Id(Org).{2};
    small: u8 = 3;
    text, err = dynamic_ids(db, (Docs.title != "x") & sql_condition(Form_Doc, "id = ? OR id = ? OR title = ? OR id IS ? OR id = ?", id, small, "alpha", nothing, true));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(text, "1,2,3,");

    // The wrong number of values can't quietly become a NULL, or shift LIMIT and OFFSET along.
    _, e2 := select_dynamic(db, Form_Doc, sql_condition(Form_Doc, "id = ?"));
    expect_equal(e2.kind, Sqlite_Error_Kind.RANGE);
    expect(contains(e2.message, "takes 1 parameter"), e2.message);
    _, e3 := count_dynamic(db, Form_Doc, sql_condition(Form_Doc, "id = 1", 5));
    expect_equal(e3.kind, Sqlite_Error_Kind.RANGE);
    _, e4 := count_dynamic(db, Form_Doc, sql_condition(Form_Doc, "id = ?"));
    expect_equal(e4.kind, Sqlite_Error_Kind.RANGE);
} @test

count_dynamic_is_the_total_behind_a_page :: (t: *Test) {
    db := form_db(); defer close(*db);
    Docs: Orm_Columns(Form_Doc);
    q := is_null(Docs.deleted);
    page, e1 := select_dynamic(db, Form_Doc, limited(sorted(q, Docs.id), 1, offset = 1));
    defer free_rows(page);
    expect_equal(page.count, 1);
    expect_equal(page[0].id, 2);
    total, e2 := count_dynamic(db, Form_Doc, limited(sorted(q, Docs.id), 1, offset = 1));
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message);
    expect_equal(total, 3);
    all, e3 := count_dynamic(db, Form_Doc, every_row(Form_Doc));
    expect_equal(all, 4);
    none: Orm_Expr(Form_Doc);
    _, e4 := count_dynamic(db, Form_Doc, none);
    expect_equal(e4.kind, Sqlite_Error_Kind.MISUSE);
} @test

// ---- Code in a migration: gotify database.go fillMissingSortKeys, headscale db.go, paperless RunPython, newpipe Migrations.kt ----

Code_Migration_Failure :: "the rule said no";

fill_sort_keys :: (db: Sqlite_Db) -> Sqlite_Error {
    // Written the long way round on purpose: a loop in the program, through the ORM's own calls, on the migrating connection.
    Row :: struct { id: int; name: string; }
    rows, err := fetch(db, Row, "select id, name from apps order by name desc");
    defer free_rows(rows);
    if err.kind return err;
    for rows {
        e := exec(db, "update apps set sort_key = ? where id = ?", tprint("k%", it_index), it.id);
        if e.kind return e;
    }
    return .{};
}

refuse_after_writing :: (db: Sqlite_Db) -> Sqlite_Error {
    exec(db, "update apps set sort_key = 'written by the failed step'");
    out: Sqlite_Error;
    out.kind = .ERROR;
    out.message = Code_Migration_Failure;
    return out;
}

code_migrations :: () -> [] Orm_Migration {
    list := NewArray(2, Orm_Migration,, temp);
    list[0] = .{1, "0001_apps.sql", "create table apps(id integer primary key, name text); insert into apps(name) values ('a'), ('b');"};
    list[1] = .{2, "0002_sort.sql", "alter table apps add column sort_key text;"};
    return list;
}

migration_code_runs_after_its_sql_and_once :: (t: *Test) {
    db := memory_db(); defer close(*db);
    applied, err := migrate(db, code_migrations(), code = Orm_Migration_Code.[.{2, fill_sort_keys}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(applied, 2);
    // Descending by name, as the procedure does it.
    expect_equal(raw_text(db, "select sort_key from apps where name = 'b'"), "k0");
    expect_equal(raw_text(db, "select sort_key from apps where name = 'a'"), "k1");

    exec(db, "update apps set sort_key = 'kept'");
    applied, err = migrate(db, code_migrations(), code = Orm_Migration_Code.[.{2, fill_sort_keys}]);
    expect_equal(applied, 0);
    expect_equal(raw_text(db, "select sort_key from apps where name = 'b'"), "kept");
} @test

a_failed_migration_procedure_undoes_its_sql_and_runs_again_next_time :: (t: *Test) {
    db := memory_db(); defer close(*db);
    applied, err := migrate(db, code_migrations(), code = Orm_Migration_Code.[.{2, refuse_after_writing}]);
    expect_equal(applied, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "0002_sort.sql"), err.message);
    expect(contains(err.message, Code_Migration_Failure), err.message);
    expect(!in_transaction(db));
    // Neither the ALTER nor the ledger row stayed.
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('apps') where name = 'sort_key'"), 0);
    expect_equal(raw_int(db, "select count(*) from orm_migrations"), 1);

    applied, err = migrate(db, code_migrations(), code = Orm_Migration_Code.[.{2, fill_sort_keys}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(applied, 1);
    expect_equal(raw_text(db, "select sort_key from apps where name = 'b'"), "k0");
} @test

migration_code_for_an_unknown_version_is_refused :: (t: *Test) {
    db := memory_db(); defer close(*db);
    applied, err := migrate(db, code_migrations(), code = Orm_Migration_Code.[.{3, fill_sort_keys}]);
    expect_equal(applied, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'apps'"), 0);
} @test

migration_code_runs_for_a_file_with_only_a_comment_and_outside_a_transaction :: (t: *Test) {
    db := memory_db(); defer close(*db);
    list := NewArray(2, Orm_Migration,, temp);
    list[0] = .{1, "0001.sql", "create table apps(id integer primary key, name text, sort_key text); insert into apps(name) values ('a');"};
    list[1] = .{2, "0002.sql", "-- orm: no-transaction\n-- Filled by fill_sort_keys.\n"};
    applied, err := migrate(db, list, code = Orm_Migration_Code.[.{2, fill_sort_keys}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(applied, 2);
    expect_equal(raw_text(db, "select sort_key from apps"), "k0");
    expect_equal(raw_int(db, "select count(*) from orm_migrations where version = 2"), 1);
} @test

// ---- Many-to-many: calibre-web cps/db.py secondary=, paperless ManyToManyField, karakeep tagsOnBookmarks, newpipe playlist_stream_join ----

Song :: struct @table(songs) { id: s64; @primary_key name: string; }
Playlist :: struct @table(playlists) { id: s64; @primary_key name: string; }
Playlist_Song :: struct @table(playlist_songs) @primary_key(playlist,position) {
    playlist: Orm_Id(Playlist); @on_delete(cascade)
    position: int;
    song:     Orm_Nullable(Orm_Id(Song));
}

// Both foreign keys point at one model, so they have to be named.
Song_Link :: struct @table(song_links) @primary_key(from_song,to_song) {
    from_song: Orm_Id(Song);
    to_song:   Orm_Id(Song);
}

playlist_db :: () -> Sqlite_Db {
    db := memory_db();
    create_tables(db, Type.[Song, Playlist, Playlist_Song, Song_Link]);
    exec(db, #string SQL
        insert into songs(id, name) values (1, 'one'), (2, 'two'), (3, 'three');
        insert into playlists(id, name) values (10, 'p'), (11, 'q'), (12, 'empty');
        insert into playlist_songs(playlist, position, song) values (10, 2, 1), (10, 1, 3), (11, 1, 1), (10, 3, null);
        insert into song_links(from_song, to_song) values (1, 3), (1, 2), (3, 1);
    SQL);
    return db;
}

load_through_groups_rows_by_parent_in_the_link_order :: (t: *Test) {
    db := playlist_db(); defer close(*db);
    lists := select(db, Playlist, order_by = #code it.id); defer free_rows(lists);

    songs, err := load_through(db, lists, Playlist_Song, Song, order_by = #code it.position);
    defer free_loaded(*songs);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    // Position 1 is song 3, position 2 is song 1, and position 3's NULL has no row.
    expect_equal(songs.groups[0].count, 2);
    expect_equal(songs.groups[0][0].name, "three");
    expect_equal(songs.groups[0][1].name, "one");
    expect_equal(songs.groups[1].count, 1);
    expect_equal(songs.groups[1][0].name, "one");
    expect_equal(songs.groups[2].count, 0);
    // A song on two playlists is one row, read once.
    expect_equal(songs.rows.count, 2);
    expect(songs.groups[0][1] == songs.groups[1][0]);

    // The key's own order would look right by luck above, so this one goes against it.
    backwards, err2 := load_through(db, lists, Playlist_Song, Song, order_by = #code desc(it.position));
    defer free_loaded(*backwards);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE, err2.message);
    expect_equal(backwards.groups[0][0].name, "one");
    expect_equal(backwards.groups[0][1].name, "three");
} @test

load_through_runs_two_statements_however_many_rows :: (t: *Test) {
    db := playlist_db(); defer close(*db);
    lists := select(db, Playlist); defer free_rows(lists);
    statements := count_statements(db, #code {
        songs, err := load_through(db, lists, Playlist_Song, Song);
        free_loaded(*songs);
    });
    expect_equal(statements, 2);
} @test

load_through_names_the_keys_when_both_point_at_one_model :: (t: *Test) {
    db := playlist_db(); defer close(*db);
    songs := select(db, Song, order_by = #code it.id); defer free_rows(songs);
    targets, err := load_through(db, songs, Song_Link, Song, parent_key = #code it.from_song, child_key = #code it.to_song, order_by = #code it.to_song);
    defer free_loaded(*targets);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(targets.groups[0].count, 2);
    expect_equal(targets.groups[0][0].name, "two");
    expect_equal(targets.groups[0][1].name, "three");
    expect_equal(targets.groups[1].count, 0);
    expect_equal(targets.groups[2][0].name, "one");

    sources, err2 := load_through(db, songs, Song_Link, Song, parent_key = #code it.to_song, child_key = #code it.from_song);
    defer free_loaded(*sources);
    expect_equal(sources.groups[1][0].name, "one");
} @test

load_through_copes_with_a_repeated_parent_and_no_parents_and_frees_twice :: (t: *Test) {
    db := playlist_db(); defer close(*db);
    lists := select(db, Playlist, #code it.id == 10); defer free_rows(lists);
    twice := Playlist.[lists[0], lists[0]];
    songs, err := load_through(db, twice, Playlist_Song, Song, order_by = #code it.position);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(songs.groups[0].count, 2);
    expect_equal(songs.groups[1].count, 2);
    expect_equal(songs.groups[1][1].name, "one");
    free_loaded(*songs);
    free_loaded(*songs);
    expect_equal(songs.rows.count, 0);

    none: [] Playlist;
    empty, err2 := load_through(db, none, Playlist_Song, Song);
    defer free_loaded(*empty);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(empty.groups.count, 0);
} @test

load_through_works_with_text_keys :: (t: *Test) {
    Vault_Link :: struct @table(vault_links) @primary_key(owner,folder) {
        owner:  Orm_Id(Vault_User, string);
        folder: Orm_Id(Vault_Folder, string);
    }
    db := vault_db(); defer close(*db);
    create_table(db, Vault_Link);
    exec(db, "insert into vault_links values ('u-1', 'f-2'), ('u-3', 'f-1'), ('u-1', 'f-1')");
    users := select(db, Vault_User, order_by = #code it.email); defer free_rows(users);
    folders, err := load_through(db, users, Vault_Link, Vault_Folder, order_by = #code it.folder);
    defer free_loaded(*folders);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(folders.groups[0].count, 2);
    expect_equal(folders.groups[0][0].name, "root");
    expect_equal(folders.groups[1].count, 0);
    expect_equal(folders.groups[2][0].name, "root");
} @test

// ---- Writers under contention: paperless custom.py transaction_mode IMMEDIATE, campfire database.yml, headscale TxLockImmediate ----

Lock_Row :: struct @table(lock_rows) { id: s64; @primary_key n: int; }

a_transaction_takes_the_write_lock_at_the_start_by_default :: (t: *Test) {
    path := test_file(t, "lock.db");
    a, e1 := open_database(path, wal = true);
    defer close(*a);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE);
    b, e2 := open_database(path, busy_milliseconds = 0);
    defer close(*b);
    create_table(a, Lock_Row);

    err: Sqlite_Error;
    for transaction(a, *err) {
        // Nothing written yet, and the lock is already held.
        _, blocked := insert_id(b, Lock_Row.{n = 1});
        expect_equal(blocked.kind, Sqlite_Error_Kind.BUSY);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);

    // A transaction that asks for it can read alongside a writer, as it always could.
    for transaction(a, *err, mode = .DEFERRED) {
        _, free_to_write := insert_id(b, Lock_Row.{n = 2});
        expect_equal(free_to_write.kind, Sqlite_Error_Kind.NONE);
    }
    expect_equal(raw_int(a, "select count(*) from lock_rows"), 1);
} @test

why_read_then_write_needs_the_lock_first :: (t: *Test) {
    path := test_file(t, "upgrade.db");
    a := open_database(path, wal = true, busy_milliseconds = 30000);
    defer close(*a);
    b := open_database(path);
    defer close(*b);
    create_table(a, Lock_Row);
    insert_id(a, Lock_Row.{n = 1});

    // SQLite's own rule, so this checks the reason for the default above: a read snapshot that has gone stale can't be
    // upgraded, and no timeout helps, since waiting wouldn't change that. A 30 second timeout returning at once is the proof.
    started := current_time_monotonic();
    err: Sqlite_Error;
    for transaction(a, *err, mode = .DEFERRED) {
        _, reading := query_value(a, int, "select n from lock_rows");
        insert_id(b, Lock_Row.{n = 2});
        _, stale := insert_id(a, Lock_Row.{n = 3});
        expect_equal(stale.kind, Sqlite_Error_Kind.BUSY);
    }
    expect(to_milliseconds(current_time_monotonic() - started) < 10000);

    // The default does the same work, in the order that can't fail.
    for transaction(a, *err) {
        _, reading := query_value(a, int, "select n from lock_rows");
        _, fine := insert_id(a, Lock_Row.{n = 4});
        expect_equal(fine.kind, Sqlite_Error_Kind.NONE);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
} @test
