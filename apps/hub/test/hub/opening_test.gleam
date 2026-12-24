//// A turn goes on only with the reports it began with: its journal belongs to
//// the agent of its first claim.

import gleam/json
import gleam/list
import gleam/option.{None}
import history
import hub/answer
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support
import sessions

fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  run(ctx)
}

fn opening(agent: String, reports: String) -> String {
  "{\"kind\":\"opening\",\"profile\":\""
  <> agent
  <> "\",\"reports\":"
  <> reports
  <> ",\"model\":\""
  <> support.model
  <> "\",\"request_limit\":3,\"context_window\":0,\"max_output_tokens\":0,\"tools\":[{\"name\":\"read_result\",\"description\":\"Read\",\"parameters\":\"{}\",\"exclusive\":false}]}"
}

const comparison = #("compare_reports", "[\"a\",\"b\"]")

const personal = #("personal", "[]")

/// An engine begins a turn on this hub, records its opening and puts it down.
fn begun(ctx: Context, agent: #(String, String)) -> #(String, support.Turn) {
  let session = support.fresh("s")
  let turn = support.claimed(ctx, session)
  let assert Ok(replay) =
    json.parse(opening(agent.0, agent.1), answer.tree_decoder())
  let events = [
    history.Recorded(0, history.Said(history.System("rules"))),
    history.Recorded(0, history.Said(history.User("Compare " <> session))),
  ]
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "events", "journal-0", [
      #("events", history_wire.journal(events)),
      #("replay", replay),
    ])
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "release", "release", [])
  #(session, turn)
}

pub fn a_turn_ends_when_the_reports_changed_test() -> Nil {
  use ctx <- with_hub
  let comparing = support.comparing(ctx)
  use #(before, agent, after) <- list.each([
    #(comparing, comparison, ctx),
    #(comparing, comparison, support.with_sandboxes(ctx)),
    #(comparing, comparison, Context(..ctx, reports: ["a", "c"])),
    #(ctx, personal, comparing),
  ])
  let #(session, _) = begun(before, agent)
  assert support.claim(after, support.fresh("claim")) == #(204, "")
  assert support.states(ctx, session) == [sessions.Failed("reports_changed")]
}

pub fn a_turn_goes_on_with_the_same_reports_test() -> Nil {
  use ctx <- with_hub
  use #(hub, agent) <- list.each([
    #(support.comparing(ctx), comparison),
    #(ctx, personal),
  ])
  let #(session, turn) = begun(hub, agent)
  let assert #(200, body) = support.claim(hub, support.fresh("claim"))
  assert support.text_of(body, "turn_id") == turn.id
  let assert Ok(_) =
    sessions.fail_turn(hub.turns, turn_id: turn.id, claim_number: 2, code: "x")
  assert support.states(ctx, session) == [sessions.Failed("x")]
}
