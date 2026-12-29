-- Owner: packages/wiki. A destination is chosen by the owner, never inferred.
-- Unknown provenance, including pre-migration excerpts, stays private.
alter table wiki.statement add column whole_source boolean not null default false;

alter table wiki.switch add column guidance text not null default ''
  check (octet_length(guidance) <= 500);

create table wiki.project_link (
  page_id text primary key references wiki.page on delete cascade,
  team text not null references wiki.switch on delete cascade check (team like 'team/%'),
  project text not null check (project ~ '^[a-z0-9-]{1,63}$'),
  review boolean not null default false,
  alias_id text not null default gen_random_uuid()::text,
  processed integer not null default 0,
  lease text not null default '',
  available_at timestamptz not null default clock_timestamp()
);
create index linked_project on wiki.project_link(team, project);

-- Neither the quote, citation, page title nor model output is a team fact.
create table wiki.contribution (
  id text primary key default gen_random_uuid()::text,
  page_id text not null references wiki.project_link on delete cascade,
  field text not null,
  value text not null,
  published boolean not null,
  decided_at timestamptz not null default clock_timestamp(),
  unique (page_id, field, value),
  check (
    (field = 'Release status' and value in ('planned','blocked','delayed','shipped')) or
    (field = 'Version' and value ~ '^(0|[1-9][0-9]{0,2})([.](0|[1-9][0-9]{0,2})){2}$') or
    (field = 'Deadline' and value ~ '^[1-9][0-9]{3}-(0[1-9]|1[012])-(0[1-9]|[12][0-9]|3[01])$')
  )
);

-- A veto survives unlink, re-extraction and page recreation, but not erasure
-- of the owner. Keep no old destination or value in clear text.
create table wiki.veto (
  page_id text not null references wiki.page on delete cascade,
  digest bytea not null,
  primary key (page_id, digest)
);

-- Rights are supplied separately by the hub. This view has no private content.
create view wiki.live_contribution as
select l.team, l.project, l.alias_id, p.scope as owner_scope,
       c.field, c.value, c.decided_at,
       'project-' || substr(l.team, 6) || '.' || l.project as project_id
from wiki.contribution c
join wiki.project_link l on l.page_id = c.page_id
join wiki.page p on p.id = l.page_id and p.version = l.processed
join wiki.switch s on s.scope = p.scope and s.enabled
join wiki.switch t on t.scope = l.team and t.enabled
join wiki.switch i on i.scope = 'installation' and i.enabled
where c.published and not p.deleted and p.kind = 'project' and p.agent = ''
  and p.scope like 'personal/%' and p.title <> '';
