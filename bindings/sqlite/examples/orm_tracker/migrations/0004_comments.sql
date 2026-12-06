CREATE TABLE comments (
    id INTEGER PRIMARY KEY,
    issue INTEGER NOT NULL REFERENCES issues(id) ON DELETE CASCADE,
    author INTEGER NOT NULL REFERENCES people(id),
    body TEXT NOT NULL
) STRICT;

CREATE INDEX comments_issue_idx ON comments (issue);
