//// A personal conversation splits its work into cards of the board of its
//// owner, which nobody else reads.

import audit
import delegation
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/agent_support
import hub/company_people
import hub/context.{type Context}
import hub/delegation_support as split
import hub/key_support
import hub/send_support
import hub/session_search
import hub/split_parts
import hub/steering_postgres_test as inbox
import hub/support.{type Turn}
import hub/task_thread_api
import hub/team_board/personal
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board/start
import hub/team_board_support.{type World} as board
import instructions
import people.{type Person}
import sessions
import task_assignments
import task_priority
import tasks
import wisp/simulate

/// A personal turn of `person`, who may be in no team.
type Chat {
  Chat(person: Person, session: String, turn: Turn, claim: String)
}

fn owner(world: World) -> Person {
  company_people.someone(world.database, "Alone")
}

fn chat(context: Context, person: Person) -> Chat {
  let question = support.fresh("Personal")
  let assert Ok(session) =
    context.conversations.open(person.id, question, support.fresh("s"))
  let assert Ok(_) =
    context.accept_message(session, support.fresh("k"), question, person.id)
  let #(turn, claim) = split.take(context, question)
  Chat(person, session, turn, claim)
}

fn background(world: World, chat: Chat, titles: List(String)) -> String {
  let parts = list.map(titles, split.part(_, ""))
  let arguments =
    split.arguments(parts, 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  split.call(world.context, chat.turn, arguments) |> send_support.content
}

fn handle(chat: Chat, position: Int) -> String {
  delegation.task_id(chat.turn.id, "split", position)
}

fn executor_session(world: World, chat: Chat, position: Int) -> String {
  let assert Ok(Some(session)) =
    delegation.executor(world.database, handle(chat, position), chat.turn.id)
  session
}

fn board_of(world: World, person: Person) -> List(tasks.Task) {
  let assert Ok(cards) =
    tasks.list(world.context.tasks, board_id: "person/" <> person.id)
  cards
}

fn card(world: World, chat: Chat, position: Int) -> tasks.Task {
  let assert Ok(found) =
    tasks.get(
      world.context.tasks,
      "person/" <> chat.person.id,
      handle(chat, position),
    )
  found
}

fn control(
  world: World,
  turn: Turn,
  handle: String,
  attempt: String,
  action: String,
  text: String,
) -> #(Int, String) {
  let arguments =
    json.object([
      #("handle", json.string(handle)),
      #("attempt", json.string(attempt)),
      #("action", json.string(action)),
      #("text", json.string(text)),
    ])
    |> json.to_string
  support.call(world.context, turn, turn.token, "send", "send", [
    #("call_id", json.string(support.fresh("control"))),
    #("tool", json.string("control_executor")),
    #("arguments", json.string(arguments)),
  ])
}

pub fn parts_of_a_personal_chat_are_cards_of_its_owner_only_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  use count <- list.each([1, 2])
  let lead = chat(world.context, person)
  assert list.contains(split.tools(lead.claim), "split_task")
  assert list.contains(split.tools(lead.claim), "control_executor")
  let parts = list.take(split.two(), count)
  split.splits(world.context, lead.turn, parts)
  let taken =
    list.map(parts, fn(part) { split.take(world.context, part.title) })
  let sandboxes =
    list.map(taken, fn(found) { split.sandbox_name(found.1) })
    |> list.prepend(split.sandbox_name(lead.claim))
  assert list.unique(sandboxes) == sandboxes
  let conversations =
    list.index_map(parts, fn(_, position) {
      executor_session(world, lead, position)
    })
  assert list.unique([lead.session, ..conversations])
    == [lead.session, ..conversations]
  list.each(parts, fn(part) {
    let assert [_] =
      list.filter(board_of(world, person), fn(c) { c.title == part.title })
    assert split.tasks_named(world, part.title) == 0
  })
  list.each(taken, fn(found) {
    split.finish(world.context, found.0, "Answer of " <> found.0.id)
  })
  split_parts.pass(world.context)
  let #(again, _) =
    split.take(world.context, support.text_of(lead.claim, "question"))
  assert again.id == lead.turn.id
  let report = send_support.content(split.split(world.context, again, parts))
  list.each(taken, fn(found) {
    assert string.contains(report, "Answer of " <> found.0.id)
  })
  split.finish(world.context, again, "Done")
  settle.pass(world.context)
  list.index_map(parts, fn(_, position) {
    assert card(world, lead, position).status == tasks.Done
  })
  Nil
}

