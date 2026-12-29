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
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  run(context, company_people.someone(database, "Ann"))
  support.drain(context)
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

fn answer(context: Context, person: Person, cursor: Option(String)) -> Answer {
  let assert #(200, body) = lists.listed(context, person, cursor)
  let decoder = {
    use found <- decode.field("sessions", decode.list(seen_decoder()))
    use active <- decode.field("active", decode.list(seen_decoder()))
    use next <- decode.field("next_cursor", decode.optional(decode.string))
    decode.success(Answer(found, active, next))
  }
  let assert Ok(answer) = json.parse(body, decoder)
  answer
}

fn entry(context: Context, person: Person, name: String) -> Seen {
  let assert Ok(found) =
    list.find(answer(context, person, None).sessions, fn(seen) {
      seen.name == name
    })
  found
}

/// The local user reads one conversation, which makes its news seen.
fn open(context: Context, name: String) -> Nil {
  let assert #(200, _) = support.read(context, name)
  Nil
}

/// Sends another message into the conversation and claims its turn.
fn next_turn(context: Context, name: String) -> String {
  let text = "Again " <> name
  let path = "/api/v1/sessions/" <> name <> "/messages"
  let body = [#("text", json.string(text))]
  let key = support.fresh("key")
  let request = support.post(path, support.access_token, key, body)
  let assert #(202, _) = support.send(context, request)
  let #(_, claimed) = support.claim_until(context, text, 100)
  support.text_of(claimed, "turn_id")
}

fn local() -> Person {
  people.local_user
}

/// A conversation of the local user whose turn an engine holds.
fn claimed(context: Context) -> #(String, Turn) {
  let name = support.fresh("activity")
  #(name, support.claimed(context, name))
}

