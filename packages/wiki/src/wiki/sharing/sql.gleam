//// This module contains the code to run the sql queries defined in
//// `./src/wiki/sharing/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `active` query
/// defined in `./src/wiki/sharing/sql/active.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ActiveRow {
  ActiveRow(page_id: String)
}

/// Runs the `active` query
/// defined in `./src/wiki/sharing/sql/active.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn active(
  db: pog.Connection,
  l_page_id: String,
  l_ease: String,
  l_team: String,
  p_scope: String,
  p_version: Int,
  t_guidance: String,
) -> Result(pog.Returned(ActiveRow), pog.QueryError) {
  let decoder = {
    use page_id <- decode.field(0, decode.string)
    decode.success(ActiveRow(page_id:))
  }

  "select l.page_id from wiki.project_link l
join wiki.page p on p.id = l.page_id
join wiki.switch s on s.scope = p.scope and s.enabled and not s.paused
join wiki.switch t on t.scope = l.team and t.enabled
join wiki.switch i on i.scope = 'installation' and i.enabled
where l.page_id = $1 and l.lease = $2 and l.team = $3 and p.scope = $4
  and p.version = $5 and t.guidance = $6 and l.processed <> p.version
  and not p.deleted and p.title <> '' and p.kind = 'project' and p.agent = ''
  and l.available_at > clock_timestamp()
for share of p, s, t, i for update of l;
"
  |> pog.query
  |> pog.parameter(pog.text(l_page_id))
  |> pog.parameter(pog.text(l_ease))
  |> pog.parameter(pog.text(l_team))
  |> pog.parameter(pog.text(p_scope))
  |> pog.parameter(pog.int(p_version))
  |> pog.parameter(pog.text(t_guidance))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `claim` query
/// defined in `./src/wiki/sharing/sql/claim.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClaimRow {
  ClaimRow(
    page_id: String,
    team: String,
    lease: String,
    scope: String,
    version: Int,
    guidance: String,
  )
}

/// Runs the `claim` query
/// defined in `./src/wiki/sharing/sql/claim.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn claim(
  db: pog.Connection,
) -> Result(pog.Returned(ClaimRow), pog.QueryError) {
  let decoder = {
    use page_id <- decode.field(0, decode.string)
    use team <- decode.field(1, decode.string)
    use lease <- decode.field(2, decode.string)
    use scope <- decode.field(3, decode.string)
    use version <- decode.field(4, decode.int)
    use guidance <- decode.field(5, decode.string)
    decode.success(ClaimRow(
      page_id:,
      team:,
      lease:,
      scope:,
      version:,
      guidance:,
    ))
  }

  "with candidate as (
  select l.page_id, p.scope, p.version, t.guidance
  from wiki.project_link l join wiki.page p on p.id = l.page_id
  join wiki.switch s on s.scope = p.scope and s.enabled and not s.paused
  join wiki.switch t on t.scope = l.team and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where l.processed <> p.version and l.available_at <= clock_timestamp()
    and not p.deleted and p.title <> '' and p.kind = 'project' and p.agent = ''
    and p.scope like 'personal/%'
  order by l.available_at, l.page_id limit 1 for update of l skip locked
)
update wiki.project_link l set lease = gen_random_uuid()::text,
  available_at = clock_timestamp() + interval '5 minutes'
from candidate c where l.page_id = c.page_id
returning l.page_id, l.team, l.lease, c.scope, c.version, c.guidance;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `confirm` query
/// defined in `./src/wiki/sharing/sql/confirm.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn confirm(
  db: pog.Connection,
  c_id: String,
  p_scope: String,
  l_team: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with permitted as (
  select l.page_id from wiki.project_link l
  join wiki.page p on p.id = l.page_id and p.version = l.processed
  join wiki.switch s on s.scope = p.scope and s.enabled
  join wiki.switch t on t.scope = l.team and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where p.scope = $2 and not p.deleted and l.team = $3
    and exists (select 1 from wiki.contribution c where c.id = $1 and c.page_id = l.page_id)
  for share of p, s, t, i for update of l
)
update wiki.contribution set published = true,
  decided_at = case when published then decided_at else clock_timestamp() end
