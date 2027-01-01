//// A key withheld from an agent stays withheld in what the agent left for
//// later, on PostgreSQL. Such work runs as the agent of its conversation.

import agent_fence
import agent_keys
import audit
import delegation
import exception
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/time/timestamp
import hub/agent_support
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/erase
import hub/keyed_get_support as fixture
import hub/send_support
import hub/support.{type Turn}
import hub/team_board/personal
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board/start
import hub/trigger_loop
import manual_schedules
import people
import pog
import sessions
import skill_hub
import storage
import tasks
import triggers

fn send(
  hub: Context,
  turn: Turn,
  tool: String,
  arguments: List(#(String, String)),
) -> #(Int, String) {
  support.call(hub, turn, turn.token, "send", "send", [
    #("call_id", json.string("add")),
    #("tool", json.string(tool)),
    #("arguments", json.string(json.to_string(json.object(texts(arguments))))),
  ])
}

fn texts(fields: List(#(String, String))) -> List(#(String, json.Json)) {
  list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
}

fn schedule(prompt: String) -> List(#(String, String)) {
  [
    #("action", "add"),
    #("name", prompt),
    #("prompt", prompt),
    #("cron", "0 9 * * *"),
    #("zone", "UTC"),
  ]
}

fn card(title: String) -> List(#(String, json.Json)) {
  texts([#("action", "add"), #("title", title), #("assignee", "agent")])
}

/// The status that a keyed request of this turn gets.
fn ask(hub: Context, taken: #(Turn, String)) -> Int {
  let #(turn, claim) = taken
  let name = turns.sandbox_name(claim)
  let id = fixture.admit(hub, name, turn, "command")
  let host = fixture.host
  let reply =
    fixture.callback(hub, fixture.launcher, turn, id, name, host, "/status")
  assert fixture.finish(hub, id) == 204
  reply.0
}

/// A schedule or a wake-up of a written agent would run as the agent of the
/// person and keep a key that was withheld from the written one. Before one of
/// these tools is given to written agents, its work has to keep its maker, as
/// the card of a part does.
pub fn a_written_agent_leaves_no_work_for_later_test() -> Nil {
  use hub, _, first, _ <- fixture.personal
  turns.finish(hub, first, "Done")
  let agent = support.fresh("a")
  let tools = string.join(skill_hub.hub_tools, ", ")
  let fields = "tools: [" <> tools <> "]\n"
  agent_support.publish(hub.database, "company", agent, 1, fields, "Do it.")
  let session = support.fresh("chat")
  let #(turn, claim) = agent_support.asked(hub, session, "company/" <> agent)
  let granted = turns.tools(claim)
  assert list.contains(granted, "sandbox")
  list.each(["schedule", "wake", "conversation_mode", "chat_message"], fn(tool) {
    assert !list.contains(granted, tool)
    assert !list.contains(skill_hub.hub_tools, tool)
  })
  let denied = #(403, "{\"error\":\"tool_denied\"}")
  assert send(hub, turn, "schedule", schedule("Later")) == denied
  assert support.call(hub, turn, turn.token, "tasks", "card", card("Later"))
    == denied
}

/// The split gives a part to the written agent `scope/name`, whose turn is
/// stopped. Gives the card after its owner unblocked it.
fn stopped_part(hub: Context, address: String) -> #(String, tasks.Task) {
  let person = people.local_user.id
  let lead = support.claimed(hub, support.fresh("chat"))
  let title = support.fresh("Part")
  let arguments =
    turns.arguments([turns.part(title, address)], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let assert #(200, _) = turns.call(hub, lead, arguments)
  let #(part, _) = turns.take(hub, title)
  let card = delegation.task_id(lead.id, "split", 0)
  let assert Ok(Some(executor)) =
    delegation.executor(hub.database, card, lead.id)
  let assert Ok(_) = sessions.stop_turn(hub.turns, executor, part.id)
  let assert Ok(_) = sessions.confirm_stop(hub.turns, part.id, 1)
  settle.pass(hub)
  let board = "person/" <> person
  let assert Ok(_) =
    tasks.unblock(hub.tasks, board_id: board, task_id: card, claim_no: 1)
  let assert Ok(found) = tasks.get(hub.tasks, board, card)
  #(title, found)
}

fn run_again(
  hub: Context,
  card: tasks.Task,
) -> Result(tasks.Outcome, shared.Problem) {
  let person = people.local_user.id
  let mine = shared.personal(hub, person, audit.Person(person))
  start.run(mine, person, card, card.claim_no)
}

fn published(hub: Context, scope: String) -> String {
  let agent = support.fresh("a")
  let tools = string.join(skill_hub.hub_tools, ", ")
  let fields = "tools: [" <> tools <> "]\n"
  agent_support.publish(hub.database, scope, agent, 1, fields, "Do it.")
  agent
}

/// The owner of the card runs the part again, outside the split and in another
/// conversation.
pub fn a_part_that_its_owner_runs_again_keeps_its_agent_test() -> Nil {
  use hub, _, first, _ <- fixture.personal
  turns.finish(hub, first, "Done")
  let agent = published(hub, "company")
  let #(title, card) = stopped_part(hub, "company/" <> agent)
  let assert Ok(_) = run_again(hub, card)
  let again = turns.take(hub, title)
  assert ask(hub, again) == 200
  let key = agent_keys.Withheld("health", "company", agent)
  assert agent_keys.withhold(hub.database, key) == Ok(True)
  use <- exception.defer(fn() {
    assert agent_keys.allow(hub.database, key) == Ok(True)
  })
  assert ask(hub, again) == 403
}

/// Erasing what the part wrote leaves its card, which can run again.
pub fn a_part_whose_conversation_was_erased_keeps_its_agent_test() -> Nil {
  use hub, _, first, _ <- fixture.personal
  turns.finish(hub, first, "Done")
  let agent = published(hub, "company")
  let #(title, card) = stopped_part(hub, "company/" <> agent)
  let assert Ok(Some(executor)) =
    delegation.part_session(hub.database, card.task_id)
  let assert Ok(Nil) =
    erase.conversation(
      hub.database,
      hub.turns,
      executor,
      by: audit.Installation,
    )
  let assert Ok(_) = run_again(hub, card)
  withheld_at_once(hub, turns.take(hub, title), agent)
}

/// The split made the card and could not give its conversation the agent.
pub fn a_part_that_never_got_its_agent_gets_it_from_its_owner_test() -> Nil {
  use hub, _, first, _ <- fixture.personal
  turns.finish(hub, first, "Done")
  let agent = published(hub, "company")
  let lead = support.claimed(hub, support.fresh("chat"))
  let title = support.fresh("Part")
  let arguments =
    turns.arguments([turns.part(title, "company/" <> agent)], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  refuse_choice(hub, agent)
  let _ = turns.call(hub, lead, arguments)
  allow_choice(hub, agent)
  let card = delegation.task_id(lead.id, "split", 0)
  let assert Ok(found) =
    tasks.get(hub.tasks, "person/" <> people.local_user.id, card)
  let assert Ok(_) = run_again(hub, found)
  withheld_at_once(hub, turns.take(hub, title), agent)
}

fn withheld_at_once(hub: Context, turn: #(Turn, String), agent: String) -> Nil {
  assert ask(hub, turn) == 200
  let key = agent_keys.Withheld("health", "company", agent)
  assert agent_keys.withhold(hub.database, key) == Ok(True)
  use <- exception.defer(fn() {
    assert agent_keys.allow(hub.database, key) == Ok(True)
  })
  assert ask(hub, turn) == 403
}

/// The choice of this agent fails in the database until `allow_choice`.
fn refuse_choice(hub: Context, agent: String) -> Nil {
  let refuse = "refuse_" <> string.replace(agent, "-", "_")
  run(hub, "create function skill_hub." <> refuse <> "() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$")
  run(hub, "create trigger " <> refuse <> " before insert
     on skill_hub.chosen_agent for each row when (new.name = '" <> agent <> "')
     execute function skill_hub." <> refuse <> "()")
}

fn allow_choice(hub: Context, agent: String) -> Nil {
  let refuse = "refuse_" <> string.replace(agent, "-", "_")
  run(hub, "drop function skill_hub." <> refuse <> "() cascade")
}

fn run(hub: Context, statement: String) -> Nil {
  let assert Ok(_) = pog.query(statement) |> pog.execute(on: hub.database)
  Nil
}

pub fn a_part_whose_agent_is_retired_is_not_run_by_another_test() -> Nil {
  use hub, _, first, _ <- fixture.personal
  turns.finish(hub, first, "Done")
  let agent = published(hub, "company")
  let #(_, card) = stopped_part(hub, "company/" <> agent)
  let assert Ok(Nil) = {
    use tx <- storage.transaction(hub.database, fn(failure) { failure })
    agent_fence.record_retirement(
      tx,
      "company",
      agent,
      1,
      retired: True,
      actor: people.local_user.id,
    )
  }
  assert run_again(hub, card) == Error(shared.Refused(tasks.NotAllowed))
  let assert Ok(after) =
    tasks.get(hub.tasks, "person/" <> people.local_user.id, card.task_id)
  assert after.status == tasks.Blocked
}

pub fn a_key_taken_from_the_agent_of_a_person_is_gone_from_its_later_work_test() -> Nil {
  use hub, _, first, _ <- fixture.personal
  turns.finish(hub, first, "Done")
  let hub = Context(..hub, approval_seconds: 600)
  let person = people.local_user.id
  let session = support.fresh("chat")
  let turn = support.claimed(hub, session)
  let title = support.fresh("Card")
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "tasks", "card", card(title))
  let prompt = support.fresh("Ask the tracker")
  assert send(hub, turn, "schedule", schedule(prompt)) == send_support.waiting
  let assert #(200, _) = send_support.wait(hub, turn)
  let assert [asked] = send_support.cards(hub, session)
  let assert #(200, _) =
    send_support.answer(hub, session, turn.id, asked, "approve")
  let turn = send_support.resume(hub, session)
  let assert "scheduled, id: " <> id =
    send_support.content(send(hub, turn, "schedule", schedule(prompt)))
  turns.finish(hub, turn, "Done")
  let #(now, _) =
    timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time())
  let assert Ok(_) = manual_schedules.enqueue(hub.database, person, id, "now")
  trigger_loop.pass(hub, now)
  let run = turns.take(hub, prompt)
  personal.dispatch(hub)
  let work = turns.take(hub, title)
  assert ask(hub, run) == 200
  assert ask(hub, work) == 200
  let key = agent_keys.Withheld("health", "personal", person)
  assert agent_keys.withhold(hub.database, key) == Ok(True)
  use <- exception.defer(fn() {
    assert agent_keys.allow(hub.database, key) == Ok(True)
  })
  assert ask(hub, run) == 403
  assert ask(hub, work) == 403
  let assert Ok(True) = triggers.remove(hub.database, person_id: person, id:)
  Nil
}
