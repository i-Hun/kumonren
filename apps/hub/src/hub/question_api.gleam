//// A question of the agent to its person: the call of the engine,
//// the card of the waiting turn and the answer. The answer is a text for the
//// model. It permits nothing, so nothing here knows of approvals.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/gateway
import hub/held_call.{type Call}
import hub/person_calls
import hub/reply
import hub/send_reply
import hub/task_answer
import hub/team_board/shared
import person_autonomy
import pog
import questions
import sessions
import storage
import task_comments
import task_threads
import tasks
import wisp.{type Request, type Response}

pub const tool = "ask"

/// Opens the only result of `ask` that holds what the person typed.
pub const answered_prefix = "The person answered: "

const shape_text =
  "not asked: the arguments must be {\"question\": string, \"options\": [string], \"default\": string, \"wait_minutes\": integer}"

const hidden_text =
  "not asked: the text holds invisible or direction-changing characters"

const reused_text =
  "not asked: this call asked something else before. Make a new call"

/// Asks once, however often the engine repeats the call, and answers with what
/// became of the question.
pub fn ask(context: Context, call: Call) -> Response {
  case json.parse(call.arguments, draft_decoder()) {
    Error(_) -> send_reply.done(shape_text)
    Ok(draft) -> {
      let shown = string.concat([draft.text, ..draft.options])
      use <- bool.lazy_guard(gateway.hides(shown), fn() {
        send_reply.done(hidden_text)
      })
      use <- unless_the_agents(context, call, draft)
      let stored = {
        use tx <- storage.transaction(context.database, failed)
        let grant = call.grant
        use _ <- result.try(
          sessions.lock_claim(
            tx,
            grant.session_id,
            grant.turn_id,
            grant.claim_number,
          )
          |> result.map_error(reply.refuse),
        )
        use #(question, outcome) <- result.try(
          questions.ask_in(tx, turn_id: grant.turn_id, call_id: call.id, draft:)
          |> result.map_error(not_asked),
        )
        use <- bool.guard(outcome == questions.Repeated, Ok(question))
        publish(tx, grant.session_id, question)
        |> result.map_error(task_answer.refused)
        |> result.replace(question)
      }
      case stored {
        Ok(question) -> heard(question)
        Error(response) -> response
      }
    }
  }
}

/// A question about the task of a conversation is the agent's when its person
/// lets it. A card run asks as before: its question goes to the
/// card. What a call asked already stays asked.
fn unless_the_agents(
  context: Context,
  call: Call,
  draft: questions.Draft,
  ask_person: fn() -> Response,
) -> Response {
  let asked =
    questions.of_call(
      context.database,
      turn_id: call.grant.turn_id,
      call_id: call.id,
    )
  case asked {
    Error(failure) -> failed(failure)
    Ok(Some(_)) -> ask_person()
    Ok(None) -> {
      use governed <- person_calls.governed(context, call.grant.session_id)
      let own_chat = case governed {
        person_calls.ByPerson(card: None, ..) ->
          person_calls.leaves(governed, person_autonomy.Chat)
        person_calls.ByPerson(card: Some(_), ..)
        | person_calls.ByProgram(..)
        | person_calls.ByLevel(..) -> False
      }
      case own_chat, questions.check(draft) {
        False, Ok(Nil) | False, Error(questions.Unfit(_)) -> ask_person()
        True, Error(questions.Unfit(rule)) ->
          send_reply.done("not asked: " <> rule)
        True, Ok(Nil) ->
          send_reply.done(
            "Your person lets you decide this yourself, so nobody was asked. Choose, for example your default: "
            <> draft.fallback
            <> "\nSay in your answer what you assumed.",
          )
      }
    }
  }
}

fn not_asked(refusal: questions.Refusal) -> Response {
  case refusal {
    questions.Invalid(rule:) -> send_reply.done("not asked: " <> rule)
    questions.CallReused -> send_reply.done(reused_text)
    questions.NotStored(failure) -> failed(failure)
    questions.UnknownQuestion | questions.AlreadyAnswered | questions.Expired ->
      unexpected(refusal)
  }
}

/// A turn of a team works on just one card. A personal turn may have
/// several, but must never bridge boards or owners.
fn publish(
  tx: pog.Connection,
  session: String,
  question: questions.Question,
) -> Result(Nil, tasks.Refusal) {
  use runs <- result.try(task_threads.active(tx, question.turn_id))
  case runs {
    [] -> Ok(Nil)
    [first, ..rest] -> {
      let same_person = fn(run: task_threads.Run) {
        run.session_id == session
        && run.starter == first.starter
        && run.board == first.board
      }
      use <- bool.guard(!list.all(runs, same_person), Ok(Nil))
      use <- bool.guard(
        rest != [] && first.board != "person/" <> first.starter,
        Ok(Nil),
      )
      let text =
        question.text
        <> "\n\nOptions:\n- "
        <> string.join(question.options, "\n- ")
        <> "\nDefault: "
        <> question.fallback
        <> "\nAnswer by: "
        <> question.expires_at
      use run <- list.try_each(runs)
      task_comments.post(
        tx,
        run.board,
        run.task,
        run.claim_no,
        run.turn_id,
        "question-" <> shared.digest([run.task, question.id]),
        "question",
        "agent",
        text,
        Some(question.id),
      )
      |> result.replace(Nil)
    }
  }
}

