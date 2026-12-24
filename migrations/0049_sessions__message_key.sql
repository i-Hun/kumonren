-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- The API key that sent a message, NULL for a person. Its turn does not begin
-- when the key has ended. No foreign key: the keys belong to another owner.
alter table sessions.message add column api_key_id text;