pub fn a_background_split_of_a_personal_chat_returns_handles_test() -> Nil {
  use world <- board.with_world
  let lead = chat(world.context, owner(world))
  let title = support.fresh("Back")
  let receipt = background(world, lead, [title])
  assert string.contains(receipt, handle(lead, 0))
  let #(turn, _) = split.take(world.context, title)
  split.finish(world.context, turn, "Back done")
}

pub fn another_person_reaches_nothing_of_a_personal_split_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  let other = world.bo
  let lead = chat(world.context, person)
  let title = support.fresh("Secret")
  let _receipt = background(world, lead, [title])
  let #(turn, _) = split.take(world.context, title)
  let session = executor_session(world, lead, 0)
  let task = handle(lead, 0)
  assert board_of(world, other) == []
  let read = fn(who) {
    let request = simulate.request(http.Get, "/")
    task_thread_api.read(request, world.context, who, [task]).status
  }
  assert read(person) == 200
  assert read(other) == 404
  assert access.may_read_session(world.context, person, session) == Ok(True)
  assert access.may_read_session(world.context, other, session) == Ok(False)
  assert access.may_read_session(world.context, other, lead.session)
    == Ok(False)
  let theirs = chat(world.context, other)
  list.each(["inspect", "steer", "stop", "resume"], fn(action) {
    let text = case action {
      "inspect" | "stop" -> ""
      _ -> "Tell me"
    }
    let reply = control(world, theirs.turn, task, turn.id, action, text)
    assert reply == #(403, "{\"error\":\"tool_denied\"}")
  })
  assert inbox.pending(world.context, turn) == []
  split.finish(world.context, turn, "Result of " <> title)
  split.finish(world.context, theirs.turn, "Done")
  // What the owner says in the conversation of the executor is found by them
  // only. The messages of the board are not searched at all.
  let follow = "Follow up " <> title
  let assert Ok(_) =
    world.context.accept_message(session, support.fresh("k"), follow, person.id)
  let #(said, _) = split.take(world.context, follow)
  split.finish(world.context, said, "Noted")
  let found = fn(conversation) {
    let assert Ok(right) = access.right_of(world.context, conversation)
    let arguments =
      json.object([#("query", json.string(title))]) |> json.to_string
    let assert Ok(reply) =
      session_search.for_agent(world.context, right, arguments)
    reply != "{\"matches\":[]}"
  }
  assert found(lead.session)
  assert !found(theirs.session)
}

/// The split and its conversation, as a hub leaves them that stops right after.
fn stored(world: World, lead: Chat, part: delegation.Work) -> Nil {
  let task_id = handle(lead, 0)
  let assert Ok(session_id) =
    access.conversation(
      world.context,
      lead.person.id,
      shared.conversation_name(1, task_id),
    )
  let new =
    delegation.New(
      lead_turn_id: lead.turn.id,
      call_id: "split",
      background: False,
      lead_session_id: lead.session,
      person: lead.person.id,
      team: "",
      digest: delegation.digest([part], 60),
      lead_agent: "",
      lead_model: support.text_of(lead.claim, "model"),
      wait_seconds: 3600,
    )
  let stored =
    delegation.Part(
      position: 0,
      task_id:,
      session_id:,
      title: part.title,
      instructions: part.instructions,
      agent: "",
    )
  let assert Ok(_) = delegation.add(world.database, new, [stored])
  Nil
}

pub fn a_board_pass_completes_a_stored_personal_split_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  let lead = chat(world.context, person)
  let part = split.part(support.fresh("Stored"), "")
  stored(world, lead, part)
  // A card that the hub made and did not start before it was gone.
  let assert Ok(_) =
    tasks.create_card(
      world.context.tasks,
      board_id: "person/" <> person.id,
      task_id: handle(lead, 0),
      title: part.title,
      body: part.instructions,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: Some("agent"),
      model: Some(world.context.model),
      chat_model: None,
      priority: task_priority.normal,
    )
  personal.dispatch(world.context)
  assert card(world, lead, 0).claim_no == 0
  split_parts.pass(world.context)
  assert card(world, lead, 0).claim_no == 1
  let #(turn, _) = split.take(world.context, part.title)
  split.finish(world.context, turn, "Stored done")
  split.finish(world.context, lead.turn, "Done")
}

