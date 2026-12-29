//// A stuck personal card and the conversation that created it,
//// through the tool routes of the engine, on PostgreSQL.

import audit
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support as browser
import hub/delegation_support as turns
import hub/erase
import hub/question_support
import hub/send_support
import hub/stuck_support as board
import hub/support
import hub/team_board/personal
import hub/team_board/settle
import hub/team_board/stuck_state
import person_autonomy
import task_stuck
import tasks

fn offered(owner: board.Owner) -> #(Int, String) {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/autonomy/waiting")
  support.send(owner.context, request)
}

pub fn a_draft_obeys_the_mode_of_its_parent_cards_conversation_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("ancestor")
  let assert #(_, [parent]) = board.made(owner, [title])
  let #(run, _) = turns.take(owner.context, title)
  let assert #(200, _) =
    board.tool(owner, run, [
      #("action", "add"),
      #("title", "Idea"),
      #("assignee", "draft"),
    ])
  turns.finish(owner.context, run, "Done")
  board.allow(owner, person_autonomy.Idea)
  assert offered(owner) == #(200, "{\"cards\":1}")
  board.conversation_mode(owner, parent, person_autonomy.AskAboutAll)
  assert offered(owner) == #(200, "{\"cards\":0}")
}

pub fn a_review_is_offered_only_when_the_agent_can_accept_it_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("waiting-review")
  let assert #(_, [id]) = board.made(owner, [title])
  board.run_cards(owner, [title], "Reviewed")
  settle.pass(owner.context)
  assert board.card(owner, id).status == tasks.Review
  assert offered(owner) == #(200, "{\"cards\":0}")
  board.allow(owner, person_autonomy.Review)
  assert offered(owner) == #(200, "{\"cards\":1}")
}

pub fn a_person_who_is_asked_gets_the_message_of_today_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("asked")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  assert board.tool(owner, turn, [#("action", "start"), #("task", id)])
    == board.ask_the_person
  assert board.tool(owner, turn, [#("action", "drop"), #("task", id)])
    == board.ask_the_person
  assert board.card(owner, id).status == tasks.Blocked
  turns.finish(owner.context, turn, "Told")
}

pub fn cards_stuck_together_wake_the_conversation_once_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let marker = support.fresh("pair")
  let titles = [marker <> " one", marker <> " two"]
  let #(_, _) = board.made(owner, titles)
  board.run_cards(owner, titles, "Blocked: the source is empty")
  // Two hubs look at the same notices.
  let done = process.new_subject()
  let pass = fn() {
    settle.pass(owner.context)
    process.send(done, Nil)
  }
  process.spawn(pass)
  process.spawn(pass)
  let assert Ok(Nil) = process.receive(done, 30_000)
  let assert Ok(Nil) = process.receive(done, 30_000)
  // A restarted hub finds nothing more to send.
  settle.pass(owner.context)
  assert board.waiting(owner) == 0
  let #(turn, message) = board.woken(owner, marker)
  assert string.contains(message, marker <> " one")
  assert string.contains(message, marker <> " two")
  assert string.contains(message, "the source is empty")
  assert !string.contains(message, "Inform the owner")
  turns.finish(owner.context, turn, "Looked")
  settle.pass(owner.context)
  assert !turns.claimable(owner.context, marker)
}

pub fn the_woken_agent_corrects_and_restarts_and_a_repeat_goes_to_the_person_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("again")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "Blocked: wrong file")
  settle.pass(owner.context)
  let #(turn, _) = board.woken(owner, title)
  let assert #(200, _) =
    board.tool(owner, turn, [
      #("action", "edit"),
      #("task", id),
      #("title", title),
      #("body", "Read the other file"),
    ])
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "start"), #("task", id)])
  assert board.card(owner, id).status == tasks.Ready
  turns.finish(owner.context, turn, "Restarted")
  let shown = board.history(owner, id)
  assert string.contains(shown, "agent_decision")
  personal.dispatch(owner.context)
  // Case and punctuation do not make the reason a new one.
  board.run_cards(owner, [title], "Blocked: Wrong file.")
  settle.pass(owner.context)
  let #(second, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  assert string.contains(message, "correct")
  assert string.contains(message, "restart")
  assert board.tool(owner, second, [#("action", "start"), #("task", id)])
    == board.ask_the_person
  assert board.card(owner, id).status == tasks.Blocked
  assert offered(owner) == #(200, "{\"cards\":0}")
  turns.finish(owner.context, second, "Told")
}

pub fn a_question_of_a_card_is_answered_by_the_woken_agent_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Ask)
  let title = support.fresh("question")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  let #(working, _) = turns.take(owner.context, title)
  question_support.waits(owner.context, working, question_support.arguments)
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "Which month?")
  let assert #(200, _) =
    board.tool(owner, turn, [
      #("action", "answer"),
      #("task", id),
      #("body", "December"),
    ])
  turns.finish(owner.context, turn, "Answered")
  assert string.contains(board.history(owner, id), "agent_decision")
  let #(resumed, _) = turns.take(owner.context, title)
  assert resumed.id == working.id
  let heard =
    question_support.ask(
      owner.context,
      resumed,
      "c1",
      question_support.arguments,
    )
  assert string.contains(send_support.content(heard), "December")
  assert string.contains(send_support.content(heard), "not typed by the person")
  turns.finish(owner.context, resumed, "Finished")
}

pub fn the_mode_of_the_creating_conversation_holds_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("careful")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.conversation_mode(owner, id, person_autonomy.AskAboutAll)
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  turns.finish(owner.context, turn, "Told")
}

