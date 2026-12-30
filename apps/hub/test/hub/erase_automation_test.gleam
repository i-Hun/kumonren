import audit
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{None}
import hub/company_people
import hub/erase
import hub/support
import session_sandboxes
import sessions
import trigger_wakes
import triggers

pub fn busy_person_erasure_stops_schedules_and_wakes_at_once_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let owner = company_people.someone(database, "Busy person")
  let assert Ok(session) =
    context.conversations.open(owner.id, "work", support.fresh("session"))
  let assert Ok(sessions.Accepted(sequence:)) =
    sessions.accept_message(
      sessions.postgres(database),
      session_id: session,
      request_key: "fixture",
      text: "Synthetic work.",
      sandbox_name: sessions.per_turn_sandbox,
    )
  let id = support.fresh("turn")
  let turns = sessions.postgres_turns(database)
  let assert Ok(sessions.Opened(_)) =
    sessions.open_turn(turns, id, session, sequence)
  let assert Ok(sessions.Claimed(
    turn_id:,
    claim_number:,
    sandbox_name: sandbox,
    ..,
  )) =
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      900,
      sessions.with_sandboxes,
    )
  assert turn_id == id
  let operation = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  let assert Ok(admitted) =
    session_sandboxes.admit(
      database,
      operation,
      sandbox,
      "command",
      id,
      session,
      claim_number,
      fn(_, _) { Ok(Nil) },
    )
  assert admitted == sessions.operation_changed
  let assert Ok(_) = sessions.fail_turn(turns, id, claim_number, "fixture")
  let now = 1_890_000_000
  let draft =
    triggers.draft(
      None,
      "Work notes",
      "Gather notes.",
      None,
      triggers.cron("@daily", "UTC"),
      None,
      triggers.kept,
    )
  let assert Ok(_) = triggers.create(database, owner.id, draft, now:)
  let wake = support.fresh("wake")
  let assert Ok(Nil) =
    trigger_wakes.add(database, wake, owner.id, session, sandbox, 7, "ready")
  let refused = erase.person(database, turns, owner.id, audit.Installation)
  let remaining = triggers.of_person(database, owner.id)
  let assert Ok(wakes) = trigger_wakes.open(database)
  let assert Ok(_) = session_sandboxes.finish(database, operation)
  let _ = erase.person(database, turns, owner.id, audit.Installation)
  assert refused == Error(erase.Busy)
  assert !list.any(wakes, fn(entry) { entry.id == wake })
  assert remaining == Ok([])
}
