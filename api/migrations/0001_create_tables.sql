-- Booleans are 0 or 1. Times are UTC, such as 2026-12-25T01:02:03.456Z.
CREATE TABLE wallpapers (
  id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  src TEXT NOT NULL,
  price INTEGER NOT NULL,
  is_default_solo INTEGER NOT NULL DEFAULT 0,
  is_default_multi INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE musics (
  id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  artist TEXT NOT NULL,
  src TEXT NOT NULL,
  image TEXT,
  price INTEGER NOT NULL,
  is_default INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  email TEXT NOT NULL UNIQUE,
  birthday TEXT,
  coin INTEGER NOT NULL DEFAULT 0,
  provider TEXT NOT NULL,
  uid TEXT NOT NULL,
  solo_wallpaper_id INTEGER REFERENCES wallpapers (id),
  multi_wallpaper_id INTEGER REFERENCES wallpapers (id),
  is_new_user INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  UNIQUE (provider, uid)
) STRICT;

-- token_hash is the SHA-256 of the token, so what is saved here cannot be used to log in.
CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  expires_at TEXT NOT NULL
) STRICT, WITHOUT ROWID;
CREATE INDEX index_sessions_on_user_id ON sessions (user_id);

CREATE TABLE wallpaper_purchases (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  wallpaper_id INTEGER NOT NULL REFERENCES wallpapers (id)
) STRICT;
CREATE INDEX index_wallpaper_purchases_on_user_id ON wallpaper_purchases (user_id);

CREATE TABLE music_purchases (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  music_id INTEGER NOT NULL REFERENCES musics (id)
) STRICT;
CREATE INDEX index_music_purchases_on_user_id ON music_purchases (user_id);

-- music_order is a JSON array of the ids of musics.
CREATE TABLE playlists (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL UNIQUE REFERENCES users (id) ON DELETE CASCADE,
  name TEXT,
  music_order TEXT NOT NULL
) STRICT;

CREATE TABLE playlist_musics (
  id INTEGER PRIMARY KEY,
  playlist_id INTEGER NOT NULL REFERENCES playlists (id) ON DELETE CASCADE,
  music_id INTEGER NOT NULL REFERENCES musics (id)
) STRICT;
CREATE INDEX index_playlist_musics_on_playlist_id ON playlist_musics (playlist_id);