pub fn only_the_creating_conversation_acts_on_a_stuck_card_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("mine")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  let #(turn, _) = board.woken(owner, title)
  turns.finish(owner.context, turn, "Looked")
  let #(_, other) = board.chat(owner)
  assert board.tool(owner, other, [#("action", "start"), #("task", id)]).0
    == 409
  assert board.card(owner, id).status == tasks.Blocked
  turns.finish(owner.context, other, "Done")
}

pub fn dropping_and_another_model_need_their_own_aspect_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("drop")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  let #(turn, _) = board.woken(owner, title)
  let model = [
    #("action", "add"),
    #("title", title <> " other"),
    #("body", "With another model"),
    #("assignee", "agent"),
    #("model", "gpt-test"),
  ]
  assert board.tool(owner, turn, model) == board.ask_the_person
  assert board.tool(owner, turn, [#("action", "model"), #("task", id)]).0 == 422
  assert board.card(owner, id).status == tasks.Blocked
  assert board.tool(owner, turn, [#("action", "drop"), #("task", id)])
    == board.ask_the_person
  board.allow(owner, person_autonomy.Drop)
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "drop"), #("task", id)])
  assert board.card(owner, id).status == tasks.Cancelled
  assert string.contains(board.history(owner, id), "agent_decision")
  turns.finish(owner.context, turn, "Dropped")
}

pub fn the_woken_agent_splits_a_stuck_card_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("split")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "Blocked: too large")
  settle.pass(owner.context)
  let #(turn, _) = board.woken(owner, title)
  let part = board.add(owner, turn, title <> " part")
  let assert #(200, _) =
    support.call(owner.context, turn, turn.token, "tasks", "link", [
      #("action", json.string("link")),
      #("task", json.string(id)),
      #("waits_for", json.array([part], json.string)),
    ])
  assert board.card(owner, id).status == tasks.Todo
  assert board.card(owner, id).parents == [part]
  turns.finish(owner.context, turn, "Split")
}

pub fn a_card_of_a_deleted_conversation_stays_for_the_person_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("deleted")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  let session = board.session_of(owner, id)
  let assert Ok(_) =
    erase.conversation(
      owner.context.database,
      owner.context.turns,
      session,
      by: audit.Installation,
    )
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  assert board.card(owner, id).status == tasks.Blocked
  assert board.waiting(owner) == 0
  assert !turns.claimable(owner.context, title)
}

pub fn a_run_that_the_person_stopped_goes_to_the_person_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("stopped")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  let request =
    support.post("/api/v1/board/" <> id <> "/actions", "", support.fresh("k"), [
      #("action", json.string("stop")),
      #("revision", json.int(1)),
    ])
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, _) = support.send(owner.context, request)
  support.drain(owner.context)
  settle.pass(owner.context)
  settle.pass(owner.context)
  assert board.card(owner, id).status == tasks.Blocked
  assert offered(owner) == #(200, "{\"cards\":0}")
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  turns.finish(owner.context, turn, "Told")
}

pub fn a_card_that_does_not_fit_the_message_follows_in_the_next_one_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let marker = support.fresh("long")
  let titles =
    list.map(["one", "two", "three", "four"], fn(n) { marker <> " " <> n })
  let #(_, _) = board.made(owner, titles)
  // A control character takes six in JSON, so four such cards do not fit one message.
  board.run_cards(owner, titles, "Blocked: " <> string.repeat("\u{1}", 2000))
  settle.pass(owner.context)
  let #(turn, first) = board.woken(owner, marker)
  let later = list.filter(titles, fn(t) { !string.contains(first, t) })
  assert later != []
  assert board.waiting(owner) == list.length(later)
  turns.finish(owner.context, turn, "Looked")
  settle.pass(owner.context)
  assert board.waiting(owner) == 0
  let #(second, message) = board.woken(owner, marker)
  assert list.all(later, string.contains(message, _))
  turns.finish(owner.context, second, "Looked")
}

/// The notice that the offer queues when a pass has just handed the card over.
fn queued_again(owner: board.Owner, id: String) -> Nil {
  let database = owner.context.database
  let assert Ok(True) = task_stuck.notify(database, id, 1, "blocked", "")
  settle.pass(owner.context)
  assert board.waiting(owner) == 0
}

pub fn an_event_that_is_queued_again_starts_no_second_turn_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Stuck)
  let title = support.fresh("twice")
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  let #(turn, _) = board.woken(owner, title)
  // While the card still waits for the agent.
  queued_again(owner, id)
  turns.finish(owner.context, turn, "Looked")
  settle.pass(owner.context)
  assert !turns.claimable(owner.context, title)
  // After the card has moved on.
  let assert Ok(_) =
    tasks.unblock(owner.context.tasks, "person/" <> owner.id, id, 1)
  queued_again(owner, id)
  assert !turns.claimable(owner.context, title)
}

pub fn reasons_in_a_script_without_case_stay_different_test() -> Nil {
  assert stuck_state.wording("没有权限") != stuck_state.wording("文件缺失")
  assert stuck_state.wording("No access!") == stuck_state.wording("no access")
}

pub fn a_notice_that_joins_the_turn_of_a_person_takes_no_right_away_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("joined")
  let #(_, turn) = board.chat(owner)
  let id = board.add(owner, turn, title)
  personal.dispatch(owner.context)
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  assert board.waiting(owner) == 0
  // Without the person this would need `drop`, which they did not give.
  // The unread notice keeps the turn open; the teardown closes it.
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "drop"), #("task", id)])
  Nil
}
