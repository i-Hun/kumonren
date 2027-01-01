//// The card of a helper on a personal board after the split let it go: its
//// owner answers, and the card goes on like any other card of the agent.

import agent_fence
import autonomy_ceiling
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/autonomy.{Full}
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/send_support
import hub/split_parts
import hub/steering_postgres_test as inbox
import hub/stuck_support.{type Owner, Owner} as board
import hub/support.{type Turn}
import hub/team_board/personal
import hub/team_board/settle
import person_autonomy.{ReversibleOnly}
import pog
import sessions
import storage
import tasks

fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use owner <- board.with_newcomer
  run(Owner(..owner, context: Context(..owner.context, autonomy: Full)))
}

/// A part that a turn of a chat split off, its card, turn and claim.
type Part {
  Part(lead: Turn, title: String, card: String, turn: Turn)
}

fn part(owner: Owner, agent: String) -> Part {
  let #(_, lead) = board.chat(owner)
  let title = support.fresh("Part")
  let #(card, _) =
    turns.background(owner.context, lead, "split", turns.part(title, agent))
  let #(turn, _) = turns.take(owner.context, title)
  Part(lead:, title:, card:, turn:)
}

fn press(
  owner: Owner,
  card: String,
  action: String,
  fields: List(#(String, json.Json)),
) -> Nil {
  let request =
    support.post(
      "/api/v1/board/" <> card <> "/actions",
      "",
      support.fresh("press"),
      [
        #("action", json.string(action)),
        #("revision", json.int(board.card(owner, card).claim_no)),
        ..fields
      ],
    )
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, _) = support.send(owner.context, request)
  Nil
}

fn fail(context: Context, turn: Turn) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "fail", [
      #("code", json.string("engine_failed")),
    ])
  Nil
}

fn limit(owner: Owner, card: String) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(owner.context.database, fn(stop) { stop })
    autonomy_ceiling.set(
      tx,
      board: "person/" <> owner.id,
      task: Some(card),
      level: ReversibleOnly,
    )
  }
  Nil
}

/// What the lead reads after it controls the part.
fn control(context: Context, part: Part, action: String) -> String {
  let key = support.fresh("control")
  let arguments =
    json.object([
      #("handle", json.string(part.card)),
      #("attempt", json.string(part.turn.id)),
      #("action", json.string(action)),
    ])
  support.call(context, part.lead, part.lead.token, "send", key, [
    #("call_id", json.string(key)),
    #("tool", json.string("control_executor")),
    #("arguments", json.string(json.to_string(arguments))),
  ])
  |> send_support.content
}

fn passes(context: Context) -> Nil {
  use _ <- list.each([1, 2, 3])
  personal.dispatch(context)
  settle.pass(context)
  split_parts.pass(context)
}

fn stop_lead(owner: Owner, lead: Turn) -> Nil {
  let assert Ok(pog.Returned(_, [session])) =
    pog.query("select session_id from sessions.turn where turn_id = $1")
    |> pog.parameter(pog.text(lead.id))
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(owner.context.database)
  let assert Ok(_) =
    sessions.stop_turn(owner.context.turns, session, turn_id: lead.id)
  let assert Ok(_) = sessions.confirm_stop(owner.context.turns, lead.id, 1)
  Nil
}

fn block_code(owner: Owner, card: String) -> String {
  board.history(owner, card)
  |> json.parse(decode.at(["task", "block", "code"], decode.string))
  |> fn(found) {
    let assert Ok(code) = found
    code
  }
}

pub fn an_unblocked_part_runs_again_as_its_agent_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let agent = support.fresh("a")
  let tools = "tools: [sandbox]\n"
  agent_support.publish(context.database, "company", agent, 1, tools, "Help.")
  let part = part(owner, "company/" <> agent)
  fail(context, part.turn)
  passes(context)
  assert board.card(owner, part.card).status == tasks.Blocked
  press(owner, part.card, "unblock", [])
  passes(context)
  let #(again, claim) = turns.take(context, part.title)
  assert json.parse(claim, decode.at(["agent", "name"], decode.string))
    == Ok(agent)
  assert !list.contains(turns.tools(claim), "schedule")
  turns.finish(context, again, "The result")
  passes(context)
  assert board.card(owner, part.card).status == tasks.Done
  stop_lead(owner, part.lead)
}