pub fn an_owner_controls_a_part_and_the_card_finishes_after_resume_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  // With and without a board pass between the stop and the resume.
  use settled <- list.each([True, False])
  let lead = chat(world.context, person)
  let title = support.fresh("Control")
  let _receipt = background(world, lead, [title])
  let #(first, _) = split.take(world.context, title)
  let task = handle(lead, 0)
  let act = fn(attempt, action, text) {
    control(world, lead.turn, task, attempt, action, text)
    |> send_support.content
  }
  assert string.contains(act(first.id, "inspect", ""), "running")
  assert string.contains(act(first.id, "steer", "Go north"), "steered")
  let assert [#(_, note)] = inbox.pending(world.context, first)
  assert string.contains(note, "Go north")
  assert string.contains(act(first.id, "stop", ""), "stopping")
  let assert Ok(_) = sessions.confirm_stop(world.context.turns, first.id, 1)
  case settled {
    True -> {
      settle.pass(world.context)
      assert card(world, lead, 0).status == tasks.Ready
      let before = card(world, lead, 0).claim_no
      personal.dispatch(world.context)
      assert card(world, lead, 0).claim_no == before
      assert !split.claimable(world.context, title)
    }
    False -> Nil
  }
  assert string.contains(act(first.id, "resume", "Finish it"), "resumed")
  let #(next, _) = split.take(world.context, "Finish it")
  assert next.id != first.id
  settle.pass(world.context)
  assert card(world, lead, 0).status == tasks.Running
  split.finish(world.context, next, "Finished")
  settle.pass(world.context)
  assert card(world, lead, 0).status == tasks.Done
}

pub fn stopping_a_personal_lead_stops_its_executors_test() -> Nil {
  use world <- board.with_world
  let lead = chat(world.context, owner(world))
  let parts = split.two()
  let assert [first, _] = parts
  split.splits(world.context, lead.turn, parts)
  let #(turn, _) = split.take(world.context, first.title)
  let assert Ok(_) =
    sessions.stop_turn(world.context.turns, lead.session, lead.turn.id)
  split_parts.pass(world.context)
  let assert Ok(state) = sessions.read_turn(world.database, turn.id)
  assert state == sessions.Stopping
  let assert Ok(_) = sessions.confirm_stop(world.context.turns, turn.id, 1)
  settle.pass(world.context)
  assert card(world, lead, 0).status == tasks.Ready
}

pub fn a_start_of_the_owner_is_a_run_outside_the_split_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  let lead = chat(world.context, person)
  let title = support.fresh("Manual")
  let _receipt = background(world, lead, [title])
  let #(first, _) = split.take(world.context, title)
  let task = handle(lead, 0)
  let halt = fn(turn: Turn) {
    let assert Ok(_) =
      sessions.stop_turn(
        world.context.turns,
        executor_session(world, lead, 0),
        turn.id,
      )
    let assert Ok(_) = sessions.confirm_stop(world.context.turns, turn.id, 1)
    Nil
  }
  halt(first)
  let resumed =
    control(world, lead.turn, task, first.id, "resume", "Once more")
    |> send_support.content
  assert string.contains(resumed, "resumed")
  let #(second, _) = split.take(world.context, "Once more")
  halt(second)
  settle.pass(world.context)
  assert card(world, lead, 0).status == tasks.Ready
  let mine = shared.personal(world.context, person.id, audit.Person(person.id))
  let found = card(world, lead, 0)
  let assert Ok(_) = start.run(mine, person.id, found, found.claim_no)
  let #(own, claim) = split.take(world.context, title)
  assert list.contains(split.tools(claim), "schedule")
  settle.pass(world.context)
  assert card(world, lead, 0).status == tasks.Running
  split.finish(world.context, own, "Blocked: no data")
  settle.pass(world.context)
  assert card(world, lead, 0).status == tasks.Blocked
  // The lead has unread updates of its part, so it is stopped, not finished.
  let assert Ok(_) =
    sessions.stop_turn(world.context.turns, lead.session, lead.turn.id)
  Nil
}

