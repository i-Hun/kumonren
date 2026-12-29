//// A question and its answer on the task, through the router and PostgreSQL.

import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/delegation_support as turns
import hub/question_support
import hub/send_support
import hub/support
import hub/team_board_support.{type World} as board
import people
import questions
import sessions
import wisp/simulate

type Comment {
  Comment(
    id: String,
    author: String,
    kind: String,
    text: String,
    can_answer: Bool,
  )
}

fn comments(body: String) -> List(Comment) {
  let entry = {
    use id <- decode.field("id", decode.string)
    use author <- decode.field("author", decode.string)
    use kind <- decode.field("kind", decode.string)
    use text <- decode.field("text", decode.string)
    use can_answer <- decode.field("can_answer", decode.bool)
    decode.success(Comment(id:, author:, kind:, text:, can_answer:))
  }
  let assert Ok(found) =
    json.parse(body, decode.at(["comments"], decode.list(entry)))
  found
}

fn answer(
  world: World,
  task: String,
  id: String,
  text: String,
) -> #(Int, String) {
  board.post(
    world,
    board.board_path(world.team) <> "/" <> task <> "/comments",
    "answer",
    [
      #("action", json.string("answer")),
      #("id", json.string(id)),
      #("text", json.string(text)),
    ],
  )
}

pub fn the_held_call_posts_one_question_with_choices_and_default_test() -> Nil {
  use world <- board.with_world
  let turns.Lead(task:, title:, turn:, ..) = turns.lead(world)
  let args = question_support.arguments
  assert question_support.ask(world.context, turn, "c1", args)
    == send_support.waiting
  question_support.waits(world.context, turn, args)
  let assert [question] = comments(board.read(world, task))
  assert question.kind == "question"
  assert question.author == "agent"
  assert string.contains(question.text, "Which month?")
  assert string.contains(question.text, "December")
  assert string.contains(question.text, "Default: November")
  assert question.can_answer
  let words = "December. Yes, send it."
  assert answer(world, task, question.id, words)
    == #(200, "{\"replayed\":false}")
  assert answer(world, task, question.id, words)
    == #(200, "{\"replayed\":true}")
  assert answer(world, task, question.id, "November").0 == 409
  let assert [closed, posted] = comments(board.read(world, task))
  assert !closed.can_answer
  assert posted.kind == "answer"
  assert posted.author == people.local_user.id
  assert posted.text == words
  let #(resumed, _) = board.engine_takes(world, title)
  assert resumed.id == turn.id
  let heard = question_support.ask(world.context, resumed, "c1", args)
  assert string.contains(send_support.content(heard), words)
  assert string.contains(send_support.content(heard), "allows no action")
  turns.finish(world.context, resumed, "Finished")
}

pub fn membership_does_not_let_somebody_answer_another_members_question_test() -> Nil {
  use world <- board.with_world
  let turns.Lead(task:, turn:, ..) = turns.lead_of_bo(world)
  question_support.waits(world.context, turn, question_support.arguments)
  let shown = board.read(world, task)
  let assert [question] = comments(shown)
  assert !question.can_answer
  assert answer(world, task, question.id, "December")
    == #(404, "{\"error\":\"unknown_question\"}")
  let session = board.text(shown, ["run", "conversation"])
  assert board.turns(world, world.bo.id, session)
    == [sessions.Turn(turn.id, sessions.Waiting)]
  let assert Ok(Some(pending)) = questions.open(world.database, turn.id)
  assert pending.text == "Which month?"
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  Nil
}

