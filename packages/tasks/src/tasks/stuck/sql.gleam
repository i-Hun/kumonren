//// This module contains the code to run the sql queries defined in
//// `./src/tasks/stuck/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `add_notice` query
/// defined in `./src/tasks/stuck/sql/add_notice.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_notice(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.notice (task_id, claim_no, event, comment_id)
select task_id, $2, $3, $4 from tasks.origin where task_id = $1
on conflict (task_id, claim_no, event, comment_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `add_tried` query
/// defined in `./src/tasks/stuck/sql/add_tried.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_tried(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.tried (task_id, decision, request_key)
select task_id, $2, $3 from tasks.origin where task_id = $1
on conflict (task_id, request_key) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `hand_over` query
/// defined in `./src/tasks/stuck/sql/hand_over.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hand_over(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.handed (task_id, claim_no, comment_id, reason_digest)
values ($1, $2, $3, $4)
on conflict (task_id, claim_no, comment_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_tried` query
/// defined in `./src/tasks/stuck/sql/list_tried.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTriedRow {
  ListTriedRow(decision: String, request_key: String)
}

/// Runs the `list_tried` query
/// defined in `./src/tasks/stuck/sql/list_tried.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_tried(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(ListTriedRow), pog.QueryError) {
  let decoder = {
    use decision <- decode.field(0, decode.string)
    use request_key <- decode.field(1, decode.string)
    decode.success(ListTriedRow(decision:, request_key:))
  }

  "select decision, request_key from tasks.tried where task_id = $1 order by position;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `notice_handed` query
/// defined in `./src/tasks/stuck/sql/notice_handed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NoticeHandedRow {
  NoticeHandedRow(handed: Bool)
}

/// Whether the block, question or idea of a notice was handed to the agent.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn notice_handed(
  db: pog.Connection,
  n_id: Int,
) -> Result(pog.Returned(NoticeHandedRow), pog.QueryError) {
  let decoder = {
    use handed <- decode.field(0, decode.bool)
    decode.success(NoticeHandedRow(handed:))
  }

  "-- Whether the block, question or idea of a notice was handed to the agent.
select exists (
  select 1 from tasks.notice n
  join tasks.handed h on h.task_id = n.task_id and h.claim_no = n.claim_no
    and h.comment_id = n.comment_id
  where n.id = $1
) as handed;
"
  |> pog.query
  |> pog.parameter(pog.int(n_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `origin_links` query
/// defined in `./src/tasks/stuck/sql/origin_links.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OriginLinksRow {
  OriginLinksRow(session_id: String, origin: String)
}

/// Take the same first binding as task_of, then walk only reachable sessions.
/// UNION visits each session once, including in a cycle.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn origin_links(
  db: pog.Connection,
  t_board_id: String,
  arg_2: List(String),
) -> Result(pog.Returned(OriginLinksRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use origin <- decode.field(1, decode.string)
    decode.success(OriginLinksRow(session_id:, origin:))
  }

  "-- Take the same first binding as task_of, then walk only reachable sessions.
-- UNION visits each session once, including in a cycle.
with recursive links(session_id, origin) as (
  select null::text, unnest($2::text[])
  union
  select l.origin, o.session_id
  from links l
  join lateral (
    select r.task_id from tasks.thread_run r
    join tasks.task t on t.task_id = r.task_id and t.board_id = $1
    where r.session_id = l.origin
    order by r.claim_no limit 1
  ) bound on true
  join tasks.origin o on o.task_id = bound.task_id
)
select coalesce(session_id, '') as session_id, coalesce(origin, '') as origin
from links where session_id is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `origin_of` query
/// defined in `./src/tasks/stuck/sql/origin_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OriginOfRow {
  OriginOfRow(session_id: String)
}

/// Runs the `origin_of` query
/// defined in `./src/tasks/stuck/sql/origin_of.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn origin_of(
  db: pog.Connection,
  t_board_id: String,
  arg_2: String,
) -> Result(pog.Returned(OriginOfRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(OriginOfRow(session_id:))
  }

  "select o.session_id
from tasks.origin o join tasks.task t on t.task_id = o.task_id
where t.board_id = $1 and t.task_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `queue_waiting` query
/// defined in `./src/tasks/stuck/sql/queue_waiting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type QueueWaitingRow {
  QueueWaitingRow(task_id: String)
}

