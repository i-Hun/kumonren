//// What the model profile changes in the hub, and what it does not: how early
//// the working copy is reduced, and no right of a turn.

import audit
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/model_profile.{type ModelProfile, Free, Guided}
import hub/support.{type Turn}
import identity
import pog

const profiles = [Free, Guided]

/// Gives the plan for one profile and the limits that it was asked for.
fn planned(
  profile: ModelProfile,
  input_tokens: Int,
  answer: fn(Int) -> history.Context,
) -> #(history.Context, List(Int)) {
  let asked = process.new_subject()
  let assert Ok(plan) =
    model_profile.plan(profile, input_tokens, fn(limit) {
      process.send(asked, limit)
      Ok(answer(limit))
    })
  #(plan, received(asked))
}

fn received(asked: process.Subject(Int)) -> List(Int) {
  case process.receive(asked, within: 0) {
    Ok(limit) -> [limit, ..received(asked)]
    Error(Nil) -> []
  }
}

pub fn a_guided_model_gets_shorter_results_test() -> Nil {
  assert model_profile.result_bytes(Free, 8192) == 2048
  assert model_profile.result_bytes(Guided, 8192) == 1024
}

pub fn a_free_model_is_planned_against_the_whole_input_test() -> Nil {
  let ready = fn(limit) { history.Ready([], limit) }
  assert planned(Free, 8000, ready) == #(history.Ready([], 8000), [8000])
}

/// A summary of `bytes` below half of the input, and what a quarter of it gets.
fn summary_at_half(
  bytes: Int,
  quarter: history.Context,
) -> fn(Int) -> history.Context {
  fn(limit) {
    case limit {
      4000 -> history.Summarize(2, [], 1, bytes)
      2000 -> quarter
      _ -> history.Ready([], 5000)
    }
  }
}

pub fn a_guided_model_is_summarised_at_half_of_the_input_test() -> Nil {
  let answer = summary_at_half(500, history.Ready([], 1500))
  assert planned(Guided, 8000, answer)
    == #(history.Summarize(2, [], 1, 500), [4000, 2000])
}

pub fn a_summary_below_its_full_share_is_not_made_early_test() -> Nil {
  let answer = summary_at_half(499, history.Ready([], 1500))
  assert planned(Guided, 8000, answer)
    == #(history.Ready([], 5000), [4000, 8000])
}

pub fn no_early_summary_where_what_stays_is_over_a_quarter_test() -> Nil {
  let answer = summary_at_half(500, history.TooLarge(2500, 2000, False))
  assert planned(Guided, 8000, answer)
    == #(history.Ready([], 5000), [4000, 2000, 8000])
}

pub fn a_copy_that_stays_over_half_is_planned_against_the_whole_input_test() -> Nil {
  let answer = fn(limit) {
    case limit < 8000 {
      True -> history.TooLarge(5000, limit, False)
      False -> history.Ready([], 5000)
    }
  }
  assert planned(Guided, 8000, answer)
    == #(history.Ready([], 5000), [4000, 8000])
}

/// Below 32 tokens a quarter of the input has no room for any plan.
pub fn a_tiny_input_is_not_halved_test() -> Nil {
  let ready = fn(limit) { history.Ready([], limit) }
  assert planned(Guided, 31, ready) == #(history.Ready([], 31), [31])
}

fn hub(database: pog.Connection, profile: ModelProfile) -> Context {
  Context(
    ..support.hub(database, None),
    model_profile: profile,
    input_tokens: 8192,
  )
}

