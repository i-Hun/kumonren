import agent_fence
import delegation
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/agent_support
import hub/automation_quarantine_test as quarantine
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/history_wire
import hub/paying_session
import hub/send_support
import hub/split_guard
import hub/split_parts
import hub/split_task_test
import hub/steering_postgres_test as inbox
import hub/support.{type Turn}
import hub/team_board_support as board
import sessions
import usage

fn submit(
  context: Context,
  lead: Turn,
  parts: List(delegation.Work),
) -> String {
  let arguments =
    string.replace(
      split.arguments(parts, 60),
      "\"parts\":",
      "\"background\":true,\"parts\":",
    )
  split.call(context, lead, arguments) |> send_support.content
}

fn command(
  context: Context,
  lead: Turn,
  handle: String,
  attempt: String,
  key: String,
  action: String,
  text: String,
) -> #(Int, String) {
  let args =
    json.object([
      #("handle", json.string(handle)),
      #("attempt", json.string(attempt)),
      #("action", json.string(action)),
      #("text", json.string(text)),
    ])
  support.call(context, lead, lead.token, "send", key, [
    #("call_id", json.string(key)),
    #("tool", json.string("control_executor")),
    #("arguments", json.string(json.to_string(args))),
  ])
}

pub fn steering_targets_one_live_attempt_once_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let lead = split.lead(world)
  assert list.contains(split.tools(lead.claim), "control_executor")
  let assert [first, second] as parts = split.two()
  let receipt = submit(context, lead.turn, parts)
  let #(a, claim) = split.take(context, first.title)
  let #(b, _) = split.take(context, second.title)
  assert !list.contains(split.tools(claim), "control_executor")
  assert string.contains(receipt, a.id)
  let handle = delegation.task_id(lead.turn.id, "split", 0)
  let steer = command(context, lead.turn, handle, a.id, "guide", "steer", _)
  let assert #(200, _) as response = steer("Check the appendix")
  assert steer("Check the appendix") == response
  assert string.contains(
    send_support.content(steer("Change")),
    "other arguments",
  )
  let assert [#(_, text)] = inbox.pending(context, a)
  assert string.contains(text, "Check the appendix")
  assert inbox.pending(context, b) == []
  let assert Ok(Some(group)) =
    delegation.find(world.database, lead.turn.id, "split")
  assert !group.closed
  stopped(context, lead.turn, a, handle)
  let resumed =
    command(context, lead.turn, handle, a.id, "resume", "resume", "")
  let next = support.text_of(send_support.content(resumed), "attempt")
  let #(again, _) = split.take(context, first.title)
  assert again.id == next
  assert inbox.pending(context, b) == []
  split.finish(context, b, "Sibling answer")
  split.finish(context, again, "New answer")
  let updates = inbox.pending(context, lead.turn)
  assert list.any(updates, fn(row) { string.contains(row.1, "Sibling answer") })
  assert list.any(updates, fn(row) { string.contains(row.1, "New answer") })
}

fn stopped(context: Context, lead: Turn, worker: Turn, handle: String) -> Nil {
  let stop = command(context, lead, handle, worker.id, "stop", "stop", "")
  assert string.contains(send_support.content(stop), "stopping")
  assert sessions.complete_turn(context.turns, worker.id, 1, "late", "")
    == Error(sessions.TurnStopped)
  let assert Ok(_) = sessions.confirm_stop(context.turns, worker.id, 1)
  assert command(context, lead, handle, worker.id, "stop", "stop", "") == stop
  split_parts.pass(context)
}

fn record(
  context: Context,
  worker: Turn,
  events: List(history.Recorded),
) -> Nil {
  let assert #(200, _) =
    support.call(context, worker, worker.token, "events", "events", [
      #("events", history_wire.journal(events)),
    ])
  Nil
}