/// A stale offer must not enqueue a changed claim, origin or kind of wait.
/// Delivery continues to recheck questions and settings under their own rules.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn queue_waiting(
  db: pog.Connection,
  t_board_id: String,
  arg_2: List(String),
  arg_3: List(Int),
  arg_4: List(String),
  arg_5: List(String),
  arg_6: List(String),
) -> Result(pog.Returned(QueueWaitingRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(QueueWaitingRow(task_id:))
  }

  "-- A stale offer must not enqueue a changed claim, origin or kind of wait.
-- Delivery continues to recheck questions and settings under their own rules.
insert into tasks.notice (task_id, claim_no, event, comment_id)
select t.task_id, t.claim_no, q.event, q.comment_id
from unnest($2::text[], $3::int[], $4::text[], $5::text[], $6::text[])
  q(task_id, claim_no, event, comment_id, session_id)
join tasks.task t on t.task_id = q.task_id and t.claim_no = q.claim_no and t.board_id = $1
join tasks.origin o on o.task_id = t.task_id and o.session_id = q.session_id
where (case q.event
  when 'idea' then t.assignee = 'draft' and t.status in ('todo', 'ready')
  when 'blocked' then t.assignee = 'agent' and t.status = 'blocked'
    and t.block_code is distinct from 'run_stopped'
    and t.block_code is distinct from 'agent_quarantined'
    and t.block_code is distinct from 'restored'
  when 'review' then t.assignee = 'agent' and t.status = 'review'
    and t.review_required and not t.agent_review
  when 'question' then t.assignee = 'agent' and t.status = 'running'
    and t.lease_until > clock_timestamp() and exists (
      select 1 from tasks.thread_run r join tasks.comment c
        on c.task_id = r.task_id and c.turn_id = r.turn_id
      where r.task_id = t.task_id and r.claim_no = t.claim_no
        and c.kind = 'question' and c.comment_id = q.comment_id
    )
  else false end)
  and not exists (
    select 1 from tasks.handed h
    where h.task_id = t.task_id and h.claim_no = t.claim_no and h.comment_id = q.comment_id
  )
order by t.task_id
for no key update of t
on conflict (task_id, claim_no, event, comment_id) do nothing
returning task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_handed` query
/// defined in `./src/tasks/stuck/sql/read_handed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadHandedRow {
  ReadHandedRow(this_one: Bool, same_reason: Bool)
}

/// Runs the `read_handed` query
/// defined in `./src/tasks/stuck/sql/read_handed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_handed(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(ReadHandedRow), pog.QueryError) {
  let decoder = {
    use this_one <- decode.field(0, decode.bool)
    use same_reason <- decode.field(1, decode.bool)
    decode.success(ReadHandedRow(this_one:, same_reason:))
  }

  "select
  coalesce(bool_or(claim_no = $2 and comment_id = $3), false) as this_one,
  coalesce(bool_or(reason_digest = $4), false) as same_reason
from tasks.handed
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_cards` query
/// defined in `./src/tasks/stuck/sql/waiting_cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingCardsRow {
  WaitingCardsRow(
    task_id: String,
    session_id: String,
    claim_no: Int,
    event: String,
    note: String,
    turn_id: String,
  )
}

/// Independent waits; questions still have to be open in their owner package.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_cards(
  db: pog.Connection,
  t_board_id: String,
) -> Result(pog.Returned(WaitingCardsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use claim_no <- decode.field(2, decode.int)
    use event <- decode.field(3, decode.string)
    use note <- decode.field(4, decode.string)
    use turn_id <- decode.field(5, decode.string)
    decode.success(WaitingCardsRow(
      task_id:,
      session_id:,
      claim_no:,
      event:,
      note:,
      turn_id:,
    ))
  }

  "-- Independent waits; questions still have to be open in their owner package.
select t.task_id, o.session_id, t.claim_no,
  case when t.assignee = 'draft' then 'idea'
       when t.status = 'running' then 'question'
       else t.status end as event,
  coalesce(t.block_note, '') as note,
  coalesce(r.turn_id, '') as turn_id
from tasks.task t
join tasks.origin o on o.task_id = t.task_id
left join tasks.thread_run r on t.status = 'running'
  and r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id = $1 and (
  (t.assignee = 'draft' and t.status in ('todo', 'ready')) or
  (t.assignee = 'agent' and (
    (t.status = 'blocked' and t.block_code is distinct from 'run_stopped'
      and t.block_code is distinct from 'agent_quarantined'
      and t.block_code is distinct from 'restored') or
    (t.status = 'running' and t.lease_until > clock_timestamp() and r.turn_id is not null) or
    (t.status = 'review' and t.review_required and not t.agent_review)
  ))
)
order by t.created_at, t.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_details` query
/// defined in `./src/tasks/stuck/sql/waiting_details.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingDetailsRow {
  WaitingDetailsRow(
    task_id: String,
    comment_id: String,
    digests: List(String),
    last_result: String,
    said: List(String),
  )
}

/// Match active questions to their first posting and exclude occurrences
/// already handed over. Old digests matter only if the agent acted.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_details(
  db: pog.Connection,
  t_board_id: String,
  arg_2: List(String),
  arg_3: List(String),
) -> Result(pog.Returned(WaitingDetailsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use comment_id <- decode.field(1, decode.string)
    use digests <- decode.field(2, decode.list(decode.string))
    use last_result <- decode.field(3, decode.string)
    use said <- decode.field(4, decode.list(decode.string))
    decode.success(WaitingDetailsRow(
      task_id:,
      comment_id:,
      digests:,
      last_result:,
      said:,
    ))
  }

  "-- Match active questions to their first posting and exclude occurrences
-- already handed over. Old digests matter only if the agent acted.
with candidates as (
  select t.task_id, coalesce(posted.comment_id, '') as comment_id, t.claim_no
  from unnest($2::text[], $3::text[]) requested(task_id, question_id)
  join tasks.task t on t.board_id = $1 and t.task_id = requested.task_id
  left join lateral (
    select c.comment_id from tasks.comment c
    where c.task_id = t.task_id and c.kind = 'question'
      and c.question_id = requested.question_id
    order by c.position limit 1
  ) posted on requested.question_id <> ''
  where requested.question_id = '' or posted.comment_id is not null
), unhanded as materialized (
  select c.task_id, c.comment_id,
    array(
      select h.reason_digest from tasks.handed h where h.task_id = c.task_id
        and exists (select 1 from tasks.tried d where d.task_id = c.task_id)
    ) as digests
  from candidates c
  where not exists (
    select 1 from tasks.handed h
    where h.task_id = c.task_id and h.claim_no = c.claim_no and h.comment_id = c.comment_id
  )
)
select u.task_id, u.comment_id, u.digests,
  case when cardinality(u.digests) > 0 then coalesce((
    select a.result from tasks.claim a where a.task_id = u.task_id and a.result is not null
    order by a.claim_no desc limit 1
  ), '') else '' end as last_result,
  case when cardinality(u.digests) > 0 then array(
    select c.comment_id || '/' || c.version::text from tasks.comment c
    where c.task_id = u.task_id and c.kind in ('person', 'answer') order by c.position
  ) else array[]::text[] end as said
from unhanded u;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_origins` query
/// defined in `./src/tasks/stuck/sql/waiting_origins.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingOriginsRow {
  WaitingOriginsRow(task_id: String, session_id: String)
}

/// Runs the `waiting_origins` query
/// defined in `./src/tasks/stuck/sql/waiting_origins.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_origins(
  db: pog.Connection,
  t_board_id: String,
  arg_2: List(String),
) -> Result(pog.Returned(WaitingOriginsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(WaitingOriginsRow(task_id:, session_id:))
  }

  "select o.task_id, o.session_id
from tasks.origin o join tasks.task t on t.task_id = o.task_id
where t.board_id = $1 and t.task_id = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
