//// A right that is taken away while a turn runs: the next step and an already
//// open event stream give no data.

import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/api_caller
import hub/context.{type Context, Context}
import hub/openapi_broken as broken
import hub/support
import hub/turn_access
import hub/turn_events/stream
import identity
import people
import rights
import sessions

/// A claimed turn of the local user with a correction that waits for it.
fn with_correction(run: fn(Context, String, support.Turn) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let path = "/api/v1/sessions/" <> session <> "/messages"
  let text = [#("text", json.string("private correction"))]
  let assert #(202, _) =
    support.send(
      context,
      support.post(path, support.access_token, "correction", text),
    )
  run(context, session, turn)
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
  Nil
}

fn disabled(context: Context) -> Context {
  Context(..context, is_active: fn(_) { Ok(False) })
}

fn silent(context: Context) -> Context {
  Context(..context, is_active: fn(_) { Error(people.TryAgain("no answer")) })
}

fn owned_by(
  context: Context,
  owner: Result(String, rights.Refusal),
) -> Context {
  let conversations =
    context.Conversations(..context.conversations, right: fn(_) {
      use person <- result.map(owner)
      rights.SessionRight(person, None, [])
    })
  Context(..context, conversations:)
}

fn poll(context: Context, turn: support.Turn) -> #(Int, String) {
  support.call(context, turn, turn.token, "steering", "read", [])
}

pub fn a_person_who_left_gets_no_correction_test() -> Nil {
  use context, session, turn <- with_correction
  assert string.contains(poll(context, turn).1, "private correction")
  assert poll(disabled(context), turn) == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.states(context, session) == [sessions.Stopping]
}

pub fn a_poll_waits_for_the_identity_store_test() -> Nil {
  use context, session, turn <- with_correction
  assert poll(silent(context), turn) == #(503, "{\"error\":\"try_again\"}")
  assert support.states(context, session) == [sessions.Running]
}

fn next(context: Context, session: String, turn: support.Turn) -> stream.Next {
  stream.next(context, api_caller.TokenHolder, session, turn.id, 0)
}

pub fn an_open_stream_gives_its_reader_the_page_test() -> Nil {
  use context, session, turn <- with_correction
  let assert stream.Send(page:, ..) = next(context, session, turn)
  assert !list.is_empty(page.events)
}

pub fn an_open_stream_ends_for_a_person_who_left_test() -> Nil {
  use context, session, turn <- with_correction
  assert next(disabled(context), session, turn) == stream.Stop
}

pub fn an_open_stream_ends_for_who_no_longer_owns_the_turn_test() -> Nil {
  use context, session, turn <- with_correction
  assert next(owned_by(context, Ok("somebody-else")), session, turn)
    == stream.Stop
}

pub fn an_open_stream_waits_while_a_right_is_unknown_test() -> Nil {
  use context, session, turn <- with_correction
  assert next(silent(context), session, turn) == stream.Retry
  assert next(owned_by(context, Error(rights.TryAgain)), session, turn)
    == stream.Retry
}

/// The session of a browser is asked for every page, and a database that is
/// away does not end it.
pub fn an_open_stream_ends_with_the_session_of_its_reader_test() -> Nil {
  use context, session, turn <- with_correction
  let assert Ok(people.SignedIn(cookie:, ..)) =
    people.sign_in_local(context.people)
  let assert Ok(visit) =
    people.resume_session(
      context.people,
      context.company,
      cookie:,
      unattended: False,
    )
  let next = fn(context) {
    stream.next(
      context,
      api_caller.Browser(visit:, cookie:),
      session,
      turn.id,
      0,
    )
  }
  let assert stream.Send(..) = next(context)
  broken.database_away(context, fn(away) {
    assert next(Context(..context, people: away.people)) == stream.Retry
  })
  let assert Ok(Nil) = people.sign_out(context.people, cookie:)
  assert next(context) == stream.Stop
}

pub fn a_refused_request_is_not_sent_again_for_a_person_who_left_test() -> Nil {
  use context, _, turn <- with_correction
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  assert turn_access.still_holds(context, grant)
  assert !turn_access.still_holds(disabled(context), grant)
  assert !turn_access.still_holds(silent(context), grant)
}