pub fn stop_then_explicit_restart_preserves_context_and_fences_the_old_turn_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world)
  let context = world.context
  let part = split.part(support.fresh("Research"), "")
  let _ = submit(context, lead.turn, [part])
  let handle = delegation.task_id(lead.turn.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  let call = history.ToolCall("one", "send", "{}")
  record(context, worker, [
    history.Recorded(1, history.Said(history.User(part.instructions))),
    history.Recorded(
      2,
      history.Said(history.ModelReply("Halfway", "secret reasoning", [call])),
    ),
    history.Recorded(3, history.CallStarted(call.id)),
  ])
  let report =
    json.object([
      #("call_id", json.string(call.id)),
      #("outcome", json.string("returned")),
    ])
  let assert #(200, _) =
    support.call(context, worker, worker.token, "events", "receipt", [
      #(
        "events",
        history_wire.messages([history.ToolResult(call.id, "Receipt 123", None)]),
      ),
      #(
        "replay",
        json.object([
          #("kind", json.string("reports")),
          #("reports", json.preprocessed_array([report])),
        ]),
      ),
    ])
  let control = fn(key, action, text) {
    command(context, lead.turn, handle, worker.id, key, action, text)
  }
  let partial = control("read", "inspect", "") |> send_support.content
  assert string.contains(partial, "Halfway")
  assert string.contains(partial, "1 returned")
  assert !string.contains(partial, "secret reasoning")
  stopped(context, lead.turn, worker, handle)
  let assert Ok(Some(group)) =
    delegation.find(world.database, lead.turn.id, "split")
  assert group.closed
  let assert [stored] = group.parts
  assert !split.claimable(context, part.title)
  let _ = board.status(world, handle)
  let resume = fn() {
    control("resume", "resume", "Check dates") |> send_support.content
  }
  let receipt = resume()
  let next = support.text_of(receipt, "attempt")
  assert next != worker.id
  assert resume() == receipt
  assert string.contains(
    send_support.content(control("late", "steer", "Wrong turn")),
    "stale",
  )
  let #(again, claim) = split.take(context, "Check dates")
  assert again.id == next
  assert string.contains(claim, part.instructions)
  assert string.contains(claim, "Halfway")
  assert string.contains(claim, "1 returned")
  assert !string.contains(claim, "secret reasoning")
  let assert Ok([_, second]) =
    sessions.read_session(context.turns, stored.session_id)
  assert second.turn == Some(sessions.Turn(next, sessions.Running))
  assert inbox.pending(context, again) == []
  assert support.call(context, worker, worker.token, "renew", "renew", []).0
    == 409
  split.finish(context, again, "Dates verified")
  split_parts.pass(context)
  split_parts.pass(context)
  let notices = inbox.pending(context, lead.turn) |> list.map(fn(row) { row.1 })
  assert list.length(list.filter(notices, string.contains(_, "Dates verified")))
    == 1
  assert list.any(notices, string.contains(_, worker.id))
  assert list.any(notices, string.contains(_, next))
  assert board.status(world, handle) == "done"
  assert sessions.release_claim(world.database, lead.turn.id, 1) == Ok(Nil)
  let #(reclaimed, _) = split.take(context, lead.title)
  assert reclaimed.id == lead.turn.id
  let id = worker.id
  let retry = command(context, reclaimed, handle, id, "resume", "resume", _)
  assert send_support.content(retry("Check dates")) == receipt
  assert !split.claimable(context, part.title)
}

pub fn an_unanswered_dispatch_cannot_be_continued_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world).turn
  let context = world.context
  let part = split.part(support.fresh("Uncertain"), "")
  let _ = submit(context, lead, [part])
  let handle = delegation.task_id(lead.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  let call = history.ToolCall("one", "send", "{}")
  record(context, worker, [
    history.Recorded(1, history.Said(history.User(part.instructions))),
    history.Recorded(2, history.Said(history.ModelReply("", "", [call]))),
    history.Recorded(3, history.CallStarted(call.id)),
  ])
  stopped(context, lead, worker, handle)
  let result = command(context, lead, handle, worker.id, "again", "resume", "")
  assert string.contains(send_support.content(result), "uncertain")
  assert !split.claimable(context, part.title)
}

