-- Owner: packages/delegation. An old split has no recorded call id. Its held
-- call can bind it on replay without changing the digest or executor ids.
alter table delegation.part
  drop constraint part_lead_turn_id_fkey,
  drop constraint part_pkey,
  add column call_id text not null default '',
  add column instructions text not null default '',
  add column agent text not null default '';

alter table delegation.split
  drop constraint split_pkey,
  add column call_id text not null default '',
  add column background boolean not null default false,
  add primary key (lead_turn_id, call_id);

alter table delegation.part
  add primary key (lead_turn_id, call_id, position),
  add foreign key (lead_turn_id, call_id)
    references delegation.split (lead_turn_id, call_id) on update cascade;
