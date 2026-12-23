-- Owner: packages/usage.
-- When a request was sent. A send has a deadline, so an old one without a
-- saved answer is abandoned. Null for a row that was not sent, or was sent
-- before this column; then `created_at` stands in.
alter table usage.reservation add column sent_at timestamptz;
