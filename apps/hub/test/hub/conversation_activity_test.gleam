//// What the list says about each conversation: its state, what it waits for,
//// what it cost and whether it has news. Nobody learns any of it about the
//// conversation of another person.

import approvals
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/duration
import gleam/time/timestamp.{type Timestamp}
import history
import hub/company_people
import hub/context.{type Context}
import hub/conversation_list_support as lists
import hub/question_support
import hub/send_support
import hub/support.{type Turn}
import people.{type Person}
import pog
import rights
import sessions
import skill_hub
import usage

type Step {
  Step(kind: String, tool: Option(String), text: Option(String))
}

type Seen {
  Seen(
    name: String,
    agent: Option(String),
    state: String,
    step: Option(Step),
    settled: Int,
    held: Int,
    unread: Bool,
  )
}

type Answer {
  Answer(sessions: List(Seen), active: List(Seen), next: Option(String))
}

fn with_hub(run: fn(Context, Person) -> Nil) -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None)
  support.drain(ctx)
  run(ctx, company_people.someone(db, "Ann"))
  support.drain(ctx)
}

fn seen_decoder() -> decode.Decoder(Seen) {
  let step = {
    use kind <- decode.field("kind", decode.string)
    use tool <- decode.field("tool", decode.optional(decode.string))
    use text <- decode.field("text", decode.optional(decode.string))
    decode.success(Step(kind:, tool:, text:))
  }
  use name <- decode.field("name", decode.string)
  use agent <- decode.field("agent", decode.optional(decode.string))
  use state <- decode.field("state", decode.string)
  use step <- decode.field("step", decode.optional(step))
  use settled <- decode.subfield(["cost", "settled_micro"], decode.int)
  use held <- decode.subfield(["cost", "held_micro"], decode.int)
  use unread <- decode.field("unread", decode.bool)
  decode.success(Seen(name:, agent:, state:, step:, settled:, held:, unread:))
}

fn answer(ctx: Context, person: Person, cursor: Option(String)) -> Answer {
  let assert #(200, body) = lists.listed(ctx, person, cursor)
  let decoder = {
    use found <- decode.field("sessions", decode.list(seen_decoder()))
    use active <- decode.field("active", decode.list(seen_decoder()))
    use next <- decode.field("next_cursor", decode.optional(decode.string))
    decode.success(Answer(found, active, next))
  }
  let assert Ok(answer) = json.parse(body, decoder)
  answer
}

fn entry(ctx: Context, person: Person, name: String) -> Seen {
  let assert Ok(found) =
    list.find(answer(ctx, person, None).sessions, fn(seen) { seen.name == name })
  found
}

/// The local user reads one conversation, which makes its news seen.
fn open(ctx: Context, name: String) -> Nil {
  let assert #(200, _) = support.read(ctx, name)
  Nil
}

/// Sends another message into the conversation and claims its turn.
fn next_turn(ctx: Context, name: String) -> String {
  let text = "Again " <> name
  let path = "/api/v1/sessions/" <> name <> "/messages"
  let body = [#("text", json.string(text))]
  let key = support.fresh("key")
  let request = support.post(path, support.access_token, key, body)
  let assert #(202, _) = support.send(ctx, request)
  let #(_, claimed) = support.claim_until(ctx, text, 100)
  support.text_of(claimed, "turn_id")
}

fn local() -> Person {
  people.local_user
}

/// A conversation of the local user whose turn an engine holds.
fn claimed(ctx: Context) -> #(String, Turn) {
  let name = support.fresh("activity")
  #(name, support.claimed(ctx, name))
}

fn record(ctx: Context, turn: Turn, key: String, event: history.Event) -> Nil {
  let assert Ok(_) =
    history.record_event(
      ctx.history,
      turn_id: turn.id,
      request_key: key,
      event:,
    )
  Nil
}