fn event(kind: String, fields: List(#(String, Json))) -> Json {
  json.object([#("kind", json.string(kind)), ..fields])
}

fn user(text: String) -> Json {
  event("user", [#("text", json.string(text))])
}

fn step(number: Int) -> List(Json) {
  call_with_result(number, 1500)
}

fn call_with_result(number: Int, bytes: Int) -> List(Json) {
  let id = "c" <> int.to_string(number)
  let asked =
    json.object([
      #("id", json.string(id)),
      #("name", json.string("bash")),
      #("arguments", json.string("{}")),
    ])
  [
    event("assistant", [
      #("text", json.string("")),
      #("reasoning", json.string("")),
      #("tool_calls", json.array([asked], fn(call) { call })),
    ]),
    event("started", [#("call_id", json.string(id))]),
    event("tool_result", [
      #("call_id", json.string(id)),
      #("content", json.string(string.repeat("y", bytes))),
    ]),
  ]
}

/// The working copy that each profile gets of one and the same journal.
fn copies(database: pog.Connection, events: List(Json)) -> #(String, String) {
  let context = hub(database, Free)
  let turn = support.claimed(context, support.fresh("s"))
  let ask = fn(context, action, body) {
    let assert #(200, reply) =
      support.call(context, turn, turn.token, action, "k", body)
    reply
  }
  ask(context, "events", [#("events", json.array(events, fn(e) { e }))])
  let copy = fn(profile) {
    let context = Context(..context, model_profile: profile)
    ask(context, "context", [#("tools_bytes", json.int(100))])
  }
  #(copy(Free), copy(Guided))
}

pub fn a_guided_copy_shortens_a_result_earlier_test() -> Nil {
  use database <- support.with_database
  let #(free, guided) = copies(database, [user("task"), ..step(1)])
  assert string.contains(free, string.repeat("y", 1500))
  assert !string.contains(guided, string.repeat("y", 1500))
  assert support.text_of(guided, "state") == "ready"
}

pub fn a_guided_copy_is_summarised_earlier_test() -> Nil {
  use database <- support.with_database
  let steps = list.flat_map([1, 2, 3, 4], step)
  let #(free, guided) = copies(database, [user("task"), ..steps])
  assert support.text_of(free, "state") == "ready"
  assert support.text_of(guided, "state") == "summarize"
}

pub fn a_guided_copy_that_cannot_reach_half_but_fits_is_sent_test() -> Nil {
  use database <- support.with_database
  let #(free, guided) = copies(database, [user(string.repeat("x", 5000))])
  assert support.text_of(free, "state") == "ready"
  assert guided == free
}

/// Half of the input has room for only a few bytes beside this question, or
/// for a summary but with over a quarter left to stay.
pub fn a_guided_copy_is_not_summarised_for_little_gain_test() -> Nil {
  use database <- support.with_database
  use question <- list.each([2000, 3000])
  let steps = list.flat_map([1, 2, 3, 4], call_with_result(_, 600))
  let #(free, guided) =
    copies(database, [user(string.repeat("x", question)), ..steps])
  assert support.text_of(free, "state") == "ready"
  assert guided == free
}

/// The claim of one turn and its repeat by a hub with the other setting.
fn claims(
  context: Context,
) -> #(String, String, identity.Grant, identity.Grant) {
  // A sandbox takes one turn at a time: none that other tests left may take it.
  support.drain(Context(..context, sandbox: None))
  let #(key, first) = support.open_and_claim(context, support.fresh("s"))
  let guided = Context(..context, model_profile: Guided)
  let assert #(200, second) = support.claim(guided, key)
  let grant = fn(body) {
    let assert Ok(grant) =
      identity.verify_turn_token(
        context.turn_key,
        context.clock,
        token: support.text_of(body, "token"),
        turn_id: support.text_of(body, "turn_id"),
      )
    grant
  }
  #(first, second, grant(first), grant(second))
}

/// The reply without what differs by the moment it was signed.
fn without_token(body: String) -> String {
  string.replace(body, support.text_of(body, "token"), "")
}

pub fn the_claim_names_the_profile_and_grants_the_same_in_both_test() -> Nil {
  use database <- support.with_database
  let local = hub(database, Free)
  let sandboxed = support.in_sandbox(local, support.fresh("box"))
  use context <- list.each([local, sandboxed])
  let #(free, guided, free_grant, guided_grant) = claims(context)
  assert support.text_of(free, "model_profile") == "free"
  assert support.text_of(guided, "model_profile") == "guided"
  assert without_token(free)
    == string.replace(without_token(guided), "\"guided\"", "\"free\"")
  assert free_grant == guided_grant
}

fn tool_reads(context: Context, turn: Turn) -> Int {
  let assert Ok(events) = audit.events(context.database, turn.id)
  list.count(events, fn(event) { event.event.kind == "tool.read" })
}

pub fn a_tool_outside_the_grant_is_refused_in_both_profiles_test() -> Nil {
  use database <- support.with_database
  use profile <- list.each(profiles)
  let context = hub(database, profile)
  let turn = support.claimed(context, support.fresh("s"))
  let #(name, _) = support.document(context)
  assert support.call(
      context,
      turn,
      turn.token,
      "tool-calls",
      "t",
      support.tool_body("atlas.write", name),
    )
    == #(403, "{\"error\":\"tool_denied\"}")
  assert tool_reads(context, turn) == 0
}
