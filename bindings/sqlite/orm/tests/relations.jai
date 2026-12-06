// Stage 6: explicit batch loads, proved to be one statement, and no field access running SQL.

Author :: struct @table(authors) { id: s64; @primary_key name: string; age: int; }
Book :: struct @table(books) {
    id: s64; @primary_key
    writer: Orm_Id(Author); @index @on_delete(cascade)
    title: string;
    editor: Orm_Nullable(Orm_Id(Author));
    rating: int;
}
// One foreign key, so it can be found by type.
Chapter :: struct @table(chapters) { id: s64; @primary_key book: Orm_Id(Book); @index words: int; }
Review :: struct @table(reviews) { id: s64; @primary_key book: Orm_Nullable(Orm_Id(Book)); text: string; }

library_db :: () -> Sqlite_Db {
    db := memory_db();
    assert(create_tables(db, Type.[Author, Book, Chapter, Review]).kind == .NONE);
    exec(db, #string SQL
        insert into authors(id, name, age) values (1, 'Ann', 50), (2, 'Bo', 30), (3, 'Cy', 40);
        insert into books(id, writer, title, editor, rating) values
            (10, 1, 'A1', 2, 5), (11, 1, 'A2', null, 3), (12, 2, 'B1', 1, 4), (13, 1, 'A3', null, 1);
        insert into chapters(id, book, words) values (100, 10, 7), (101, 12, 8), (102, 10, 9);
        insert into reviews(id, book, text) values (1, 10, 'good'), (2, null, 'stray');
    SQL);
    return db;
}