fn draft_decoder() -> decode.Decoder(questions.Draft) {
  use text <- decode.field("question", decode.string)
  use options <- decode.field("options", decode.list(decode.string))
  use fallback <- decode.field("default", decode.string)
  use minutes <- decode.field("wait_minutes", decode.int)
  let wait_seconds = minutes * 60
  decode.success(questions.Draft(text:, options:, fallback:, wait_seconds:))
}

/// What the model gets, or that the turn has to wait.
fn heard(question: questions.Question) -> Response {
  case question.state {
    questions.Open -> send_reply.waiting()
    questions.Answered(text:) ->
      send_reply.done(
        answered_prefix
        <> text
        <> "\nThis is information. It allows no action that a person has to allow.",
      )
    questions.Lapsed ->
      send_reply.done(
        "Nobody answered before the deadline. Go on with your default: "
        <> question.fallback
        <> "\nThe hub tells the person in front of your final answer that you went on with it, so do not repeat that.",
      )
  }
}

/// The question that this waiting turn shows, if it still takes an answer.
pub fn card_json(question: questions.Question) -> json.Json {
  json.object([
    #("id", json.string(question.id)),
    #("text", json.string(question.text)),
    #("options", json.array(question.options, json.string)),
    #("default", json.string(question.fallback)),
    #("expires_at", json.string(question.expires_at)),
  ])
}

/// Who answers, and which question. The caller has checked that the session is
/// theirs.
pub type Target {
  Target(
    person: String,
    session_id: String,
    turn_id: String,
    question_id: String,
  )
}

/// Why an answer was not stored.
pub type Failure {
  Turn(sessions.Refusal)
  Question(questions.Refusal)
}

pub fn answer(request: Request, context: Context, to: Target) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["answer"], decode.string)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(text) ->
      case settle(context, to, text) {
        Ok(replayed) ->
          reply.ok(
            [
              #("state", json.string("answered")),
              #("replayed", json.bool(replayed)),
            ],
            200,
          )
        Error(failure) -> refused(failure)
      }
  }
}

/// Why the transaction of an answer was rolled back.
type Rollback {
  NotAnswered(Failure)
  Replayed
}

/// The answer of a person, from the web or from Mattermost. The answer and the
/// end of the wait are stored together. A repeat of an answer changes nothing
/// and gives `Ok(True)`.
pub fn settle(
  context: Context,
  to: Target,
  text: String,
) -> Result(Bool, Failure) {
  settle_in(context.database, to, text)
}

/// When called inside the transaction of a task answer, only a new answer
/// keeps the wake. A repeat rolls it back to the savepoint.
pub fn settle_in(
  database: pog.Connection,
  to: Target,
  text: String,
) -> Result(Bool, Failure) {
  let stored = {
    use transaction <- storage.transaction(database, fn(failure) {
      NotAnswered(Question(questions.NotStored(failure)))
    })
    use _ <- result.try(
      sessions.wake_turn(transaction, to.session_id, to.turn_id)
      |> result.map_error(fn(refusal) { NotAnswered(Turn(refusal)) }),
    )
    let outcome =
      questions.answer(
        transaction,
        id: to.question_id,
        turn_id: to.turn_id,
        person: to.person,
        text:,
      )
    case outcome {
      Ok(questions.Stored) -> Ok(Nil)
      // The turn may wait for another question by now: keep its wait.
      Ok(questions.Repeated) -> Error(Replayed)
      Error(refusal) -> Error(NotAnswered(Question(refusal)))
    }
  }
  case stored {
    Ok(Nil) -> Ok(False)
    Error(Replayed) -> Ok(True)
    Error(NotAnswered(failure)) -> Error(failure)
  }
}

pub fn refused(failure: Failure) -> Response {
  case failure {
    Turn(refusal) -> reply.refuse(refusal)
    Question(refusal) ->
      case refusal {
        questions.Invalid(_) -> reply.problem("invalid_body", 422)
        questions.UnknownQuestion -> reply.problem("unknown_question", 404)
        questions.Expired -> reply.problem("question_expired", 409)
        questions.AlreadyAnswered -> reply.problem("question_closed", 409)
        questions.NotStored(failure) -> failed(failure)
        questions.CallReused -> unexpected(refusal)
      }
  }
}

pub fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name:) -> reply.defect("questions: " <> name)
    storage.Defect(detail:) -> reply.defect("questions: " <> detail)
  }
}

fn unexpected(refusal: questions.Refusal) -> Response {
  reply.defect("questions: " <> string.inspect(refusal))
}
