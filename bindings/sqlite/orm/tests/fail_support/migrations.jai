// Migrations and functions shared by the compile-fail tests of SQL checked against migrations (compile_fail/extra_*).
#load "models.jai";

Note :: struct @table(x_notes) { id: s64; @primary_key title: string; author: string; }
NOTE_SCHEMA :: Type.[Note];

// Tables, a view and a trigger's table that no model has, and a column renamed.
MIGRATIONS :: Orm_Migration.[
    .{1, "0001_notes.sql", "CREATE TABLE x_notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL, writer TEXT NOT NULL) STRICT;"},
    .{2, "0002_search.sql", "CREATE VIRTUAL TABLE x_search USING fts5(title, content); CREATE VIEW x_by_author AS SELECT writer AS author, count(*) AS notes FROM x_notes GROUP BY writer;"},
    .{3, "0003_audit.sql", "CREATE TABLE x_audit (note INTEGER NOT NULL, said TEXT NOT NULL); CREATE TRIGGER x_notes_audit AFTER INSERT ON x_notes BEGIN INSERT INTO x_audit (note, said) VALUES (new.id, 'added'); END;"},
    .{4, "0004_author.sql", "ALTER TABLE x_notes RENAME COLUMN writer TO author;"},
];
FUNCTIONS :: Orm_Function.[.{"x_shout", 1}];
INDEXED :: Orm_Migration.[
    .{1, "0001_notes.sql", "CREATE TABLE x_notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL) STRICT;"},
    .{2, "0002_loud.sql", "CREATE INDEX x_notes_loud ON x_notes (x_shout(title));"},
];
from_migrations :: #bake_arguments fetch_checked(schema = NOTE_SCHEMA, migrations = MIGRATIONS, functions = FUNCTIONS);

Hit    :: struct { id: s64; title: string; }
Author :: struct { author: string; notes: int; }
Audit  :: struct { note: s64; said: string; }
Loud   :: struct { loud: string; }
