CREATE TABLE people(id TEXT PRIMARY KEY, name TEXT NOT NULL, picture TEXT);
CREATE TABLE sessions(digest TEXT PRIMARY KEY, person TEXT NOT NULL REFERENCES people(id), expires INTEGER NOT NULL);
CREATE TABLE chats(id TEXT PRIMARY KEY, title TEXT NOT NULL, members TEXT NOT NULL CHECK(json_valid(members)), created INTEGER NOT NULL);
CREATE TABLE messages(seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, chat TEXT NOT NULL REFERENCES chats(id), sender TEXT NOT NULL REFERENCES people(id), body TEXT NOT NULL, sent INTEGER NOT NULL, event TEXT NOT NULL UNIQUE);
CREATE INDEX messages_chat_seq ON messages(chat,seq);
CREATE INDEX sessions_person ON sessions(person);
