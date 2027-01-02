//// Exact consent in a browser chat applies only to one waiting card result.

import gleam/int
import gleam/json
import gleam/string
import hub/api_session_support as browser
import hub/delegation_support as turns
import hub/stuck_support.{type Owner} as board
import hub/support
import hub/team_board/settle
import person_autonomy
import task_acceptance
import tasks

fn review(owner: Owner, kept: Bool) -> #(String, String) {
  let title = support.fresh("exact-review")
  let #(conversation, ids) = board.made(owner, [title])
  let assert [id] = ids
  case kept {
    True -> {
      let assert Ok(Nil) =
        task_acceptance.require_person(
          owner.context.database,
          "person/" <> owner.id,
          id,
        )
      Nil
    }
    False -> Nil
  }
  board.run_cards(owner, [title], "An inert result")
  settle.pass(owner.context)
  assert board.card(owner, id).status == tasks.Review
  settle.pass(owner.context)
  let #(notice, _) = board.woken(owner, title)
  turns.finish(owner.context, notice, "Ready for the owner")
  #(conversation, id)
}

fn consent(owner: Owner, conversation: String, id: String) -> support.Turn {
  let revision = board.card(owner, id).claim_no
  let message = "accept card " <> id <> " revision " <> int.to_string(revision)
  board.say(owner, conversation, message)
}

pub fn the_person_accepts_the_exact_waiting_result_in_chat_test() -> Nil {
  use owner <- board.with_owner
  let #(conversation, id) = review(owner, False)
  let turn = consent(owner, conversation, id)
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "accept"), #("task", id)])
  assert board.card(owner, id).status == tasks.Done
  assert string.contains(board.history(owner, id), "agent_decision")
  turns.finish(owner.context, turn, "Accepted")
}

pub fn an_explicit_review_setting_keeps_the_result_for_the_person_test() -> Nil {
  use owner <- board.with_owner
  board.ask_about(owner, person_autonomy.Review)
  let #(conversation, id) = review(owner, False)
  let turn = consent(owner, conversation, id)
  assert board.tool(owner, turn, [#("action", "accept"), #("task", id)])
    == board.ask_the_person
  assert board.card(owner, id).status == tasks.Review
  turns.finish(owner.context, turn, "Waiting for the owner")
}

pub fn standing_permission_cannot_accept_a_result_kept_for_the_person_test() -> Nil {
  use owner <- board.with_owner
  let #(conversation, id) = review(owner, True)
  board.allow(owner, person_autonomy.Review)
  let turn = board.say(owner, conversation, "Check the result")
  assert board.tool(owner, turn, [#("action", "accept"), #("task", id)])
    == board.ask_the_person
  assert board.card(owner, id).status == tasks.Review
  turns.finish(owner.context, turn, "Waiting for the owner")
  let request =
    support.post(
      "/api/v1/board/" <> id <> "/actions",
      "",
      support.fresh("accept"),
      [
        #("action", json.string("accept")),
        #("revision", json.int(board.card(owner, id).claim_no)),
      ],
    )
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, _) = support.send(owner.context, request)
  assert board.card(owner, id).status == tasks.Done
}

pub fn the_chat_can_still_request_rework_of_a_person_kept_result_test() -> Nil {
  use owner <- board.with_owner
  let #(conversation, id) = review(owner, True)
  board.allow(owner, person_autonomy.Review)
  let turn = board.say(owner, conversation, "Ask for the totals")
  let assert #(200, _) =
    board.tool(owner, turn, [
      #("action", "send_back"),
      #("task", id),
      #("body", "Include the totals"),
    ])
  assert board.card(owner, id).status == tasks.Ready
  turns.finish(owner.context, turn, "Returned")
  assert tasks.cancel(owner.context.tasks, "person/" <> owner.id, id)
    == Ok(tasks.Applied)
  settle.pass(owner.context)
  let #(notice, _) = board.woken(owner, board.card(owner, id).title)
  turns.finish(owner.context, notice, "Cancelled")
}