pub fn a_previous_attempt_still_spends_the_shared_budget_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world).turn
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context =
    Context(..world.context, provider: Some(provider), turn_request_limit: 2)
  let part = split.part(support.fresh("Paid"), "")
  let _ = submit(context, lead, [part])
  let handle = delegation.task_id(lead.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  let body = support.model_body(support.model)
  let assert #(200, _) =
    support.call(context, worker, worker.token, "model-calls", "model-1", body)
  stopped(context, lead, worker, handle)
  let reply = command(context, lead, handle, worker.id, "again", "resume", "")
  assert string.contains(send_support.content(reply), "budget")
  assert !split.claimable(context, part.title)
  let context = Context(..context, turn_request_limit: 3)
  let receipt = command(context, lead, handle, worker.id, "more", "resume", "")
  let next = support.text_of(send_support.content(receipt), "attempt")
  let #(again, _) = split.take(context, part.title)
  assert again.id == next
  let assert #(200, _) =
    support.call(context, again, again.token, "model-calls", "model-1", body)
  let assert Ok(#(_, 2)) = usage.turn_used(world.database, lead.id, "")
  assert usage.turn_used(world.database, next, "") == Ok(#(0, 0))
}

pub fn revoked_membership_denies_even_a_repeated_inspection_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead_of_bo(world).turn
  let context = world.context
  let part = split.part(support.fresh("Private"), "")
  let _ = submit(context, lead, [part])
  let handle = delegation.task_id(lead.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  let inspect = fn() {
    command(context, lead, handle, worker.id, "peek", "inspect", "")
  }
  let before = inspect()
  assert string.contains(send_support.content(before), worker.id)
  board.leave(world, world.bo.id)
  assert inspect() != before
  assert !string.contains(inspect().1, worker.id)
}

pub fn completion_and_stop_have_only_one_winner_test() -> Nil {
  use world <- split.with_board
  use other <- support.with_database
  let lead = split.lead(world).turn
  let context = world.context
  let part = split.part(support.fresh("Race"), "")
  let _ = submit(context, lead, [part])
  let handle = delegation.task_id(lead.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  let replies = process.new_subject()
  let _ =
    process.spawn(fn() {
      process.send(
        replies,
        sessions.complete_turn(
          sessions.postgres_turns(other),
          worker.id,
          1,
          "Completed",
          "private",
        ),
      )
    })
  let stop = command(context, lead, handle, worker.id, "race", "stop", "")
  let response = send_support.content(stop)
  let assert Ok(outcome) = process.receive(replies, 5000)
  case outcome == Ok(sessions.Completed) {
    True -> {
      assert string.contains(response, "not live")
      assert sessions.read_turn(world.database, worker.id)
        == Ok(sessions.Done("Completed", "private"))
    }
    False -> {
      assert outcome == Error(sessions.TurnStopped)
      assert string.contains(response, "stopping")
      assert sessions.read_turn(world.database, worker.id)
        == Ok(sessions.Stopping)
    }
  }
}

pub fn control_does_not_adopt_or_steer_a_persons_turn_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world).turn
  let context = world.context
  let assert [part, sibling] as parts = split.two()
  let _ = submit(context, lead, parts)
  let handle = delegation.task_id(lead.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  let #(other, _) = split.take(context, sibling.title)
  stopped(context, lead, worker, handle)
  let assert Ok(Some(session)) =
    delegation.executor(world.database, handle, lead.id)
  let assert Ok(sessions.Accepted(sequence)) =
    sessions.accept_message(
      sessions.postgres(world.database),
      session,
      "private",
      "Personal question",
      sessions.per_turn_sandbox,
    )
  let human = support.fresh("human")
  let assert Ok(sessions.Opened(_)) =
    sessions.open_turn(context.turns, human, session, sequence)
  assert split_guard.part_of(context, session, human) == Ok(None)
  assert paying_session.of(world.database, session) == Ok(session)
  split.finish(context, other, "Independent")
  let resume = command(context, lead, handle, worker.id, "busy", "resume", "")
  assert string.contains(send_support.content(resume), "busy")
  let stop = command(context, lead, handle, human, "wrong", "stop", "")
  assert string.contains(send_support.content(stop), "stale")
  let #(person, _) = split.take(context, "Personal question")
  assert person.id == human
  assert inbox.pending(context, person) == []
  split.finish(context, person, "Personal answer")
  assert command(context, lead, handle, worker.id, "busy", "resume", "")
    == resume
  let after = command(context, lead, handle, worker.id, "after", "resume", "")
  assert string.contains(send_support.content(after), "busy")
  assert !split.claimable(context, part.title)
}

pub fn a_closed_group_does_not_freeze_the_resume_deadline_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world)
  let context = world.context
  let part = split.part(support.fresh("Deadline"), "")
  split_task_test.store(world, lead, [part], 2, True, "split")
  let _ = submit(context, lead.turn, [part])
  let handle = delegation.task_id(lead.turn.id, "split", 0)
  let #(worker, _) = split.take(context, part.title)
  stopped(context, lead.turn, worker, handle)
  let send = fn(key, action) {
    command(context, lead.turn, handle, worker.id, key, action, "")
  }
  let receipt = send("stop", "stop")
  process.sleep(2100)
  assert send("stop", "stop") == receipt
  let expired = send("expired", "resume")
  assert string.contains(send_support.content(expired), "deadline")
  assert !split.claimable(context, part.title)
  assert sessions.release_claim(world.database, lead.turn.id, 1) == Ok(Nil)
  assert send("stop", "stop").0 == 409
}

pub fn a_quarantined_agent_cannot_be_resumed_test() -> Nil {
  use world <- split.with_board
  let name = quarantine.publish(world)
  let lead = split.lead(world).turn
  let part = split.part(support.fresh("Specialist"), "company/" <> name)
  let _ = submit(world.context, lead, [part])
  let handle = delegation.task_id(lead.id, "split", 0)
  let #(worker, _) = split.take(world.context, part.title)
  stopped(world.context, lead, worker, handle)
  quarantine.change(world, name, True)
  let result =
    command(world.context, lead, handle, worker.id, "denied", "resume", "")
  assert result.0 != 200
  assert !split.claimable(world.context, part.title)
}

/// A new attempt is a new start.
pub fn a_stopped_part_of_a_retired_agent_is_not_resumed_test() -> Nil {
  use world <- split.with_board
  let name = support.fresh("helper")
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, name, 1, "", "Help.")
  let lead = split.lead(world)
  let part = split.part(support.fresh("Part"), scope <> "/" <> name)
  let _ = submit(world.context, lead.turn, [part])
  let handle = delegation.task_id(lead.turn.id, "split", 0)
  let #(worker, _) = split.take(world.context, part.title)
  stopped(world.context, lead.turn, worker, handle)
  let assert Ok(_) =
    agent_fence.record_retirement(
      world.database,
      scope,
      name,
      1,
      retired: True,
      actor: world.admin,
    )
  let result =
    command(world.context, lead.turn, handle, worker.id, "again", "resume", "")
  assert string.contains(send_support.content(result), "retired")
  assert !split.claimable(world.context, part.title)
}
