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
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  let session = support.fresh("s")
  let turn = support.claimed(ctx, session)
  let path = "/api/v1/sessions/" <> session <> "/messages"
  let text = [#("text", json.string("private correction"))]
  let assert #(202, _) =
    support.send(
      ctx,
      support.post(path, support.access_token, "correction", text),
    )
  run(ctx, session, turn)
  let assert Ok(_) =
    sessions.stop_turn(ctx.turns, session_id: session, turn_id: turn.id)
  Nil
}

fn disabled(ctx: Context) -> Context {
  Context(..ctx, is_active: fn(_) { Ok(False) })
}

fn silent(ctx: Context) -> Context {
  Context(..ctx, is_active: fn(_) { Error(people.TryAgain("no answer")) })
}

fn owned_by(ctx: Context, owner: Result(String, rights.Refusal)) -> Context {
  let conversations =
    context.Conversations(..ctx.conversations, right: fn(_) {
      use person <- result.map(owner)
      rights.SessionRight(person, None, [])
    })
  Context(..ctx, conversations:)
}

fn poll(ctx: Context, turn: support.Turn) -> #(Int, String) {
  support.call(ctx, turn, turn.token, "steering", "read", [])
}

pub fn a_person_who_left_gets_no_correction_test() -> Nil {
  use ctx, session, turn <- with_correction
  assert string.contains(poll(ctx, turn).1, "private correction")
  assert poll(disabled(ctx), turn) == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.states(ctx, session) == [sessions.Stopping]
}

pub fn a_poll_waits_for_the_identity_store_test() -> Nil {
  use ctx, session, turn <- with_correction
  assert poll(silent(ctx), turn) == #(503, "{\"error\":\"try_again\"}")
  assert support.states(ctx, session) == [sessions.Running]
}

fn next(ctx: Context, session: String, turn: support.Turn) -> stream.Next {
  stream.next(ctx, api_caller.TokenHolder, session, turn.id, 0)
}

pub fn an_open_stream_gives_its_reader_the_page_test() -> Nil {
  use ctx, session, turn <- with_correction
  let assert stream.Send(page:, ..) = next(ctx, session, turn)
  assert !list.is_empty(page.events)
}

pub fn an_open_stream_ends_for_a_person_who_left_test() -> Nil {
  use ctx, session, turn <- with_correction
  assert next(disabled(ctx), session, turn) == stream.Stop
}

pub fn an_open_stream_ends_for_who_no_longer_owns_the_turn_test() -> Nil {
  use ctx, session, turn <- with_correction
  assert next(owned_by(ctx, Ok("somebody-else")), session, turn) == stream.Stop
}

pub fn an_open_stream_waits_while_a_right_is_unknown_test() -> Nil {
  use ctx, session, turn <- with_correction
  assert next(silent(ctx), session, turn) == stream.Retry
  assert next(owned_by(ctx, Error(rights.TryAgain)), session, turn)
    == stream.Retry
}

/// The session of a browser is asked for every page, and a database that is
/// away does not end it.
pub fn an_open_stream_ends_with_the_session_of_its_reader_test() -> Nil {
  use ctx, session, turn <- with_correction
  let assert Ok(people.SignedIn(cookie:, ..)) = people.sign_in_local(ctx.people)
  let assert Ok(visit) =
    people.resume_session(ctx.people, ctx.company, cookie:, unattended: False)
  let next = fn(ctx) {
    stream.next(ctx, api_caller.Browser(visit:, cookie:), session, turn.id, 0)
  }
  let assert stream.Send(..) = next(ctx)
  broken.database_away(ctx, fn(away) {
    assert next(Context(..ctx, people: away.people)) == stream.Retry
  })
  let assert Ok(Nil) = people.sign_out(ctx.people, cookie:)
  assert next(ctx) == stream.Stop
}

pub fn a_refused_request_is_not_sent_again_for_a_person_who_left_test() -> Nil {
  use ctx, _, turn <- with_correction
  let assert Ok(grant) =
    identity.verify_turn_token(ctx.turn_key, ctx.clock, turn.token, turn.id)
  assert turn_access.still_holds(ctx, grant)
  assert !turn_access.still_holds(disabled(ctx), grant)
  assert !turn_access.still_holds(silent(ctx), grant)
}
