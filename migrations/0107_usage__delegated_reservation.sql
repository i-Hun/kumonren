-- Owner: packages/usage.
-- An executor may spend another turn's budget. Before shared image billing,
-- each image was billed to its own turn, including those made by executors.
alter table usage.reservation add column delegated boolean not null default false;