pub fn a_program_with_a_key_of_a_person_splits_nothing_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  let key = key_support.key(world.context, person.id)
  let turn = key_support.asked(world.context, key, "orders")
  assert split.split(world.context, turn, split.two())
    == #(403, "{\"error\":\"tool_denied\"}")
  assert board_of(world, person) == []
  split.finish(world.context, turn, "Done")
  key_support.revoke(world.context, key)
}

/// A turn of a personal conversation of the local user, with a written agent.
fn written(world: World, agent: String) -> #(support.Turn, String) {
  let question = support.fresh("Written")
  let path = "/api/v1/sessions/" <> support.fresh("s") <> "/messages"
  let request =
    support.post(path, support.access_token, support.fresh("k"), [
      #("text", json.string(question)),
      #("agent", json.string(agent)),
    ])
  let assert #(202, _) = support.send(world.context, request)
  split.take(world.context, question)
}

fn published(world: World, tools: String) -> String {
  let name = support.fresh("a")
  agent_support.publish(world.database, "company", name, 1, tools, "Help.")
  "company/" <> name
}

pub fn an_executor_of_a_personal_split_has_no_private_tools_test() -> Nil {
  use world <- board.with_world
  let lead = chat(world.context, owner(world))
  assert list.contains(split.tools(lead.claim), "schedule")
  assert list.contains(split.tools(lead.claim), "ask_agent")
  let part = split.part(support.fresh("Plain"), "")
  split.splits(world.context, lead.turn, [part])
  let #(turn, claim) = split.take(world.context, part.title)
  list.each(
    [
      "split_task", "control_executor", "ask_agent", "schedule", "wake",
      "machine_command", "session_search", "remember", "conversation_mode",
    ],
    fn(tool) {
      assert !list.contains(split.tools(claim), tool)
    },
  )
  assert support.call(world.context, turn, turn.token, "tasks", "list", [
      #("action", json.string("list")),
    ]).0
    == 403
  split.finish(world.context, turn, "Done")
}

pub fn a_narrow_personal_lead_gets_no_wider_executor_test() -> Nil {
  use world <- board.with_world
  let narrow = published(world, "tools: [sandbox, split_task]\n")
  let wide = published(world, "tools: [sandbox, send]\n")
  let #(lead, claim) = written(world, narrow)
  assert list.contains(split.tools(claim), "split_task")
  let part = split.part(support.fresh("Wide"), wide)
  let reply = send_support.content(split.split(world.context, lead, [part]))
  assert string.contains(reply, "may do more than yours")
  split.finish(world.context, lead, "Done")
}

/// Its owner is the person who wrote them, so a helper without an agent of its
/// own works in their way too. A helper that people wrote does not.
pub fn an_executor_gets_the_instructions_of_the_person_unless_it_is_a_written_agent_test() -> Nil {
  use world <- board.with_world
  let person = owner(world)
  let text = support.fresh("Answer in French. ")
  let assert Ok(Nil) =
    instructions.write(world.database, person: person.id, text:, seen: 0)
  let lead = chat(world.context, person)
  assert support.text_of(lead.claim, "own_instructions") == text
  let plain = split.part(support.fresh("Plain"), "")
  let named =
    split.part(
      support.fresh("Named"),
      published(world, "tools: [sandbox, split_task]\n"),
    )
  split.splits(world.context, lead.turn, [plain, named])
  let given = fn(part: delegation.Work) {
    let #(turn, claim) = split.take(world.context, part.title)
    split.finish(world.context, turn, "Done")
    support.text_of(claim, "own_instructions")
  }
  assert given(plain) == text
  assert given(named) == ""
}
