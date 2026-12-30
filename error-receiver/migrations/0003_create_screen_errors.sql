-- One row for each kind of error in the screens. places is JSON: [[file, line, column], ...] in the built files,
-- which are different in each version, so the commit is part of the key.
CREATE TABLE screen_errors (
  places TEXT NOT NULL,
  error_class TEXT NOT NULL,
  commit_sha TEXT NOT NULL,
  detail TEXT,
  screen TEXT,
  count INTEGER NOT NULL DEFAULT 1,
  first_seen TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  last_seen TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  PRIMARY KEY (places, error_class, commit_sha)
) WITHOUT ROWID;
