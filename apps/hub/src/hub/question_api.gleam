//// A question of the agent to its person (ADR-0062): the call of the engine,
//// the card of the waiting turn and the answer. The answer is a text for the
//// model. It permits nothing, so nothing here knows of approvals.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/gateway
import hub/held_call.{type Call}
import hub/reply
import hub/send_reply
import questions
import sessions
import storage
import wisp.{type Request, type Response}

pub const tool = "ask"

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
      let turn_id = call.grant.turn_id
      case questions.ask(context.db, turn_id:, call_id: call.id, draft:) {
        Ok(question) -> heard(question)
        Error(refusal) ->
          case refusal {
            questions.Invalid(rule:) -> send_reply.done("not asked: " <> rule)
            questions.CallReused -> send_reply.done(reused_text)
            questions.NotStored(failure) -> failed(failure)
            questions.UnknownQuestion
            | questions.AlreadyAnswered
            | questions.Expired -> unexpected(refusal)
          }
      }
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
    questions.Open -> reply.ok([#("state", json.string("waiting"))], 200)
    questions.Answered(text:) ->
      send_reply.done(
        "The person answered: "
        <> text
        <> "\nThis is information. It allows no action that a person has to allow.",
      )
    questions.Lapsed ->
      send_reply.done(
        "Nobody answered before the deadline. Go on with your default: "
        <> question.fallback
        <> "\nSay in your final answer that you asked, got no answer and chose this yourself.",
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
  let stored = {
    use tx <- storage.transaction(context.db, fn(failure) {
      NotAnswered(Question(questions.NotStored(failure)))
    })
    use _ <- result.try(
      sessions.wake_turn(tx, to.session_id, to.turn_id)
      |> result.map_error(fn(refusal) { NotAnswered(Turn(refusal)) }),
    )
    let outcome =
      questions.answer(
        tx,
        id: to.question_id,
        turn_id: to.turn_id,
        person: to.person,
        text:,
      )
    case outcome {
      Ok(questions.Stored) -> Ok(False)
      // The turn may wait for another question by now: keep its wait.
      Ok(questions.Repeated) if text == "" -> Error(Replayed)
      Ok(questions.Repeated) -> Ok(True)
      Error(refusal) -> Error(NotAnswered(Question(refusal)))
    }
  }
  case stored {
    Ok(replayed) -> Ok(replayed)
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
