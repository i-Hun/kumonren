//// How a key ends: its owner revokes it, its time or its money is
//// over, or the owner may not work any more. What its program has begun ends
//// too.

import api_keys
import audit
import gleam/erlang/process
import gleam/http.{Delete, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/action_log_support as log
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_support
import hub/support
import people.{type Person}
import sessions
import wisp/simulate

fn with_ann(run: fn(Context, Person) -> Nil) -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  support.drain(context)
  run(context, company_people.someone(database, "Ann"))
}

fn ask_model(context: Context, turn: support.Turn) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    support.fresh("k"),
    support.model_body(support.model),
  )
}

/// Claims until the queue is empty: every claim gives up one turn that may not
/// run.
fn give_up(context: Context, session: String, left: Int) -> Nil {
  assert left > 0 as "the turn still waits"
  case support.states(context, session) {
    [sessions.Running] -> {
      let _ = support.claim(context, support.fresh("claim"))
      give_up(context, session, left - 1)
    }
    _ -> Nil
  }
}

/// One turn runs and one waits when the key ends.
fn stops_everything(
  context: Context,
  ann: Person,
  key: api_keys.Created,
  code: String,
  end: fn() -> Nil,
) -> Nil {
  let turn = key_support.asked(context, key, "running")
  assert key_support.say(context, key, "waiting", "r-1").0 == 202
  assert ask_model(context, turn).0 == 200
  end()
  let refused = key_support.problem(code, 401)
  assert key_support.say(context, key, "running", "r-2") == refused
  assert key_support.read(context, key, "sessions/running") == refused
  assert ask_model(context, turn).0 == 409
  let state = fn(name) {
    let session = key_support.session(context, key, ann.id, name)
    #(session, support.states(context, session))
  }
  assert state("running").1 == [sessions.Stopping]
  give_up(context, state("waiting").0, 100)
  assert state("waiting").1 == [sessions.Failed("key_ended")]
}

pub fn a_revoked_key_stops_what_its_program_has_begun_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  use <- stops_everything(context, ann, key, "key_revoked")
  key_support.revoke(context, key)
}

pub fn a_key_whose_time_is_over_stops_what_its_program_has_begun_test() -> Nil {
  use context, ann <- with_ann
  let seconds = 4
  let key =
    key_support.key_for(context, ann.id, team: None, agent: None, seconds:)
  use <- stops_everything(context, ann, key, "key_expired")
  process.sleep(seconds * 1000)
}

/// Another key and the owner go on.
pub fn a_revoked_key_ends_alone_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let other = key_support.key(context, ann.id)
  let turn = key_support.asked(context, other, "orders")
  key_support.revoke(context, key)
  assert ask_model(context, turn).0 == 200
  assert key_support.say(context, other, "orders", "r-2").0 == 202
}

/// One call of the model is held at 3039 microdollars and costs 120.
pub fn a_key_spends_no_more_than_its_limit_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let turn = key_support.asked(context, key, "orders")
  key_support.limit(context, key, 3000)
  assert ask_model(context, turn)
    == key_support.problem("key_limit_reached", 409)
  key_support.limit(context, key, 3039)
  assert ask_model(context, turn).0 == 200
  // Nothing is left of this limit, and a program hears it at once.
  key_support.limit(context, key, 120)
  assert key_support.say(context, key, "orders", "r-2")
    == key_support.problem("limit_reached", 409)
  assert key_support.say(context, key, "invoices", "r-1")
    == key_support.problem("limit_reached", 409)
  // Reading costs nothing.
  assert key_support.read(context, key, "sessions/orders").0 == 200
  key_support.limit(context, key, 10_000)
  assert key_support.say(context, key, "orders", "r-2").0 == 202
}

pub fn a_key_ends_with_the_access_of_its_owner_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let refused = key_support.problem("person_not_active", 401)
  let say = fn(context) { key_support.say(context, key, "orders", "r-1") }
  // The company does not answer for somebody whose browser is away.
  let starting = fn(answer) { Context(..context, may_start: fn(_) { answer }) }
  assert say(starting(Error(people.NotSignedIn))) == refused
  let later = key_support.problem("try_again", 503)
  assert say(starting(Ok(people.AskAgain))) == later
  assert say(starting(Ok(people.NoAnswer("timeout")))) == later
  let unknown =
    Context(..context, is_active: fn(_) { Error(people.TryAgain("away")) })
  assert say(unknown) == later
  let assert Ok(Nil) =
    people.disable(context.people, person_id: ann.id, by: audit.Installation)
  assert say(context) == refused
}

/// The key was let in, so each refusal to begin counts.
pub fn each_refusal_to_begin_is_in_the_log_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let context =
    Context(..context, may_start: fn(_) { Error(people.NotSignedIn) })
  let start = log.mark(context.database)
  list.each(["r-1", "r-2"], fn(request) {
    assert key_support.say(context, key, "orders", request)
      == key_support.problem("person_not_active", 401)
  })
  let entries = log.targeting(log.after(context.database, start), "api")
  assert log.who(entries)
    == list.repeat(#("key.refused", audit.Anonymous, None, audit.Denied), 2)
}

/// Whoever changes keys through the API changes only their own.
pub fn the_key_of_somebody_else_is_unknown_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let request = fn(method) {
    simulate.request(method, "/api/v1/keys/" <> key.id)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("limit_micro", json.int(1))]))
  }
  use method <- list.each([Put, Delete])
  assert support.send(context, request(method))
    == key_support.problem("unknown_key", 404)
  assert key_support.say(context, key, "orders", "r-1").0 == 202
}