pub fn a_private_answer_does_not_become_a_comment_even_on_an_exact_retry_test() -> Nil {
  use world <- board.with_world
  let turns.Lead(task:, title:, turn:, ..) = turns.lead(world)
  question_support.waits(world.context, turn, question_support.arguments)
  let shown = board.read(world, task)
  let assert [question] = comments(shown)
  let assert Ok(Some(open)) = questions.open(world.database, turn.id)
  let unrelated = board.added(world, "Unrelated", "agent")
  assert answer(world, unrelated, question.id, "December").0 == 404
  assert answer(world, task, open.id, "December").0 == 404
  assert answer(world, task, question.id, "   ").0 == 422
  let session = board.text(shown, ["run", "conversation"])
  assert board.turns(world, people.local_user.id, session)
    == [sessions.Turn(turn.id, sessions.Waiting)]
  let path =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> session
    <> "/turns/"
    <> turn.id
    <> "/questions/"
    <> open.id
  let secret = "Private answer"
  let assert #(200, _) =
    board.post(world, path, "answer", [#("answer", json.string(secret))])
  let closed = #(409, "{\"error\":\"question_closed\"}")
  assert answer(world, task, question.id, secret) == closed
  assert answer(world, task, question.id, "other") == closed
  let after = board.read(world, task)
  let assert [only] = comments(after)
  assert !only.can_answer
  assert !string.contains(after, secret)
  let #(resumed, _) = board.engine_takes(world, title)
  assert resumed.id == turn.id
  turns.finish(world.context, resumed, "Done")
}

pub fn a_later_turn_in_the_same_conversation_asks_in_private_test() -> Nil {
  use world <- board.with_world
  let turns.Lead(task:, turn:, ..) = turns.lead(world)
  let session = board.text(board.read(world, task), ["run", "conversation"])
  turns.finish(world.context, turn, "Finished")
  board.say(world, session, "A separate request")
  let #(later, _) = board.engine_takes(world, "A separate request")
  assert later.id != turn.id
  question_support.waits(world.context, later, question_support.arguments)
  let assert Ok(Some(open)) = questions.open(world.database, later.id)
  assert !string.contains(board.read(world, task), open.text)
  assert answer(world, task, open.id, "December").0 == 404
  assert list.contains(
    board.turns(world, people.local_user.id, session),
    sessions.Turn(later.id, sessions.Waiting),
  )
}

pub fn a_personal_task_never_inherits_an_earlier_private_question_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let #(session, turn) = send_support.claimed(context)
  let args = question_support.arguments
  let ask = fn(call) { question_support.ask(context, turn, call, args) }
  assert ask("private") == send_support.waiting
  let assert Ok(Some(private)) = questions.open(db, turn.id)
  let assert #(200, created) =
    support.call(context, turn, turn.token, "tasks", "add", [
      #("action", json.string("add")),
      #("title", json.string("Private task")),
    ])
  let task = board.text(created, ["task", "id"])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "tasks", "start", [
      #("action", json.string("start")),
      #("task", json.string(task)),
    ])
  let path = "/api/v1/board/" <> task <> "/comments"
  let read = fn() {
    let request =
      simulate.request(http.Get, path)
      |> simulate.header("authorization", "Bearer " <> support.access_token)
    let assert #(200, body) = support.send(context, request)
    comments(body)
  }
  assert ask("private") == send_support.waiting
  assert read() == []
  let assert #(200, _) =
    question_support.answer(
      context,
      session,
      turn.id,
      private.id,
      "Nothing to share",
    )
  question_support.waits(context, turn, args)
  let assert [question] = read()
  assert question.can_answer
  let request =
    support.post(path, support.access_token, "answer", [
      #("action", json.string("answer")),
      #("id", json.string(question.id)),
      #("text", json.string("December")),
    ])
  assert support.send(context, request) == #(200, "{\"replayed\":false}")
  let resumed = send_support.resume(context, session)
  assert resumed.id == turn.id
  let heard = question_support.ask(context, resumed, "c1", args)
  assert string.contains(
    send_support.content(heard),
    "The person answered: December",
  )
  let assert [_, posted] = read()
  assert posted.kind == "answer"
  assert posted.text == "December"
  turns.finish(context, resumed, "Finished")
}
