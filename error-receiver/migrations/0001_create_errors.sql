-- One row for each kind of error. The line is not part of the key: unrelated edits move it.
CREATE TABLE errors (
  app TEXT NOT NULL,
  error_class TEXT NOT NULL,
  file TEXT NOT NULL,
  method TEXT NOT NULL,
  line INTEGER NOT NULL,
  route TEXT,
  detail TEXT,
  commit_sha TEXT,
  count INTEGER NOT NULL DEFAULT 1,
  first_seen TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  last_seen TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  PRIMARY KEY (app, error_class, file, method)
);