where id = $1 and page_id in (select page_id from permitted);
"
  |> pog.query
  |> pog.parameter(pog.text(c_id))
  |> pog.parameter(pog.text(p_scope))
  |> pog.parameter(pog.text(l_team))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `contribute` query
/// defined in `./src/wiki/sharing/sql/contribute.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn contribute(
  db: pog.Connection,
  l_page_id: String,
  arg_2: List(String),
  arg_3: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into wiki.contribution (page_id, field, value, published)
select l.page_id, f.field, f.value, not l.review
from wiki.project_link l cross join unnest($2::text[], $3::text[]) as f(field, value)
where l.page_id = $1 and not exists (
  select 1 from wiki.veto v where v.page_id = l.page_id and v.digest =
    sha256(convert_to(l.team || '/' || l.project || '/' || f.field || '/' || f.value, 'UTF8'))
)
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(l_page_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `contributors` query
/// defined in `./src/wiki/sharing/sql/contributors.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ContributorsRow {
  ContributorsRow(team: String, owner_scope: String)
}

/// Runs the `contributors` query
/// defined in `./src/wiki/sharing/sql/contributors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn contributors(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
) -> Result(pog.Returned(ContributorsRow), pog.QueryError) {
  let decoder = {
    use team <- decode.field(0, decode.string)
    use owner_scope <- decode.field(1, decode.string)
    decode.success(ContributorsRow(team:, owner_scope:))
  }

  "select distinct (team || '') as team, (owner_scope || '') as owner_scope from wiki.live_contribution
where team = any($1::text[]) and ($2::text = '' or project_id = $2);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `destination` query
/// defined in `./src/wiki/sharing/sql/destination.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DestinationRow {
  DestinationRow(team: String)
}

/// Runs the `destination` query
/// defined in `./src/wiki/sharing/sql/destination.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn destination(
  db: pog.Connection,
  c_id: String,
  p_scope: String,
) -> Result(pog.Returned(DestinationRow), pog.QueryError) {
  let decoder = {
    use team <- decode.field(0, decode.string)
    decode.success(DestinationRow(team:))
  }

  "select l.team from wiki.contribution c
join wiki.project_link l on l.page_id = c.page_id
join wiki.page p on p.id = l.page_id
where c.id = $1 and p.scope = $2 and not p.deleted and p.version = l.processed;
"
  |> pog.query
  |> pog.parameter(pog.text(c_id))
  |> pog.parameter(pog.text(p_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `finish` query
/// defined in `./src/wiki/sharing/sql/finish.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish(
  db: pog.Connection,
  page_id: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update wiki.project_link set processed = $3, lease = '', available_at = clock_timestamp()
where page_id = $1 and lease = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(page_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `guidance` query
/// defined in `./src/wiki/sharing/sql/guidance.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type GuidanceRow {
  GuidanceRow(guidance: String)
}

/// Runs the `guidance` query
/// defined in `./src/wiki/sharing/sql/guidance.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn guidance(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(GuidanceRow), pog.QueryError) {
  let decoder = {
    use guidance <- decode.field(0, decode.string)
    decode.success(GuidanceRow(guidance:))
  }

  "select guidance from wiki.switch where scope = $1 and enabled;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `guide` query
/// defined in `./src/wiki/sharing/sql/guide.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type GuideRow {
  GuideRow(scope: String)
}

/// Runs the `guide` query
/// defined in `./src/wiki/sharing/sql/guide.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn guide(
  db: pog.Connection,
  t_scope: String,
  guidance: String,
) -> Result(pog.Returned(GuideRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(GuideRow(scope:))
  }

  "with target as (
  select t.scope from wiki.switch t join wiki.switch i on i.scope = 'installation'
  where t.scope = $1 and t.enabled and i.enabled for update of t for share of i
), changed as (
  update wiki.switch set guidance = $2
  where scope in (select scope from target) and guidance <> $2
  returning scope
), dirty as (
  update wiki.project_link set processed = 0, lease = '', available_at = clock_timestamp()
  where team in (select scope from changed) returning page_id
), cleared as (
  delete from wiki.contribution where page_id in (select page_id from dirty)
)
select scope from target;
"
  |> pog.query
  |> pog.parameter(pog.text(t_scope))
  |> pog.parameter(pog.text(guidance))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_all` query
/// defined in `./src/wiki/sharing/sql/hold_all.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldAllRow {
  HoldAllRow(held: Int)
}

/// A backup may show a team what an owner took back since, by a veto, an
/// unlinked page or a changed statement. So every link waits for its owner again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_all(
  db: pog.Connection,
) -> Result(pog.Returned(HoldAllRow), pog.QueryError) {
  let decoder = {
    use held <- decode.field(0, decode.int)
    decode.success(HoldAllRow(held:))
  }

  "-- A backup may show a team what an owner took back since, by a veto, an
-- unlinked page or a changed statement. So every link waits for its owner again.
with cleared as (
  delete from wiki.contribution returning page_id
),
held as (
  update wiki.project_link
  set review = true, processed = 0, lease = '', available_at = clock_timestamp()
  where not review or processed <> 0
    or page_id in (select page_id from cleared)
  returning page_id
)
select count(*)::int as held from held;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `link` query
/// defined in `./src/wiki/sharing/sql/link.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LinkRow {
  LinkRow(id: String)
}

