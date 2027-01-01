-- Owner: packages/sessions. When the connector asked last, to the minute. Empty
-- until it asks.
alter table sessions.machine add column seen_at timestamptz;
