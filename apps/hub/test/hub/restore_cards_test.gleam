//// What a restore leaves of the cards of an old backup: the agent may have
//// finished them since, so none of them starts by itself.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/company_people
import hub/delegation_support as turns
import hub/operator.{Restored}
import hub/support
import hub/team_board/due
import hub/team_board/settle
import hub/team_board/stuck_state
import hub/team_board_support as board
import sessions
import task_personal
import tasks

pub fn a_restore_blocks_the_agent_cards_until_the_person_starts_them_test() -> Nil {
  use database <- support.with_database
  let hub = support.with_sandboxes(support.hub(database, None))
  let #(signed_in, user, owner) = browser.company(hub, "Owner")
  let assert Some(provider) = signed_in.company
  let context = company_people.hub_of(signed_in, provider)
  support.drain(context)
  let mine = "person/" <> owner
  let create = fn(title, assignee) {
    let request =
      support.post("/api/v1/board", "", support.fresh("key"), [
        #("title", json.string(title)),
        #("model", json.string(support.model)),
        #("assignee", json.string(assignee)),
      ])
      |> browser.with_cookie(user.cookie)
      |> browser.with_key(user.form_key)
    let assert #(200, body) = support.send(context, request)
    board.text(body, ["task", "id"])
  }
  let card = fn(id) {
    let assert Ok(found) = tasks.get(context.tasks, mine, id)
    found
  }

  // One that runs, one that was unblocked, one that never started, a draft.
  let running_title = support.fresh("running")
  let running = create(running_title, "agent")
  let again_title = support.fresh("again")
  let again = create(again_title, "agent")
  // A conversation that made it, which hears of its events.
  let assert Ok(Nil) =
    task_personal.origin(database, mine, again, "chat", "turn")
  due.pass(context)
  let _ = turns.take(context, running_title)
  let #(turn, _) = turns.take(context, again_title)
  let assert Ok(_) =
    sessions.fail_turn(context.turns, turn.id, 1, "model_no_answer")
  settle.pass(context)
  let assert Ok(_) = tasks.unblock(context.tasks, mine, again, 1)
  let ready = create(support.fresh("ready"), "agent")
  let draft = create(support.fresh("draft"), "draft")
  assert card(running).status == tasks.Running
  assert card(again).status == tasks.Ready
  assert card(ready).status == tasks.Ready
  let was = card(draft).status
  let assert Ok([_, ..]) = task_personal.pending(database)

  let assert Ok(report) = operator.run(database, Restored(None))
  assert string.contains(report, "cards: ")
  assert !string.contains(report, "cards: 0 blocked")
  // A message of an old event would wake a conversation that may act again.
  assert task_personal.pending(database) == Ok([])
  assert card(draft).status == was

  let held = [#(running, 1), #(again, 1), #(ready, 0)]
  list.each(held, fn(one) {
    let task = card(one.0)
    assert task.status == tasks.Blocked
    assert task.claim_no == one.1
    let assert Some(block) = task.block
    assert block.code == Some("restored")
    let assert Ok(Some(stuck)) = stuck_state.of(database, mine, task)
    assert stuck.kept_by_person
  })
  settle.pass(context)
  due.pass(context)
  list.each(held, fn(one) {
    assert card(one.0).status == tasks.Blocked
  })
  let assert #(204, _) = support.claim(context, support.fresh("claim"))

  // Only the person lets them go on.
  list.each(held, fn(one) {
    let assert Ok(tasks.Applied) =
      tasks.unblock(context.tasks, mine, one.0, one.1)
    assert card(one.0).status == tasks.Ready
  })
  support.drain(context)
}