/// Lock the source against deletion and the team against guidance changes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn link(
  db: pog.Connection,
  p_id: String,
  p_scope: String,
  t_scope: String,
  arg_4: String,
  arg_5: Bool,
) -> Result(pog.Returned(LinkRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(LinkRow(id:))
  }

  "-- Lock the source against deletion and the team against guidance changes.
with eligible as (
  select p.id from wiki.page p
  join wiki.switch s on s.scope = p.scope and s.enabled
  join wiki.switch t on t.scope = $3 and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where p.id = $1 and p.scope = $2 and p.scope like 'personal/%'
    and not p.deleted and p.title <> '' and p.kind = 'project' and p.agent = ''
  for share of p, s, t, i
), linked as (
  insert into wiki.project_link (page_id, team, project, review)
  select id, $3, $4, $5 from eligible
  on conflict (page_id) do update set team = excluded.team, project = excluded.project,
    review = excluded.review, processed = 0, lease = '', available_at = clock_timestamp(),
    alias_id = excluded.alias_id
  where (wiki.project_link.team, wiki.project_link.project, wiki.project_link.review)
    <> (excluded.team, excluded.project, excluded.review)
  returning page_id
), cleared as (
  delete from wiki.contribution where page_id in (select page_id from linked)
)
select id from eligible;
"
  |> pog.query
  |> pog.parameter(pog.text(p_id))
  |> pog.parameter(pog.text(p_scope))
  |> pog.parameter(pog.text(t_scope))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `links` query
/// defined in `./src/wiki/sharing/sql/links.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LinksRow {
  LinksRow(
    page_id: String,
    team: String,
    project: String,
    review: Bool,
    id: String,
    field: String,
    value: String,
    published: Bool,
  )
}