/// As often as any other card.
pub fn a_failed_run_of_the_owner_is_tried_again_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let part = part(owner, "")
  fail(context, part.turn)
  passes(context)
  press(owner, part.card, "unblock", [])
  passes(context)
  list.each([1, 2, 3], fn(_) {
    assert board.card(owner, part.card).status == tasks.Running
    fail(context, turns.take(context, part.title).0)
    passes(context)
  })
  assert board.card(owner, part.card).status == tasks.Blocked
  stop_lead(owner, part.lead)
}

pub fn a_result_that_the_owner_returned_is_worked_on_again_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let part = part(owner, "")
  limit(owner, part.card)
  turns.finish(context, part.turn, "First result")
  passes(context)
  assert board.card(owner, part.card).status == tasks.Review
  press(owner, part.card, "send_back", [#("note", json.string("Add sources"))])
  passes(context)
  let #(again, claim) = turns.take(context, part.title)
  assert string.contains(support.text_of(claim, "question"), "Add sources")
  turns.finish(context, again, "Second result")
  passes(context)
  assert board.card(owner, part.card).status == tasks.Review
  stop_lead(owner, part.lead)
}

pub fn a_part_that_ran_out_of_time_waits_for_its_owner_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let part = part(owner, "")
  let assert Ok(_) =
    pog.query(
      "update delegation.split set deadline = clock_timestamp() - interval '1 second' where lead_turn_id = $1",
    )
    |> pog.parameter(pog.text(part.lead.id))
    |> pog.execute(context.database)
  split_parts.pass(context)
  let assert Ok(_) = sessions.confirm_stop(context.turns, part.turn.id, 1)
  passes(context)
  assert board.card(owner, part.card).status == tasks.Blocked
  assert block_code(owner, part.card) == "part_stopped"
  press(owner, part.card, "unblock", [])
  passes(context)
  let #(again, _) = turns.take(context, part.title)
  turns.finish(context, again, "The result")
  passes(context)
  assert board.card(owner, part.card).status == tasks.Done
  stop_lead(owner, part.lead)
}

/// Its turn never ran: the hub gives it up at its claim.
pub fn a_part_that_no_engine_took_in_time_says_so_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let #(_, lead) = board.chat(owner)
  let title = support.fresh("Part")
  let work = turns.part(title, "")
  let #(card, _) = turns.background(context, lead, "split", work)
  stop_lead(owner, lead)
  assert !turns.claimable(context, title)
  passes(context)
  assert board.card(owner, card).status == tasks.Blocked
  assert block_code(owner, card) == "part_stopped"
}

/// The lead stops a part and goes on with it, unless its owner did so first. It
/// may read of the stop, which closes the call, before the board sees it.
pub fn a_part_that_its_lead_stopped_waits_for_either_of_them_test() -> Nil {
  use owner <- with_owner
  use #(answered, polled) <- list.each([
    #(False, False),
    #(False, True),
    #(True, False),
    #(True, True),
  ])
  let context = owner.context
  let part = part(owner, "")
  assert string.contains(control(context, part, "stop"), "stopping")
  let assert Ok(_) = sessions.confirm_stop(context.turns, part.turn.id, 1)
  case polled {
    True -> {
      assert inbox.pending(context, part.lead) != []
    }
    False -> Nil
  }
  passes(context)
  assert board.card(owner, part.card).status == tasks.Blocked
  assert block_code(owner, part.card) == "run_stopped"
  case answered {
    False -> Nil
    True -> {
      press(owner, part.card, "unblock", [])
      passes(context)
    }
  }
  assert string.contains(control(context, part, "resume"), "\"resumed\"")
    == !answered
  let #(next, _) = turns.take(context, part.title)
  turns.finish(context, next, "The result")
  passes(context)
  let card = board.card(owner, part.card)
  assert #(card.status, card.claim_no) == #(tasks.Done, 2)
  stop_lead(owner, part.lead)
}