fn reply(ids: List(#(String, String))) -> history.Event {
  let calls = list.map(ids, fn(call) { history.ToolCall(call.0, call.1, "{}") })
  history.Said(history.ModelReply("", "", calls))
}

fn later() -> Timestamp {
  timestamp.add(timestamp.system_time(), duration.minutes(5))
}

fn pause(ctx: Context, turn: Turn) -> Nil {
  let until = timestamp.to_rfc3339(later(), duration.seconds(0))
  let assert Ok(Nil) = sessions.wait_claim(ctx.db, turn.id, 1, Some(until))
  Nil
}

pub fn a_conversation_without_a_turn_is_idle_test() -> Nil {
  use ctx, ann <- with_hub
  let name = support.fresh("s")
  lists.say(ctx, ann, None, name, "Hello")
  assert entry(ctx, ann, name) == Seen(name, None, "idle", None, 0, 0, False)
  assert answer(ctx, ann, None).active == []
}

pub fn a_working_turn_says_its_step_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, turn) = claimed(ctx)
  let step = fn() {
    let found = entry(ctx, local(), name)
    assert found.state == "working"
    assert !found.unread
    found.step
  }
  assert step() == Some(Step("model", None, None))
  record(ctx, turn, "e1", reply([#("a", "read"), #("b", "bash")]))
  assert step() == Some(Step("tool", Some("read"), None))
  record(ctx, turn, "e2", history.Said(history.ToolResult("a", "ok", None)))
  assert step() == Some(Step("tool", Some("bash"), None))
  record(ctx, turn, "e3", history.Said(history.ToolResult("b", "ok", None)))
  assert step() == Some(Step("model", None, None))
  pause(ctx, turn)
  assert step() == Some(Step("paused", None, None))
  assert list.map(answer(ctx, local(), None).active, fn(seen) { seen.name })
    |> list.contains(name)
}

pub fn a_stop_that_was_asked_is_shown_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, turn) = claimed(ctx)
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(ctx.turns, session_id: name, turn_id: turn.id)
  let found = entry(ctx, local(), name)
  assert found.state == "working"
  assert found.step == Some(Step("stopping", None, None))
}

pub fn an_approval_waits_for_the_person_until_it_is_read_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, turn) = claimed(ctx)
  ask_approval(ctx, turn, local())
  let found = entry(ctx, local(), name)
  assert found.state == "waiting"
  assert found.step == Some(Step("approval", Some("bash"), None))
  assert found.unread
  open(ctx, name)
  let found = entry(ctx, local(), name)
  assert found.state == "waiting"
  assert !found.unread
}

fn ask_approval(ctx: Context, turn: Turn, person: Person) -> Nil {
  let assert Ok(approvals.Waiting(_)) =
    approvals.request(
      approvals.postgres(ctx.db),
      mode: approvals.AlwaysAsk,
      request_id: support.fresh("card"),
      turn_id: turn.id,
      tool: "bash",
      arguments: "{}",
      approvers: [person.id],
      ttl_seconds: 600,
    )
  let assert #(200, _) = send_support.wait(ctx, turn)
  Nil
}

pub fn a_question_waits_with_its_clipped_text_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, turn) = claimed(ctx)
  let long = string.repeat("ü", 300)
  let arguments =
    json.object([
      #("question", json.string(long)),
      #("options", json.array(["a", "b"], json.string)),
      #("default", json.string("a")),
      #("wait_minutes", json.int(30)),
    ])
    |> json.to_string
  question_support.waits(ctx, turn, arguments)
  let found = entry(ctx, local(), name)
  assert found.state == "waiting"
  assert found.step
    == Some(Step("question", None, Some(string.repeat("ü", 200))))
  assert found.unread
  open(ctx, name)
  assert !entry(ctx, local(), name).unread
}

pub fn an_end_is_news_until_it_is_read_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, turn) = claimed(ctx)
  let assert Ok(_) = sessions.complete_turn(ctx.turns, turn.id, 1, "Done", "")
  let found = entry(ctx, local(), name)
  assert #(found.state, found.step, found.unread) == #("idle", None, True)
  open(ctx, name)
  assert !entry(ctx, local(), name).unread
  // The next turn brings news again.
  let next = next_turn(ctx, name)
  let assert Ok(_) = sessions.fail_turn(ctx.turns, next, 1, "broke")
  let found = entry(ctx, local(), name)
  assert #(found.state, found.step, found.unread) == #("failed", None, True)
  open(ctx, name)
  assert !entry(ctx, local(), name).unread
}