groups_line_up_with_parents_in_one_statement :: (t: *Test) {
    db := library_db(); defer close(*db);
    authors := select(db, Author, order_by = #code it.id); defer free_rows(authors);
    expect_equal(authors.count, 3);
    books: Loaded_Many(Book);
    err: Sqlite_Error;
    n := count_statements(db, #code { books, err = load_many(db, authors, Book, #code it.writer); });
    defer free_loaded(*books);
    expect_equal(n, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(books.groups.count, 3);
    expect_equal(books.groups[0].count, 3);
    expect_equal(books.groups[1].count, 1);
    expect_equal(books.groups[1][0].title, "B1");
    expect_equal(books.groups[2].count, 0);    // No books: empty, and safe to loop over.
    for a, i: authors for books.groups[i] expect_equal(it.writer.value, a.id);
    for books.groups[2] expect(false);
} @test

the_foreign_key_is_found_by_type_when_there_is_one :: (t: *Test) {
    db := library_db(); defer close(*db);
    books := select(db, Book, order_by = #code it.id); defer free_rows(books);
    chapters, err := load_many(db, books, Chapter); defer free_loaded(*chapters);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(chapters.groups[0].count, 2);
    expect_equal(chapters.groups[2].count, 1);
    expect_equal(chapters.groups[2][0].words, 8);
} @test

filter_and_order_within_each_parent :: (t: *Test) {
    db := library_db(); defer close(*db);
    authors := select(db, Author, #code it.id == 1); defer free_rows(authors);
    least := 2;
    books, err := load_many(db, authors, Book, #code it.writer, where = #code it.rating >= least, order_by = #code desc(it.rating));
    defer free_loaded(*books);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(books.groups[0].count, 2);
    expect_equal(books.groups[0][0].title, "A1");
    expect_equal(books.groups[0][1].title, "A2");
} @test

no_parents_runs_nothing_much :: (t: *Test) {
    db := library_db(); defer close(*db);
    none: [] Author;
    books, err := load_many(db, none, Book, #code it.writer); defer free_loaded(*books);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(books.rows.count, 0);
    expect_equal(books.groups.count, 0);
} @test

a_parent_given_twice_gets_the_same_children :: (t: *Test) {
    db := library_db(); defer close(*db);
    one := select(db, Author, #code it.id == 2); defer free_rows(one);
    twice := Author.[one[0], one[0]];
    books, err := load_many(db, twice, Book, #code it.writer); defer free_loaded(*books);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(books.rows.count, 1);
    expect_equal(books.groups[0].count, 1);
    expect_equal(books.groups[1].count, 1);
    expect(books.groups[0].data == books.groups[1].data);
} @test

past_the_bound_variable_limit :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Author, Book]);
    exec(db, "BEGIN");
    exec(db, "insert into authors(id, name, age) select value, 'x', 1 from generate_series(1, 40000)");
    exec(db, "COMMIT");
    if raw_int(db, "select count(*) from authors") != 40000 {
        // generate_series is an optional extension, so build the rows another way if it's not in this build.
        exec(db, "with recursive n(i) as (select 1 union all select i + 1 from n where i < 40000) insert into authors(id, name, age) select i, 'x', 1 from n");
    }
    exec(db, "insert into books(id, writer, title, rating) values (1, 40000, 'last', 1), (2, 1, 'first', 1), (3, 32767, 'past', 1)");
    authors := select(db, Author, order_by = #code it.id); defer free_rows(authors);
    expect_equal(authors.count, 40000);
    books: Loaded_Many(Book);
    err: Sqlite_Error;
    n := count_statements(db, #code { books, err = load_many(db, authors, Book, #code it.writer); });
    defer free_loaded(*books);
    expect_equal(n, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(books.groups[39999][0].title, "last");
    expect_equal(books.groups[0][0].title, "first");
    expect_equal(books.groups[32766][0].title, "past");
    expect_equal(books.groups[1].count, 0);
} @test

load_one_reads_each_parent_once :: (t: *Test) {
    db := library_db(); defer close(*db);
    books := select(db, Book, order_by = #code it.id); defer free_rows(books);
    authors: Loaded_One(Author);
    err: Sqlite_Error;
    n := count_statements(db, #code { authors, err = load_one(db, books, Author, #code it.writer); });
    defer free_loaded(*authors);
    expect_equal(n, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(authors.rows.count, 2);    // Four books, two writers.
    expect_equal(authors.of.count, 4);
    expect_equal(authors.of[0].name, "Ann");
    expect_equal(authors.of[2].name, "Bo");
    expect(authors.of[0] == authors.of[1]);    // The same row, shared.
} @test

load_one_with_a_nullable_key_gives_null :: (t: *Test) {
    db := library_db(); defer close(*db);
    books := select(db, Book, order_by = #code it.id); defer free_rows(books);
    editors, err := load_one(db, books, Author, #code it.editor); defer free_loaded(*editors);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(editors.of[0].name, "Bo");
    expect(editors.of[1] == null);
    expect_equal(editors.of[2].name, "Ann");

    reviews := select(db, Review, order_by = #code it.id); defer free_rows(reviews);
    reviewed, err2 := load_one(db, reviews, Book); defer free_loaded(*reviewed);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(reviewed.of[0].title, "A1");
    expect(reviewed.of[1] == null);
} @test

load_one_with_no_children :: (t: *Test) {
    db := library_db(); defer close(*db);
    none: [] Book;
    authors, err := load_one(db, none, Author, #code it.writer); defer free_loaded(*authors);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(authors.rows.count, 0);
} @test

a_nullable_foreign_key_skips_nulls_from_the_parent_side :: (t: *Test) {
    db := library_db(); defer close(*db);
    books := select(db, Book, order_by = #code it.id); defer free_rows(books);
    reviews, err := load_many(db, books, Review); defer free_loaded(*reviews);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(reviews.rows.count, 1);
    expect_equal(reviews.groups[0][0].text, "good");
} @test

reading_a_member_runs_no_sql :: (t: *Test) {
    db := library_db(); defer close(*db);
    book, _ := find(db, Book, 10); defer free_row(*book);
    total := 0;
    n := count_statements(db, #code {
        total += book.writer.value;
        total += ifx book.editor.has_value then book.editor.value.value else 0;
        total += book.title.count;
    });
    expect_equal(n, 0);
    expect_equal(total, 1 + 2 + 2);
} @test

each_call_is_exactly_its_statements :: (t: *Test) {
    db := library_db(); defer close(*db);
    a := count_statements(db, #code { x := count(db, Book); });
    expect_equal(a, 1);
    b := count_statements(db, #code { row, f := find(db, Book, 10); free_row(*row); });
    expect_equal(b, 1);
    c := count_statements(db, #code { rows := select(db, Book); free_rows(rows); });
    expect_equal(c, 1);
    e: Sqlite_Error;
    d := count_statements(db, #code { for each(db, Book, error = *e) { } });
    expect_equal(d, 1);
    // A loop you write yourself is one per pass, which is plain to see.
    books := select(db, Book); defer free_rows(books);
    f := count_statements(db, #code { for books { o, ok := find(db, it.writer); free_row(*o); } });
    expect_equal(f, 4);
} @test

load_failures_are_values :: (t: *Test) {
    db := library_db(); defer close(*db);
    books := select(db, Book, #code it.id == 10); defer free_rows(books);
    expect_equal(exec(db, "drop table chapters").kind, Sqlite_Error_Kind.NONE);
    chapters, err := load_many(db, books, Chapter);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "no such table: chapters"), err.message);
    expect_equal(chapters.rows.count, 0);
    free_loaded(*chapters);
} @test

foreign_key_cascades_through_load :: (t: *Test) {
    db := library_db(); defer close(*db);
    exec(db, "delete from chapters; delete from reviews; update books set editor = null");
    expect_equal(delete_by_id(db, Author, 1).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from books"), 1);
    expect_equal(raw_text(db, "select title from books"), "B1");
} @test