/// Without its agent the part does not run, and is not tried again and again.
pub fn a_part_whose_agent_is_gone_stays_blocked_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let agent = support.fresh("a")
  let tools = "tools: [sandbox]\n"
  agent_support.publish(context.database, "company", agent, 1, tools, "Help.")
  let part = part(owner, "company/" <> agent)
  fail(context, part.turn)
  passes(context)
  let assert Ok(_) =
    agent_fence.record_retirement(
      context.database,
      "company",
      agent,
      1,
      retired: True,
      actor: "other",
    )
  press(owner, part.card, "unblock", [])
  passes(context)
  let card = board.card(owner, part.card)
  assert #(card.status, card.claim_no) == #(tasks.Blocked, 2)
  assert block_code(owner, part.card) == "agent_gone"
  assert !turns.claimable(context, part.title)
  stop_lead(owner, part.lead)
}

/// Also when a pass has settled the card and closed the call, and under a limit
/// while the result waits for a person.
pub fn a_lead_goes_on_with_a_finished_part_test() -> Nil {
  use owner <- with_owner
  use #(limited, settled) <- list.each([
    #(False, False),
    #(False, True),
    #(True, False),
    #(True, True),
  ])
  let context = owner.context
  let part = part(owner, "")
  let ended = case limited {
    True -> tasks.Review
    False -> tasks.Done
  }
  case limited {
    True -> limit(owner, part.card)
    False -> Nil
  }
  turns.finish(context, part.turn, "First result")
  case settled {
    True -> {
      passes(context)
      assert board.card(owner, part.card).status == ended
    }
    False -> Nil
  }
  let text = control(context, part, "resume")
  assert string.contains(text, "\"resumed\"") as text
  let card = board.card(owner, part.card)
  assert #(card.status, card.claim_no) == #(tasks.Running, 2)
  let #(next, _) = turns.take(context, part.title)
  turns.finish(context, next, "Second result")
  passes(context)
  let card = board.card(owner, part.card)
  assert #(card.status, card.claim_no) == #(ended, 2)
  let history = board.history(owner, part.card)
  assert string.contains(history, "First result")
  assert string.contains(history, "Second result")
  stop_lead(owner, part.lead)
}

/// What the person decided stays, and the lead reads that they did.
pub fn a_lead_leaves_a_result_that_its_person_answered_test() -> Nil {
  use owner <- with_owner
  use #(answer, status) <- list.each([
    #("accept", tasks.Done),
    #("send_back", tasks.Ready),
  ])
  let context = owner.context
  let part = part(owner, "")
  limit(owner, part.card)
  turns.finish(context, part.turn, "First result")
  passes(context)
  press(owner, part.card, answer, [#("note", json.string("Shorter"))])
  let text = control(context, part, "resume")
  assert string.contains(text, "the person has already answered") as text
  let card = board.card(owner, part.card)
  assert #(card.status, card.claim_no) == #(status, 1)
  stop_lead(owner, part.lead)
  case answer {
    "send_back" -> press(owner, part.card, "cancel", [])
    _ -> Nil
  }
}

/// The hub was gone between the claim of the card and its message.
pub fn only_the_split_sends_the_first_message_of_a_part_test() -> Nil {
  use owner <- with_owner
  let context = owner.context
  let #(_, lead) = board.chat(owner)
  let title = support.fresh("Part")
  let crash =
    Context(..context, accept_with_choice: fn(_, _, _, _, _) {
      Error(sessions.TryAgain)
    })
  let #(id, _) = turns.background(crash, lead, "split", turns.part(title, ""))
  let card = board.card(owner, id)
  assert #(card.status, card.claim_no) == #(tasks.Running, 1)
  personal.dispatch(context)
  assert !turns.claimable(context, title)
  split_parts.pass(context)
  let #(turn, _) = turns.take(context, title)
  turns.finish(context, turn, "The result")
  passes(context)
  let card = board.card(owner, id)
  assert #(card.status, card.claim_no) == #(tasks.Done, 1)
  stop_lead(owner, lead)
}