fn record(
  context: Context,
  turn: Turn,
  key: String,
  event: history.Event,
) -> Nil {
  let assert Ok(_) =
    history.record_event(
      context.history,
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

fn pause(context: Context, turn: Turn) -> Nil {
  let until = timestamp.to_rfc3339(later(), duration.seconds(0))
  let assert Ok(Nil) =
    sessions.wait_claim(context.database, turn.id, 1, Some(until))
  Nil
}

pub fn a_conversation_without_a_turn_is_idle_test() -> Nil {
  use context, ann <- with_hub
  let name = support.fresh("s")
  lists.say(context, ann, None, name, "Hello")
  assert entry(context, ann, name)
    == Seen(name, None, "idle", None, 0, 0, False)
  assert answer(context, ann, None).active == []
}

pub fn a_working_turn_says_its_step_test() -> Nil {
  use context, _ <- with_hub
  let #(name, turn) = claimed(context)
  let step = fn() {
    let found = entry(context, local(), name)
    assert found.state == "working"
    assert !found.unread
    found.step
  }
  assert step() == Some(Step("model", None, None))
  record(context, turn, "e1", reply([#("a", "read"), #("b", "bash")]))
  assert step() == Some(Step("tool", Some("read"), None))
  record(context, turn, "e2", history.Said(history.ToolResult("a", "ok", None)))
  assert step() == Some(Step("tool", Some("bash"), None))
  record(context, turn, "e3", history.Said(history.ToolResult("b", "ok", None)))
  assert step() == Some(Step("model", None, None))
  pause(context, turn)
  assert step() == Some(Step("paused", None, None))
  assert list.map(answer(context, local(), None).active, fn(seen) { seen.name })
    |> list.contains(name)
}

pub fn a_stop_that_was_asked_is_shown_test() -> Nil {
  use context, _ <- with_hub
  let #(name, turn) = claimed(context)
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(context.turns, session_id: name, turn_id: turn.id)
  let found = entry(context, local(), name)
  assert found.state == "working"
  assert found.step == Some(Step("stopping", None, None))
}

pub fn an_approval_waits_for_the_person_until_it_is_read_test() -> Nil {
  use context, _ <- with_hub
  let #(name, turn) = claimed(context)
  ask_approval(context, turn, local())
  let found = entry(context, local(), name)
  assert found.state == "waiting"
  assert found.step == Some(Step("approval", Some("bash"), None))
  assert found.unread
  open(context, name)
  let found = entry(context, local(), name)
  assert found.state == "waiting"
  assert !found.unread
}

fn ask_approval(context: Context, turn: Turn, person: Person) -> Nil {
  let assert Ok(approvals.Waiting(_)) =
    approvals.request(
      approvals.postgres(context.database),
      mode: approvals.AlwaysAsk,
      request_id: support.fresh("card"),
      turn_id: turn.id,
      tool: "bash",
      arguments: "{}",
      approvers: [person.id],
      ttl_seconds: 600,
    )
  let assert #(200, _) = send_support.wait(context, turn)
  Nil
}

pub fn a_question_waits_with_its_clipped_text_test() -> Nil {
  use context, _ <- with_hub
  let #(name, turn) = claimed(context)
  let long = string.repeat("ü", 300)
  let arguments =
    json.object([
      #("question", json.string(long)),
      #("options", json.array(["a", "b"], json.string)),
      #("default", json.string("a")),
      #("wait_minutes", json.int(30)),
    ])
    |> json.to_string
  question_support.waits(context, turn, arguments)
  let found = entry(context, local(), name)
  assert found.state == "waiting"
  assert found.step
    == Some(Step("question", None, Some(string.repeat("ü", 200))))
  assert found.unread
  open(context, name)
  assert !entry(context, local(), name).unread
}

pub fn an_end_is_news_until_it_is_read_test() -> Nil {
  use context, _ <- with_hub
  let #(name, turn) = claimed(context)
  let assert Ok(_) =
    sessions.complete_turn(context.turns, turn.id, 1, "Done", "")
  let found = entry(context, local(), name)
  assert #(found.state, found.step, found.unread) == #("idle", None, True)
  open(context, name)
  assert !entry(context, local(), name).unread
  // The next turn brings news again.
  let next = next_turn(context, name)
  let assert Ok(_) = sessions.fail_turn(context.turns, next, 1, "broke")
  let found = entry(context, local(), name)
  assert #(found.state, found.step, found.unread) == #("failed", None, True)
  open(context, name)
  assert !entry(context, local(), name).unread
}

pub fn the_cost_of_all_turns_and_the_chosen_agent_are_shown_test() -> Nil {
  use context, _ <- with_hub
  let #(name, first) = claimed(context)
  spend(context, first.id, 100)
  let assert Ok(_) = sessions.fail_turn(context.turns, first.id, 1, "broke")
  let second = next_turn(context, name)
  spend(context, second, 20)
  let assert Ok(True) =
    skill_hub.choose_agent(
      context.database,
      conversation: name,
      scope: "company",
      name: "on-call",
    )
  let found = entry(context, local(), name)
  assert #(found.settled, found.held) == #(0, 120)
  assert found.agent == Some("company/on-call")
}

fn spend(context: Context, turn_id: String, micro: Int) -> Nil {
  assert usage.reserve(
      usage.postgres(context.database),
      request_id: support.fresh("r"),
      turn_id:,
      account: context.account,
      period: context.period,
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
  use context, _ <- with_hub
  let #(name, turn) = claimed(context)
  ask_approval(context, turn, local())
  list.repeat(Nil, 50)
  |> list.each(fn(_) {
    lists.say(context, local(), None, support.fresh("newer"), "Newer")
  })
  let first = answer(context, local(), None)
  assert !list.any(first.sessions, fn(seen) { seen.name == name })
  let assert Ok(found) = list.find(first.active, fn(seen) { seen.name == name })
  assert found.state == "waiting"
  let second = answer(context, local(), first.next)
  assert list.any(second.sessions, fn(seen) { seen.name == name })
  assert second.active == []
  // Removed stays removed.
  let assert #(204, _) = lists.remove(context, local(), name)
  assert !list.any(answer(context, local(), None).active, fn(seen) {
    seen.name == name
  })
}

pub fn nobody_sees_the_state_of_another_persons_conversation_test() -> Nil {
  use database <- support.with_database
  let context = support.with_sandboxes(support.hub(database, None))
  support.drain(context)
  use admin <- company_people.with_administrator(database)
  let ann = company_people.someone(database, "Ann")
  let bob = company_people.someone(database, "Bob")
  let team = company_people.team_of(database, admin, ann.id)
  join(database, admin, team, bob.id)
  join(database, admin, team, local().id)
  let #(own, shared) = #(support.fresh("own"), support.fresh("shared"))
  let own_id = lists.say(context, ann, None, own, "Own of Ann")
  let shared_id = lists.say(context, ann, Some(team), shared, "Team of Ann")
  // A turn that waits for an engine works too.
  list.each([own_id, shared_id], fn(session_id) {
    let assert Ok(_) =
      sessions.open_turn(
        context.turns,
        turn_id: support.fresh("turn"),
        session_id:,
        message_sequence: 1,
      )
  })
  assert list.length(answer(context, ann, None).active) == 2
  list.each([bob, local()], fn(person) {
    let assert #(200, body) = lists.listed(context, person, None)
    list.each([own, shared, own_id, shared_id], fn(secret) {
      assert !string.contains(body, secret)
    })
    assert !list.any(answer(context, person, None).active, fn(seen) {
      seen.name == own || seen.name == shared
    })
  })
  assert answer(context, bob, None).active == []
  support.drain(context)
}

fn join(
  database: pog.Connection,
  admin: String,
  team: String,
  member: String,
) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member:,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  Nil
}
