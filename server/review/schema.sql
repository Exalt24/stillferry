-- The checksums a reviewer's phone has sent. The files themselves are thrown away.
CREATE TABLE IF NOT EXISTS uploads (checksum TEXT PRIMARY KEY, id TEXT NOT NULL, at INTEGER NOT NULL);
