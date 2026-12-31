-- Owner: packages/autonomy. Existing settings keep one level of helpers.
alter table autonomy.person add column delegation_depth integer not null default 1
  check (delegation_depth between 0 and 8);
