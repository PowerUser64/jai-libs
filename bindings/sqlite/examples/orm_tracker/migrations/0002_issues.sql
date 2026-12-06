CREATE TABLE issues (
    id INTEGER PRIMARY KEY,
    project INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    status TEXT NOT NULL,
    assignee INTEGER REFERENCES people(id) ON DELETE SET NULL,
    opened INTEGER NOT NULL DEFAULT (unixepoch())
) STRICT;

CREATE INDEX issues_project_idx ON issues (project);
