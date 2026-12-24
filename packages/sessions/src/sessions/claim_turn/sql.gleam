//// This module contains the code to run the sql queries defined in
//// `./src/sessions/claim_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_claimed_turn` query
/// defined in `./src/sessions/claim_turn/sql/find_claimed_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindClaimedTurnRow {
  FindClaimedTurnRow(turn_id: String, sandbox_name: Option(String))
}

/// A superseded key is still a request, never a fresh claim.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_claimed_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindClaimedTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sandbox_name <- decode.field(1, decode.optional(decode.string))
    decode.success(FindClaimedTurnRow(turn_id:, sandbox_name:))
  }

  "-- A superseded key is still a request, never a fresh claim.
select r.turn_id, t.sandbox_name
from sessions.claim_request r
join sessions.turn t on t.turn_id = r.turn_id
where r.claim_key = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_sender_key` query
/// defined in `./src/sessions/claim_turn/sql/find_sender_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindSenderKeyRow {
  FindSenderKeyRow(api_key_id: Option(String))
}

/// The API key that sent the message of this turn, NULL for a person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_sender_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindSenderKeyRow), pog.QueryError) {
  let decoder = {
    use api_key_id <- decode.field(0, decode.optional(decode.string))
    decode.success(FindSenderKeyRow(api_key_id:))
  }

  "-- The API key that sent the message of this turn, NULL for a person.
select m.api_key_id
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/lock_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockWaitingTurnRow {
  LockWaitingTurnRow(turn_id: String)
}

/// Refresh eligibility after taking the parent lock. A candidate seen in an
/// older snapshot might now have a live lease, a stop request or an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_waiting_turn(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(LockWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(LockWaitingTurnRow(turn_id:))
  }

  "-- Refresh eligibility after taking the parent lock. A candidate seen in an
-- older snapshot might now have a live lease, a stop request or an answer.
select turn_id from sessions.turn
where turn_id = $1 and state = 'running' and stop_requested_at is null
  and (sandbox_name is null or sandbox_name = $2)
  and (claim_key is null or lease_expires_at <= clock_timestamp())
  and (waiting_until is null or waiting_until <= clock_timestamp())
for update skip locked;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending_operation` query
/// defined in `./src/sessions/claim_turn/sql/pending_operation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingOperationRow {
  PendingOperationRow(operation_id: String)
}

/// Recheck *after* winning the running-sandbox index. A rival unseen in the
/// candidate snapshot could have acquired, used and ended its turn by now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending_operation(
  db: pog.Connection,
  sandbox_name: String,
  arg_2: String,
) -> Result(pog.Returned(PendingOperationRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(PendingOperationRow(operation_id:))
  }

  "-- Recheck *after* winning the running-sandbox index. A rival unseen in the
-- candidate snapshot could have acquired, used and ended its turn by now.
select operation_id from sessions.sandbox_operation
where sandbox_name = $1 and turn_id <> $2 and finished_at is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Reserve the key permanently. A concurrent different key can win the
/// sandbox's unique index, in which case this whole transaction rolls back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_lease(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Int,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Reserve the key permanently. A concurrent different key can win the
-- sandbox's unique index, in which case this whole transaction rolls back.
with reserved as (
  insert into sessions.claim_request (claim_key, turn_id)
  values ($2, $1)
  returning claim_key
)
update sessions.turn
set
  claim_key = (select claim_key from reserved),
  sandbox_name = $5,
  claim_number = $3,
  waiting_until = null,
  lease_expires_at = clock_timestamp() + make_interval(secs => $4::int)
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/take_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeWaitingTurnRow {
  TakeWaitingTurnRow(turn_id: String, sandbox_name: String)
}

/// Lock the parent of the oldest candidate; recheck eligibility in a fresh
/// statement before giving the turn to an engine. A turn keeps the sandbox of
/// its first claim, before that it is the one of its session. Without sandboxes
/// ($1 is false) every turn has the empty name. A turn that began with it keeps
/// it: sandboxes switched on later are for the next turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_waiting_turn(
  db: pog.Connection,
  arg_1: Bool,
) -> Result(pog.Returned(TakeWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sandbox_name <- decode.field(1, decode.string)
    decode.success(TakeWaitingTurnRow(turn_id:, sandbox_name:))
  }

  "-- Lock the parent of the oldest candidate; recheck eligibility in a fresh
-- statement before giving the turn to an engine. A turn keeps the sandbox of
-- its first claim, before that it is the one of its session. Without sandboxes
-- ($1 is false) every turn has the empty name. A turn that began with it keeps
-- it: sandboxes switched on later are for the next turn.
select
  t.turn_id,
  case when $1::bool
    then coalesce(t.sandbox_name, s.sandbox_name)
    else ''
  end as sandbox_name
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.state = 'running'
  and t.stop_requested_at is null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
  -- A turn that waits for a person is nobody's until the deadline.
  and (t.waiting_until is null or t.waiting_until <= clock_timestamp())
  -- A turn that began in a sandbox needs sandboxes. While it waited for a person
  -- it gave up the name, so a claimed turn without a name began in one too.
  and ($1::bool or t.sandbox_name = ''
    or (t.sandbox_name is null and t.claim_key is null))
  -- Skip blocked candidates before taking locks or writing a provisional lease.
  -- Nothing blocks a turn without a sandbox.
  and (not $1::bool or t.sandbox_name = '' or not exists (
    select 1 from sessions.sandbox_operation pending
    where pending.sandbox_name = coalesce(t.sandbox_name, s.sandbox_name)
      and pending.finished_at is null
      and pending.turn_id <> t.turn_id
  ))
  -- Only this turn may resume in a busy sandbox. Reports use no sandbox.
  -- A pre-upgrade engine could only have held the local sandbox. Don't
  -- start another local turn behind it, even if its parent is locked.
  and (not $1::bool or t.sandbox_name = '' or not exists (
    select 1 from sessions.turn busy
    where busy.state = 'running' and busy.turn_id <> t.turn_id
      and (busy.sandbox_name = coalesce(t.sandbox_name, s.sandbox_name)
        or (coalesce(t.sandbox_name, s.sandbox_name) = 'local'
          and busy.sandbox_name is null and busy.claim_key is not null
          and busy.waiting_until is null
          and (t.claim_key is null or busy.lease_expires_at > clock_timestamp())))
  ))
order by t.created_at, t.turn_id
limit 1
for update of s skip locked;
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `try_lock_claim_key` query
/// defined in `./src/sessions/claim_turn/sql/try_lock_claim_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TryLockClaimKeyRow {
  TryLockClaimKeyRow(acquired: Bool)
}

/// A retry must not skip its own uncommitted lease. Read the key in a fresh
/// statement after acquiring this lock; a hash collision only costs a retry.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn try_lock_claim_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(TryLockClaimKeyRow), pog.QueryError) {
  let decoder = {
    use acquired <- decode.field(0, decode.bool)
    decode.success(TryLockClaimKeyRow(acquired:))
  }

  "-- A retry must not skip its own uncommitted lease. Read the key in a fresh
-- statement after acquiring this lock; a hash collision only costs a retry.
select pg_try_advisory_xact_lock(hashtextextended($1::text, 0)) as acquired;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
