//// A question of the agent in Mattermost. The number or the text of an option
//// answers it, and so does `answer` with own words. Any other post, and one
//// that comes too late, is a message as always.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/question_api
import mattermost.{type Post}
import people.{type Language, English, Russian}
import questions
import sessions
import storage

const word = "answer "

/// The post that asks. The text of the model is in a code block, as always.
pub fn text(
  surface: mattermost.Surface,
  question: questions.Question,
  language: Language,
) -> String {
  let options =
    list.index_map(question.options, fn(option, index) {
      let taken = case option == question.fallback {
        True ->
          recipient.say(
            language,
            "  (taken without an answer)",
            "  (если не ответить)",
          )
        False -> ""
      }
      int.to_string(index + 1) <> ". " <> option <> taken
    })
  recipient.say(language, "The agent asks:\n", "Агент спрашивает:\n")
  <> mattermost.code_block(
    surface,
    string.join([question.text, "", ..options], "\n"),
  )
  <> recipient.say(
    language,
    "\nReply with a number, or with `answer` and your own words, before ",
    "\nОтправьте номер варианта или команду `answer` со своим ответом до ",
  )
  <> recipient.deadline(language, question.expires_at)
}

/// What to tell the person when the post was an answer, or an error to try the
/// post again later. Only a question that this account got in this channel
/// counts, and only while the account still belongs to the person who asked. A
/// post with files is a message, or they would be lost.
pub fn answer(
  context: Context,
  bot: Mattermost,
  channel: String,
  person: Recipient,
  post: Post,
) -> Result(Option(String), log.Postponed) {
  use <- bool.guard(post.files != [], Ok(None))
  use messages <- result.try(
    mattermost.pending(bot.store) |> log.failed("the pending results"),
  )
  let asked =
    list.filter_map(messages, fn(message) {
      let theirs =
        mattermost.direct(message.channel_id) == mattermost.direct(channel)
        && message.user_id == post.user_id
        && message.person_id == person.id
      case message.card {
        Some(card) if theirs ->
          case string.starts_with(card.approval_id, questions.id_prefix) {
            True -> Ok(#(message.session_id, card.approval_id))
            False -> Error(Nil)
          }
        _ -> Error(Nil)
      }
    })
  first_answered(context, bot.api.surface, person, asked, post.message)
}

fn first_answered(
  context: Context,
  surface: mattermost.Surface,
  person: Recipient,
  asked: List(#(String, String)),
  post: String,
) -> Result(Option(String), log.Postponed) {
  case asked {
    [] -> Ok(None)
    [#(session_id, id), ..rest] -> {
      use found <- result.try(
        questions.find(context.database, id) |> log.failed("a question"),
      )
      use owner <- result.try(
        access.owner(context, session_id)
        |> log.failed("the owner of a session"),
      )
      let said = case found {
        Some(question) if owner == person.id ->
          case meant(question, post) {
            Some(answer) ->
              settle(context, surface, person, session_id, question, answer)
            None -> Ok(None)
          }
        _ -> Ok(None)
      }
      case said {
        Ok(None) -> first_answered(context, surface, person, rest, post)
        Ok(Some(_)) | Error(_) -> said
      }
    }
  }
}

/// The answer that a post gives to this question.
fn meant(question: questions.Question, post: String) -> Option(String) {
  let post = string.trim(post)
  let own = case string.starts_with(string.lowercase(post), word) {
    True -> string.trim(string.drop_start(post, string.length(word)))
    False -> ""
  }
  case questions.option_named(question, post), own {
    Some(option), _ -> Some(option)
    None, "" -> None
    None, _ -> Some(questions.option_named(question, own) |> option.unwrap(own))
  }
}

fn settle(
  context: Context,
  surface: mattermost.Surface,
  person: Recipient,
  session_id: String,
  question: questions.Question,
  answer: String,
) -> Result(Option(String), log.Postponed) {
  let to =
    question_api.Target(person.id, session_id, question.turn_id, question.id)
  case question_api.settle(context, to, answer) {
    Ok(_) ->
      Ok(Some(
        recipient.say(person.language, "Answered:\n", "Ваш ответ:\n")
        <> mattermost.code_block(surface, answer),
      ))
    // The turn ended, so the post is a message of its own.
    Error(question_api.Turn(refusal)) if refusal == sessions.TurnFinished ->
      Ok(None)
    Error(question_api.Turn(refusal)) if refusal == sessions.TryAgain ->
      log.failed(Error(refusal), "an answer")
    Error(question_api.Turn(refusal)) -> {
      let _ = log.failed(Error(refusal), "an answer")
      Ok(None)
    }
    Error(question_api.Question(refusal)) ->
      case refusal {
        questions.Invalid(rule:) -> Ok(Some(invalid(person.language, rule)))
        // Too late for the question, so the post is a message of its own.
        questions.Expired
        | questions.AlreadyAnswered
        | questions.UnknownQuestion -> Ok(None)
        questions.NotStored(failure) if failure == storage.Unavailable ->
          log.failed(Error(failure), "an answer")
        questions.NotStored(_) | questions.CallReused -> {
          let _ = log.failed(Error(refusal), "an answer")
          Ok(None)
        }
      }
  }
}

fn invalid(language: Language, rule: String) -> String {
  case language, rule {
    English, _ -> "Not accepted: " <> rule <> "."
    Russian, "the answer must not be empty" -> "Ответ не может быть пустым."
    Russian, "the answer must not hold a null character" ->
      "Ответ содержит нулевой символ."
    Russian, "the answer must have at most " <> limit ->
      "Ответ слишком длинный. Максимальное число символов: "
      <> string.drop_end(limit, string.length(" characters"))
      <> "."
    Russian, _ -> "Не удалось принять ответ."
  }
}
