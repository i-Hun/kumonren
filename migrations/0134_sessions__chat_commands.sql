-- Owner: packages/sessions. Undo and manual compaction.

-- An undone turn stays in the transcript. The value is the request key of the
-- command, so that a repeated command changes nothing.
alter table sessions.turn add column undone_by text;

-- The last message of the exchange that a person asked to compact through.
alter table sessions.session add column compact_sequence bigint;