pub fn the_cost_of_all_turns_and_the_chosen_agent_are_shown_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, first) = claimed(ctx)
  spend(ctx, first.id, 100)
  let assert Ok(_) = sessions.fail_turn(ctx.turns, first.id, 1, "broke")
  let second = next_turn(ctx, name)
  spend(ctx, second, 20)
  let assert Ok(True) =
    skill_hub.choose_agent(
      ctx.db,
      conversation: name,
      scope: "company",
      name: "on-call",
    )
  let found = entry(ctx, local(), name)
  assert #(found.settled, found.held) == #(0, 120)
  assert found.agent == Some("company/on-call")
}

fn spend(ctx: Context, turn_id: String, micro: Int) -> Nil {
  assert usage.reserve(
      usage.postgres(ctx.db),
      request_id: support.fresh("r"),
      turn_id:,
      account: ctx.account,
      period: ctx.period,
      route: "direct",
      request_digest: "digest",
      price_version: "1",
      maximum_micro: micro,
      turn_limit_micro: 1_000_000,
      turn_request_limit: 10,
      shares: [],
    )
    == Ok(usage.Done)
}

pub fn a_waiting_conversation_beyond_the_first_page_is_active_test() -> Nil {
  use ctx, _ <- with_hub
  let #(name, turn) = claimed(ctx)
  ask_approval(ctx, turn, local())
  list.repeat(Nil, 50)
  |> list.each(fn(_) {
    lists.say(ctx, local(), None, support.fresh("newer"), "Newer")
  })
  let first = answer(ctx, local(), None)
  assert !list.any(first.sessions, fn(seen) { seen.name == name })
  let assert Ok(found) = list.find(first.active, fn(seen) { seen.name == name })
  assert found.state == "waiting"
  let second = answer(ctx, local(), first.next)
  assert list.any(second.sessions, fn(seen) { seen.name == name })
  assert second.active == []
  // Removed stays removed.
  let assert #(204, _) = lists.remove(ctx, local(), name)
  assert !list.any(answer(ctx, local(), None).active, fn(seen) {
    seen.name == name
  })
}

pub fn nobody_sees_the_state_of_another_persons_conversation_test() -> Nil {
  use db <- support.with_database
  let ctx = support.with_sandboxes(support.hub(db, None))
  support.drain(ctx)
  use admin <- company_people.with_administrator(db)
  let ann = company_people.someone(db, "Ann")
  let bob = company_people.someone(db, "Bob")
  let team = company_people.team_of(db, admin, ann.id)
  join(db, admin, team, bob.id)
  join(db, admin, team, local().id)
  let #(own, shared) = #(support.fresh("own"), support.fresh("shared"))
  let own_id = lists.say(ctx, ann, None, own, "Own of Ann")
  let shared_id = lists.say(ctx, ann, Some(team), shared, "Team of Ann")
  // A turn that waits for an engine works too.
  list.each([own_id, shared_id], fn(session_id) {
    let assert Ok(_) =
      sessions.open_turn(
        ctx.turns,
        turn_id: support.fresh("turn"),
        session_id:,
        message_sequence: 1,
      )
  })
  assert list.length(answer(ctx, ann, None).active) == 2
  list.each([bob, local()], fn(person) {
    let assert #(200, body) = lists.listed(ctx, person, None)
    list.each([own, shared, own_id, shared_id], fn(secret) {
      assert !string.contains(body, secret)
    })
    assert !list.any(answer(ctx, person, None).active, fn(seen) {
      seen.name == own || seen.name == shared
    })
  })
  assert answer(ctx, bob, None).active == []
  support.drain(ctx)
}

fn join(
  db: pog.Connection,
  admin: String,
  team: String,
  member: String,
) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(db),
      scope: "team/" <> team,
      member:,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  Nil
}
