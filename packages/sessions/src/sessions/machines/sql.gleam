//// This module contains the code to run the sql queries defined in
//// `./src/sessions/machines/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `candidate` query
/// defined in `./src/sessions/machines/sql/candidate.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CandidateRow {
  CandidateRow(
    delivery_id: String,
    turn_id: String,
    session_id: String,
    claim_number: Int,
  )
}

/// Called under the registration lock. An empty delivery id asks for new work.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn candidate(
  db: pog.Connection,
  c_machine_id: String,
  arg_2: String,
) -> Result(pog.Returned(CandidateRow), pog.QueryError) {
  let decoder = {
    use delivery_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use session_id <- decode.field(2, decode.string)
    use claim_number <- decode.field(3, decode.int)
    decode.success(CandidateRow(
      delivery_id:,
      turn_id:,
      session_id:,
      claim_number:,
    ))
  }

  "-- Called under the registration lock. An empty delivery id asks for new work.
select d.delivery_id, d.turn_id, t.session_id, d.claim_number
from sessions.machine_call d
join sessions.machine_choice c on c.choice_id = d.choice_id
join sessions.turn t on t.turn_id = d.turn_id
where c.machine_id = $1 and d.deadline > clock_timestamp()
  and (($2::text = '' and not d.delivered) or d.delivery_id = $2)
  and t.state = 'running' and t.stop_requested_at is null
  and t.claim_number = d.claim_number and t.lease_expires_at > clock_timestamp()
  and not exists (select 1 from sessions.message m where m.target_turn_id = d.turn_id and m.automated)
order by d.deadline, d.delivery_id limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(c_machine_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `choose_machine` query
/// defined in `./src/sessions/machines/sql/choose_machine.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn choose_machine(
  db: pog.Connection,
  m_person_id: String,
  s_ession_id: String,
  m_achine_id: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into sessions.machine_choice (session_id, machine_id, choice_id)
select s.session_id, m.machine_id, $4
from sessions.machine m join sessions.session s on s.session_id = $2
where m.person_id = $1 and m.machine_id = $3
for update of m, s
on conflict (session_id) do update set machine_id = excluded.machine_id,
  choice_id = case when sessions.machine_choice.machine_id = excluded.machine_id
    then sessions.machine_choice.choice_id else excluded.choice_id end
where exists (select 1 from sessions.machine old
  where old.machine_id = sessions.machine_choice.machine_id and old.person_id = $1);
"
  |> pog.query
  |> pog.parameter(pog.text(m_person_id))
  |> pog.parameter(pog.text(s_ession_id))
  |> pog.parameter(pog.text(m_achine_id))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `chosen_machine` query
/// defined in `./src/sessions/machines/sql/chosen_machine.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChosenMachineRow {
  ChosenMachineRow(machine_id: String)
}

/// Runs the `chosen_machine` query
/// defined in `./src/sessions/machines/sql/chosen_machine.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn chosen_machine(
  db: pog.Connection,
  m_person_id: String,
  arg_2: String,
) -> Result(pog.Returned(ChosenMachineRow), pog.QueryError) {
  let decoder = {
    use machine_id <- decode.field(0, decode.string)
    decode.success(ChosenMachineRow(machine_id:))
  }

  "select m.machine_id from sessions.machine_choice c
join sessions.machine m on m.machine_id = c.machine_id
where m.person_id = $1 and c.session_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(m_person_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `clear_choice` query
/// defined in `./src/sessions/machines/sql/clear_choice.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_choice(
  db: pog.Connection,
  m_person_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from sessions.machine_choice c using sessions.machine m
where m.machine_id = c.machine_id and m.person_id = $1 and c.session_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(m_person_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `deliver_command` query
/// defined in `./src/sessions/machines/sql/deliver_command.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DeliverCommandRow {
  DeliverCommandRow(
    command: String,
    turn_id: String,
    call_id: String,
    session_id: String,
    person_id: String,
  )
}

/// Recheck the clock and the choice after acquiring the turn locks.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn deliver_command(
  db: pog.Connection,
  d_elivery_id: String,
  c_machine_id: String,
) -> Result(pog.Returned(DeliverCommandRow), pog.QueryError) {
  let decoder = {
    use command <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use call_id <- decode.field(2, decode.string)
    use session_id <- decode.field(3, decode.string)
    use person_id <- decode.field(4, decode.string)
    decode.success(DeliverCommandRow(
      command:,
      turn_id:,
      call_id:,
      session_id:,
      person_id:,
    ))
  }

  "-- Recheck the clock and the choice after acquiring the turn locks.
update sessions.machine_call d set delivered = true,
  deadline = clock_timestamp() + interval '120 seconds'
from sessions.machine_choice c
join sessions.machine m on m.machine_id = c.machine_id
where d.delivery_id = $1 and not d.delivered and d.deadline > clock_timestamp()
  and d.choice_id = c.choice_id and c.machine_id = $2
returning d.command, d.turn_id, d.call_id, c.session_id, m.person_id;
"
  |> pog.query
  |> pog.parameter(pog.text(d_elivery_id))
  |> pog.parameter(pog.text(c_machine_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `finish_command` query
/// defined in `./src/sessions/machines/sql/finish_command.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_command(
  db: pog.Connection,
  d_elivery_id: String,
  arg_2: String,
  answer: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update sessions.machine_call d set answer = $3
from sessions.machine_choice c
where d.delivery_id = $1 and d.delivered and d.answer is null
  and d.deadline > clock_timestamp() and d.choice_id = c.choice_id and c.machine_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(d_elivery_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(answer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_machines` query
/// defined in `./src/sessions/machines/sql/list_machines.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListMachinesRow {
  ListMachinesRow(machine_id: String, name: String, seen_at: Int)
}

/// seen_at 0: its connector has never asked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_machines(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(ListMachinesRow), pog.QueryError) {
  let decoder = {
    use machine_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use seen_at <- decode.field(2, decode.int)
    decode.success(ListMachinesRow(machine_id:, name:, seen_at:))
  }

  "-- seen_at 0: its connector has never asked.
select machine_id, name, coalesce(extract(epoch from seen_at), 0)::bigint as seen_at
from sessions.machine where person_id = $1 order by name, machine_id;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_machine` query
/// defined in `./src/sessions/machines/sql/lock_machine.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockMachineRow {
  LockMachineRow(machine_id: String)
}

/// Runs the `lock_machine` query
/// defined in `./src/sessions/machines/sql/lock_machine.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_machine(
  db: pog.Connection,
  credential_hash: String,
) -> Result(pog.Returned(LockMachineRow), pog.QueryError) {
  let decoder = {
    use machine_id <- decode.field(0, decode.string)
    decode.success(LockMachineRow(machine_id:))
  }

  "select machine_id from sessions.machine where credential_hash = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(credential_hash))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `look` query
/// defined in `./src/sessions/machines/sql/look.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LookRow {
  LookRow(waiting: Bool, unseen: Bool)
}

/// What a connector asks every few seconds. It locks no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn look(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LookRow), pog.QueryError) {
  let decoder = {
    use waiting <- decode.field(0, decode.bool)
    use unseen <- decode.field(1, decode.bool)
    decode.success(LookRow(waiting:, unseen:))
  }

  "-- What a connector asks every few seconds. It locks no row.
select exists (
    select 1 from sessions.machine_choice c
    join sessions.machine_call d on d.choice_id = c.choice_id
    where c.machine_id = m.machine_id and not d.delivered and d.deadline > clock_timestamp()
  ) as waiting,
  m.seen_at is null or m.seen_at < clock_timestamp() - interval '1 minute' as unseen
from sessions.machine m where m.credential_hash = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `mark_seen` query
/// defined in `./src/sessions/machines/sql/mark_seen.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_seen(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update sessions.machine set seen_at = clock_timestamp() where credential_hash = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only the first dispatch can create a proposal. A collision never reopens it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn offer_command(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  m_person_id: String,
  c_session_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only the first dispatch can create a proposal. A collision never reopens it.
insert into sessions.machine_call (turn_id, claim_number, call_id, delivery_id, command, choice_id)
select $1, $2, $3, $4, $5, c.choice_id
from sessions.machine_choice c join sessions.machine m on m.machine_id = c.machine_id
where m.person_id = $6 and c.session_id = $7
on conflict (turn_id, call_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(m_person_id))
  |> pog.parameter(pog.text(c_session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `poll_command` query
/// defined in `./src/sessions/machines/sql/poll_command.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PollCommandRow {
  PollCommandRow(answer: String)
}

/// Runs the `poll_command` query
/// defined in `./src/sessions/machines/sql/poll_command.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn poll_command(
  db: pog.Connection,
  d_elivery_id: String,
) -> Result(pog.Returned(PollCommandRow), pog.QueryError) {
  let decoder = {
    use answer <- decode.field(0, decode.string)
    decode.success(PollCommandRow(answer:))
  }

  "select coalesce(d.answer, '') as answer from sessions.machine_call d
join sessions.machine_choice c on c.choice_id = d.choice_id
join sessions.turn t on t.turn_id = d.turn_id
where d.delivery_id = $1 and (d.deadline > clock_timestamp() or d.answer is not null)
  and t.claim_number = d.claim_number and t.state = 'running'
  and t.stop_requested_at is null and t.lease_expires_at > clock_timestamp()
  and not exists (select 1 from sessions.message m where m.target_turn_id = d.turn_id and m.automated);
"
  |> pog.query
  |> pog.parameter(pog.text(d_elivery_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `register_machine` query
/// defined in `./src/sessions/machines/sql/register_machine.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn register_machine(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into sessions.machine (machine_id, person_id, credential_hash, name)
values ($1, $2, $3, $4);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A restored backup cannot say which credentials have since been revoked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_every_machine(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A restored backup cannot say which credentials have since been revoked.
delete from sessions.machine;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// DELETE and lock_machine contend on the very same row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_machine(
  db: pog.Connection,
  person_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- DELETE and lock_machine contend on the very same row.
delete from sessions.machine where person_id = $1 and machine_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Deleting registrations also clears the owner's conversation selections.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_owner_machines(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Deleting registrations also clears the owner's conversation selections.
delete from sessions.machine where person_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
