//// The start of a plan, cards added to it, results in review and rough ideas
//// follow the autonomy of the person, on PostgreSQL.

import gleam/http
import gleam/int
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/api_session_support as browser
import hub/delegation_support as turns
import hub/openapi.{Flag, Text} as doc
import hub/question_support
import hub/stuck_support.{type Owner} as board
import hub/support.{type Turn}
import hub/team_board/personal
import hub/team_board/settle
import person_autonomy
import storage
import task_assignments
import task_comments
import task_personal
import tasks

/// A project of two cards of the agent: its id, its parts and whether it waits.
fn planned(owner: Owner, turn: Turn, marker: String) -> #(String, Bool) {
  let item = fn(name) {
    json.object([
      #("title", json.string(marker <> " " <> name)),
      #("body", json.string("Goal of " <> name)),
      #("assignee", json.string("agent")),
    ])
  }
  let assert #(200, body) =
    support.call(
      owner.context,
      turn,
      turn.token,
      "tasks",
      support.fresh("plan"),
      [
        #("action", json.string("plan")),
        #("title", json.string(marker)),
        #("body", json.string("Goal of " <> marker)),
        #("cards", json.array(["one", "two"], item)),
      ],
    )
  let shown = doc.parse(body)
  let assert Text(project) = doc.at(shown, ["planned", "project"])
  let assert Flag(held) = doc.at(shown, ["planned", "held"])
  #(project, held)
}

fn extend(owner: Owner, turn: Turn, project: String, title: String) -> String {
  let assert #(200, added) =
    board.tool(owner, turn, [
      #("action", "add"),
      #("title", title),
      #("body", "Goal of " <> title),
      #("assignee", "agent"),
      #("project", project),
    ])
  let assert Text(id) = doc.at(doc.parse(added), ["task", "id"])
  id
}

fn listed(owner: Owner) -> String {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/board")
  let assert #(200, body) = support.send(owner.context, request)
  body
}

fn waits_for_start(owner: Owner, id: String) -> Bool {
  let plans = doc.at(doc.parse(listed(owner)), ["plans"])
  string.contains(string.inspect(plans), "\"" <> id <> "\"")
}

fn act(owner: Owner, project: String, action: String) -> Nil {
  let request =
    support.post("/api/v1/board/plans/" <> project, "", support.fresh("k"), [
      #("action", json.string(action)),
    ])
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, _) = support.send(owner.context, request)
  Nil
}

pub fn a_plan_waits_for_a_person_who_is_asked_test() -> Nil {
  use owner <- board.with_owner
  let #(_, turn) = board.chat(owner)
  let #(project, held) = planned(owner, turn, support.fresh("held"))
  assert held
  assert waits_for_start(owner, project)
  turns.finish(owner.context, turn, "Planned")
}

pub fn a_plan_starts_when_the_agent_decides_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Plan)
  let #(_, turn) = board.chat(owner)
  let #(project, held) = planned(owner, turn, support.fresh("runs"))
  assert !held
  assert !waits_for_start(owner, project)
  assert string.contains(board.history(owner, project), "agent_decision")
  turns.finish(owner.context, turn, "Planned")
}

pub fn ask_about_everything_holds_a_plan_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Plan)
  let #(conversation, ids) = board.made(owner, [support.fresh("first")])
  let assert [id] = ids
  board.conversation_mode(owner, id, person_autonomy.AskAboutAll)
  let turn = board.say(owner, conversation, support.fresh("more"))
  let #(_, held) = planned(owner, turn, support.fresh("careful"))
  assert held
  turns.finish(owner.context, turn, "Planned")
}

pub fn a_card_added_to_a_running_plan_runs_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Plan)
  let #(_, turn) = board.chat(owner)
  let marker = support.fresh("grows")
  let #(project, _) = planned(owner, turn, marker)
  let id = extend(owner, turn, project, marker <> " late")
  assert !waits_for_start(owner, id)
  assert board.card(owner, id).status == tasks.Ready
  assert string.contains(board.history(owner, id), "agent_decision")
  turns.finish(owner.context, turn, "Added")
}

pub fn a_card_added_to_a_running_plan_waits_for_a_person_who_is_asked_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Plan)
  board.ask_about(owner, person_autonomy.Grow)
  let #(_, turn) = board.chat(owner)
  let marker = support.fresh("waits")
  let #(project, _) = planned(owner, turn, marker)
  let id = extend(owner, turn, project, marker <> " late")
  assert waits_for_start(owner, id)
  turns.finish(owner.context, turn, "Added")
  act(owner, project, "start")
  assert !waits_for_start(owner, id)
}

pub fn a_discarded_addition_leaves_its_running_plan_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Plan)
  board.ask_about(owner, person_autonomy.Grow)
  let #(_, turn) = board.chat(owner)
  let marker = support.fresh("discard")
  let #(project, _) = planned(owner, turn, marker)
  let id = extend(owner, turn, project, marker <> " late")
  turns.finish(owner.context, turn, "Added")
  act(owner, project, "discard")
  assert board.card(owner, id).status == tasks.Cancelled
  assert !list.contains(board.card(owner, project).parents, id)
}