/// Runs the `links` query
/// defined in `./src/wiki/sharing/sql/links.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn links(
  db: pog.Connection,
  p_scope: String,
) -> Result(pog.Returned(LinksRow), pog.QueryError) {
  let decoder = {
    use page_id <- decode.field(0, decode.string)
    use team <- decode.field(1, decode.string)
    use project <- decode.field(2, decode.string)
    use review <- decode.field(3, decode.bool)
    use id <- decode.field(4, decode.string)
    use field <- decode.field(5, decode.string)
    use value <- decode.field(6, decode.string)
    use published <- decode.field(7, decode.bool)
    decode.success(LinksRow(
      page_id:,
      team:,
      project:,
      review:,
      id:,
      field:,
      value:,
      published:,
    ))
  }

  "select l.page_id, l.team, l.project, l.review, coalesce(c.id, '') as id,
  coalesce(c.field, '') as field, coalesce(c.value, '') as value,
  coalesce(c.published, false) as published
from wiki.project_link l join wiki.page p on p.id = l.page_id
left join wiki.contribution c on c.page_id = l.page_id and p.version = l.processed
where p.scope = $1 and not p.deleted and p.title <> ''
order by l.page_id, c.field, c.value;
"
  |> pog.query
  |> pog.parameter(pog.text(p_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_page` query
/// defined in `./src/wiki/sharing/sql/lock_page.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPageRow {
  LockPageRow(id: String)
}

/// Runs the `lock_page` query
/// defined in `./src/wiki/sharing/sql/lock_page.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_page(
  db: pog.Connection,
  id: String,
  scope: String,
) -> Result(pog.Returned(LockPageRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(LockPageRow(id:))
  }

  "select id from wiki.page where id = $1 and scope = $2 and not deleted
  and title <> '' and agent = '' and kind = 'project' for update;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_team` query
/// defined in `./src/wiki/sharing/sql/lock_team.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTeamRow {
  LockTeamRow(scope: String)
}

/// Runs the `lock_team` query
/// defined in `./src/wiki/sharing/sql/lock_team.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_team(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(LockTeamRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(LockTeamRow(scope:))
  }

  "select scope from wiki.switch where scope = $1 and enabled for update;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `published` query
/// defined in `./src/wiki/sharing/sql/published.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PublishedRow {
  PublishedRow(
    project_id: String,
    team: String,
    project: String,
    contributor: String,
    field: String,
    value: String,
    confirmed_at: Timestamp,
  )
}

/// Only currently authorized (team || '') as team/owner pairs. The assembler receives no owner ids.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn published(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
) -> Result(pog.Returned(PublishedRow), pog.QueryError) {
  let decoder = {
    use project_id <- decode.field(0, decode.string)
    use team <- decode.field(1, decode.string)
    use project <- decode.field(2, decode.string)
    use contributor <- decode.field(3, decode.string)
    use field <- decode.field(4, decode.string)
    use value <- decode.field(5, decode.string)
    use confirmed_at <- decode.field(6, pog.timestamp_decoder())
    decode.success(PublishedRow(
      project_id:,
      team:,
      project:,
      contributor:,
      field:,
      value:,
      confirmed_at:,
    ))
  }

  "-- Only currently authorized (team || '') as team/owner pairs. The assembler receives no owner ids.
select (project_id || '') as project_id, (team || '') as team, (project || '') as project, left(alias_id, 8) as contributor, (field || '') as field, (value || '') as value,
  max(decided_at) over (partition by project_id) at time zone 'utc' as confirmed_at
from wiki.live_contribution
where (team || '/' || owner_scope) = any($1::text[]) and ($2::text = '' or project_id = $2)
order by project_id, field, value, contributor;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Removing consent never needs an enabled wiki or a current membership.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke(
  db: pog.Connection,
  c_id: String,
  p_scope: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Removing consent never needs an enabled wiki or a current membership.
with locked as (
  select l.page_id, l.team, l.project from wiki.project_link l
  join wiki.page p on p.id = l.page_id
  join wiki.contribution c on c.page_id = l.page_id
  where c.id = $1 and p.scope = $2 for update of l
), gone as (
  delete from wiki.contribution c using locked l
  where c.id = $1 and c.page_id = l.page_id
  returning c.page_id, l.team, l.project, c.field, c.value
)
insert into wiki.veto (page_id, digest)
select page_id, sha256(convert_to(team || '/' || project || '/' || field || '/' || value, 'UTF8'))
from gone;
"
  |> pog.query
  |> pog.parameter(pog.text(c_id))
  |> pog.parameter(pog.text(p_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `unlink` query
/// defined in `./src/wiki/sharing/sql/unlink.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unlink(
  db: pog.Connection,
  p_id: String,
  p_scope: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from wiki.project_link l using wiki.page p
where p.id = $1 and p.scope = $2 and l.page_id = p.id;
"
  |> pog.query
  |> pog.parameter(pog.text(p_id))
  |> pog.parameter(pog.text(p_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `verified` query
/// defined in `./src/wiki/sharing/sql/verified.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type VerifiedRow {
  VerifiedRow(source: String, text: String, topic: String)
}

/// Runs the `verified` query
/// defined in `./src/wiki/sharing/sql/verified.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn verified(
  db: pog.Connection,
  page_id: String,
  number: Int,
) -> Result(pog.Returned(VerifiedRow), pog.QueryError) {
  let decoder = {
    use source <- decode.field(0, decode.string)
    use text <- decode.field(1, decode.string)
    use topic <- decode.field(2, decode.string)
    decode.success(VerifiedRow(source:, text:, topic:))
  }

  "select source, text, topic
from wiki.statement
where page_id = $1 and number = $2 and whole_source;
"
  |> pog.query
  |> pog.parameter(pog.text(page_id))
  |> pog.parameter(pog.int(number))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