/// A card whose result waits for its acceptance.
fn reviewed(owner: Owner, title: String) -> String {
  let #(_, ids) = board.made(owner, [title])
  let assert [id] = ids
  board.run_cards(owner, [title], "The result")
  // The pass moves the card to review and tells its conversation.
  settle.pass(owner.context)
  assert board.card(owner, id).status == tasks.Review
  id
}

pub fn a_result_waits_for_a_person_who_is_asked_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("review")
  let id = reviewed(owner, title)
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  assert board.tool(owner, turn, [#("action", "accept"), #("task", id)])
    == board.ask_the_person
  assert board.card(owner, id).status == tasks.Review
  turns.finish(owner.context, turn, "Told")
}

pub fn the_woken_agent_accepts_a_result_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Review)
  let title = support.fresh("accept")
  let id = reviewed(owner, title)
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "The result")
  assert string.contains(message, "send_back")
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "accept"), #("task", id)])
  assert board.card(owner, id).status == tasks.Done
  assert string.contains(board.history(owner, id), "agent_decision")
  turns.finish(owner.context, turn, "Accepted")
}

pub fn rework_that_changes_nothing_goes_to_the_person_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Review)
  let title = support.fresh("rework")
  let id = reviewed(owner, title)
  settle.pass(owner.context)
  let #(turn, _) = board.woken(owner, title)
  let assert #(200, _) =
    board.tool(owner, turn, [
      #("action", "send_back"),
      #("task", id),
      #("body", "Add the totals"),
    ])
  assert board.card(owner, id).status == tasks.Ready
  turns.finish(owner.context, turn, "Returned")
  personal.dispatch(owner.context)
  board.run_cards(owner, [title], "The result.")
  settle.pass(owner.context)
  let #(second, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  assert board.tool(owner, second, [#("action", "accept"), #("task", id)])
    == board.ask_the_person
  turns.finish(owner.context, second, "Told")
}

fn idea(owner: Owner, title: String) -> String {
  let #(_, turn) = board.chat(owner)
  let assert #(200, added) =
    board.tool(owner, turn, [
      #("action", "add"),
      #("title", title),
      #("assignee", "draft"),
    ])
  let assert Text(id) = doc.at(doc.parse(added), ["task", "id"])
  turns.finish(owner.context, turn, "Noted")
  id
}

pub fn an_idea_waits_for_a_person_who_is_asked_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("idea")
  let id = idea(owner, title)
  settle.pass(owner.context)
  // The person hears of it once, and the agent may not start it.
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "Inform the owner")
  assert string.contains(message, "\"event\":\"idea\"")
  let refused = board.tool(owner, turn, [#("action", "start"), #("task", id)])
  assert refused.0 != 200
  turns.finish(owner.context, turn, "Told")
  settle.pass(owner.context)
  assert board.waiting(owner) == 0
  assert !turns.claimable(owner.context, title)
  assert board.card(owner, id).status == tasks.Ready
}

pub fn an_idea_that_was_dropped_is_no_news_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("idea")
  let #(_, turn) = board.chat(owner)
  let assert #(200, added) =
    board.tool(owner, turn, [
      #("action", "add"),
      #("title", title),
      #("assignee", "draft"),
    ])
  let assert Text(id) = doc.at(doc.parse(added), ["task", "id"])
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "drop"), #("task", id)])
  turns.finish(owner.context, turn, "Dropped")
  settle.pass(owner.context)
  assert board.waiting(owner) == 0
  assert !turns.claimable(owner.context, "\"event\":\"idea\"")
}

pub fn the_woken_agent_fills_in_an_idea_and_starts_it_test() -> Nil {
  use owner <- board.with_owner
  board.allow(owner, person_autonomy.Idea)
  let title = support.fresh("bright")
  let id = idea(owner, title)
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert string.contains(message, "idea")
  // Without the details there is nothing to start.
  assert board.tool(owner, turn, [#("action", "start"), #("task", id)]).0 == 422
  let assert #(200, _) =
    board.tool(owner, turn, [
      #("action", "edit"),
      #("task", id),
      #("title", title),
      #("body", "Count the orders of December"),
    ])
  let assert #(200, _) =
    board.tool(owner, turn, [#("action", "start"), #("task", id)])
  assert board.card(owner, id).assignee == option.Some("agent")
  assert string.contains(board.history(owner, id), "agent_decision")
  turns.finish(owner.context, turn, "Started")
}

fn offered(owner: Owner) -> #(Int, String) {
  let request = browser.ask(owner.browser, http.Get, "/api/v1/autonomy/waiting")
  support.send(owner.context, request)
}

fn hand_over(owner: Owner) -> #(Int, String) {
  let request =
    browser.ask(owner.browser, http.Post, "/api/v1/autonomy/waiting")
    |> browser.with_key(owner.browser.form_key)
  support.send(owner.context, request)
}

pub fn waiting_counts_every_eligible_draft_beyond_the_short_board_list_test() -> Nil {
  use owner <- board.with_owner
  let #(conversation, turn) = board.chat(owner)
  let assert Ok(session) =
    owner.context.conversations.find(owner.id, conversation)
  let personal_board = "person/" <> owner.id
  let prefix = support.fresh("waiting")
  let assert Ok(Nil) = {
    use tx <- storage.transaction(owner.context.database, tasks.failure)
    let store = tasks.postgres(tx)
    let create = fn(board, id, assignee, has_origin) {
      let assert Ok(_) =
        tasks.create(
          store,
          board,
          id,
          "Card",
          "",
          task_assignments.no_review,
          [],
          option.Some(assignee),
        )
      case has_origin {
        True -> {
          let assert Ok(Nil) =
            task_personal.origin(tx, board, id, session, turn.id)
          Nil
        }
        False -> Nil
      }
    }
    create(personal_board, prefix <> "-ready", "agent", True)
    create(personal_board, prefix <> "-no-origin", "draft", False)
    create("person/" <> prefix, prefix <> "-foreign", "draft", True)
    int.range(1, 102, Nil, fn(_, n) {
      create(personal_board, prefix <> "-" <> int.to_string(n), "draft", True)
    })
    Ok(Nil)
  }
  turns.finish(owner.context, turn, "Done")
  assert offered(owner) == #(200, "{\"cards\":0}")
  board.allow(owner, person_autonomy.Idea)
  assert offered(owner) == #(200, "{\"cards\":101}")
  assert hand_over(owner) == #(200, "{\"cards\":101}")
  assert hand_over(owner) == #(200, "{\"cards\":0}")
  board.conversation_mode(owner, prefix <> "-101", person_autonomy.AskAboutAll)
  assert offered(owner) == #(200, "{\"cards\":0}")
}

pub fn an_open_card_question_stops_being_offered_when_answered_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("waiting-question")
  let assert #(_, [task]) = board.made(owner, [title])
  let #(turn, _) = turns.take(owner.context, title)
  question_support.waits(owner.context, turn, question_support.arguments)
  assert offered(owner) == #(200, "{\"cards\":0}")
  board.allow(owner, person_autonomy.Ask)
  assert offered(owner) == #(200, "{\"cards\":1}")
  let assert Ok([question]) =
    task_comments.list(owner.context.database, "person/" <> owner.id, task)
  let path = "/api/v1/board/" <> task <> "/comments"
  let request =
    support.post(path, "", support.fresh("k"), [
      #("action", json.string("answer")),
      #("id", json.string(question.id)),
      #("text", json.string("December")),
    ])
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(200, _) = support.send(owner.context, request)
  assert offered(owner) == #(200, "{\"cards\":0}")
  let #(resumed, _) = turns.take(owner.context, title)
  turns.finish(owner.context, resumed, "Done")
}

pub fn waiting_cards_are_offered_and_handed_over_once_test() -> Nil {
  use owner <- board.with_owner
  let title = support.fresh("offer")
  let #(_, _) = board.made(owner, [title])
  board.run_cards(owner, [title], "Blocked: no data")
  settle.pass(owner.context)
  let #(told, _) = board.woken(owner, title)
  turns.finish(owner.context, told, "Told")
  assert offered(owner) == #(200, "{\"cards\":0}")
  board.allow(owner, person_autonomy.Stuck)
  // Turning it on hands nothing over by itself.
  settle.pass(owner.context)
  assert !turns.claimable(owner.context, title)
  assert offered(owner) == #(200, "{\"cards\":1}")
  assert hand_over(owner) == #(200, "{\"cards\":1}")
  settle.pass(owner.context)
  let #(turn, message) = board.woken(owner, title)
  assert !string.contains(message, "Inform the owner")
  turns.finish(owner.context, turn, "Looked")
  assert offered(owner) == #(200, "{\"cards\":0}")
  assert hand_over(owner) == #(200, "{\"cards\":0}")
}

pub fn a_held_plan_and_an_idea_are_handed_over_test() -> Nil {
  use owner <- board.with_owner
  let #(_, turn) = board.chat(owner)
  let #(project, _) = planned(owner, turn, support.fresh("parked"))
  turns.finish(owner.context, turn, "Planned")
  let title = support.fresh("later")
  let _ = idea(owner, title)
  settle.pass(owner.context)
  let #(told, _) = board.woken(owner, title)
  turns.finish(owner.context, told, "Told")
  board.allow(owner, person_autonomy.Plan)
  board.allow(owner, person_autonomy.Idea)
  // The project, its two cards and the idea.
  assert hand_over(owner) == #(200, "{\"cards\":4}")
  assert !waits_for_start(owner, project)
  settle.pass(owner.context)
  let #(woken, _) = board.woken(owner, title)
  turns.finish(owner.context, woken, "Looked")
}
