//// A model directive belongs to the person's post, not the message seen by
//// the agent. Files can supply neither the directive nor its line break.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type Mattermost}
import hub/mattermost/attachments
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/mattermost/voice
import hub/message_intake
import hub/model_setting
import hub/purpose
import hub/stored_model
import mattermost.{type Post}
import people.{type Language}
import session_activity
import sessions

pub type Outcome {
  Accepted(sequence: Int)
  Refused(reason: String)
}

pub fn accept(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: Recipient,
) -> Result(Outcome, log.Postponed) {
  // A post that was accepted before, but not stored as handled, keeps its
  // message: a voice message would be written down anew, in other words.
  use earlier <- result.try(
    session_activity.received(context.database, session_id, key(post))
    |> log.failed("an earlier message"),
  )
  case earlier {
    Some(sequence) -> Ok(Accepted(sequence))
    None -> new(context, bot, post, session_id, person)
  }
}

fn new(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: Recipient,
) -> Result(Outcome, log.Postponed) {
  let #(requested, post) = directive(post)
  use <- bool.lazy_guard(
    requested != None && string.trim(post.message) == "",
    fn() {
      refused(context, bot.api.surface, person.language, sessions.EmptyText)
    },
  )
  let check = case post.files {
    [] -> Ok(Nil)
    _ -> before_download(context, session_id, requested)
  }
  case check {
    Error(reason) -> refused(context, bot.api.surface, person.language, reason)
    Ok(Nil) -> submit(context, bot, post, session_id, person, requested)
  }
}

fn submit(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: Recipient,
  requested: Option(String),
) -> Result(Outcome, log.Postponed) {
  use heard <- result.try(voice.hear(context, bot, post, person))
  use received <- result.try(case heard {
    voice.Words(text:) -> Ok(attachments.Received(text))
    voice.Refused(reason:) -> Ok(attachments.Refused(reason))
    voice.NotVoice ->
      attachments.receive(context, bot, post, session_id, person)
  })
  case received {
    attachments.Refused(reason:) -> Ok(Refused(reason))
    attachments.Received(text:) -> {
      let choice =
        message_intake.Choice(message_intake.Interactive(requested), None, None)
      case
        context.accept_with_choice(
          session_id,
          key(post),
          text,
          person.id,
          choice,
        )
      {
        Ok(receipt) -> Ok(Accepted(receipt.sequence))
        Error(reason) ->
          refused(context, bot.api.surface, person.language, reason)
      }
    }
  }
}

/// The request key of a post: a second delivery changes nothing.
pub fn key(post: Post) -> String {
  "mm-" <> post.id
}

fn directive(post: Post) -> #(Option(String), Post) {
  case post.message {
    "model: " <> rest ->
      case string.split_once(rest, "\n") {
        Ok(#(line, body)) -> {
          let name = string.trim(line)
          case
            name == ""
            || string.contains(name, " ")
            || string.contains(name, "\t")
          {
            True -> #(None, post)
            False -> #(Some(name), mattermost.Post(..post, message: body))
          }
        }
        Error(Nil) -> #(None, post)
      }
    _ -> #(None, post)
  }
}

/// An unreadable attachment must not turn a final refusal into a retry.
/// Never choose here: intake checks again under the message lock.
fn before_download(
  context: Context,
  session_id: String,
  requested: Option(String),
) -> Result(Nil, sessions.Refusal) {
  let available = model_setting.names(context.model, context.additional_models)
  use name <- result.try(case stored_model.read(context.database, session_id) {
    Error(error) if error == sessions.UnknownSession -> {
      use scope <- result.try(purpose.board(context.database, session_id))
      use choice <- result.map(purpose.chat(
        context.database,
        scope,
        requested,
        available,
      ))
      choice.model
    }
    Error(error) -> Error(error)
    Ok(None) -> Error(sessions.ModelUnavailable)
    Ok(Some(name)) ->
      case requested {
        Some(other) if other != name -> Error(sessions.OtherModel)
        _ -> Ok(name)
      }
  })
  case list.contains(available, name) {
    True -> Ok(Nil)
    False -> Error(sessions.ModelUnavailable)
  }
}

fn choices(
  context: Context,
  surface: mattermost.Surface,
  language: Language,
) -> String {
  let names = model_setting.names(context.model, context.additional_models)
  recipient.say(
    language,
    "Put `model: NAME` on the first line and your message on the next line. Available models:\n",
    "В первой строке напишите `model: NAME`, заменив NAME на название модели, а со следующей строки — своё сообщение. Доступные модели:\n",
  )
  <> mattermost.code_block(surface, string.join(names, "\n"))
}

/// What to tell the person whose message was refused.
pub fn refusal(
  context: Context,
  bot: Mattermost,
  person: Recipient,
  reason: sessions.Refusal,
) -> Result(String, log.Postponed) {
  use reason <- result.map(refusal_text(
    Direct(context, bot.api.surface),
    person.language,
    reason,
  ))
  not_accepted(person, reason)
}

pub fn shared_refusal(
  language: Language,
  reason: sessions.Refusal,
) -> Result(String, log.Postponed) {
  refusal_text(Shared, language, reason)
}

pub fn not_accepted(person: Recipient, reason: String) -> String {
  recipient.limit(
    person.language,
    recipient.say(person.language, "Not accepted: ", "Сообщение не принято: ")
      <> reason,
  )
}

fn refused(
  context: Context,
  surface: mattermost.Surface,
  language: Language,
  reason: sessions.Refusal,
) -> Result(Outcome, log.Postponed) {
  refusal_text(Direct(context, surface), language, reason)
  |> result.map(Refused)
}

type Notice {
  Direct(context: Context, surface: mattermost.Surface)
  Shared
}

fn refusal_text(
  place: Notice,
  language: Language,
  reason: sessions.Refusal,
) -> Result(String, log.Postponed) {
  let notice = fn(en, ru, show_models) {
    case place {
      Shared -> recipient.cannot_answer_here(language)
      Direct(context, surface) -> {
        let text = recipient.say(language, en, ru)
        case show_models {
          True -> text <> choices(context, surface, language)
          False -> text
        }
      }
    }
    |> Ok
  }
  let explain = fn(en, ru) { notice(en, ru, False) }
  case reason {
    sessions.EmptyText -> explain("the message has no text.", "нет текста.")
    sessions.TextTooLong(..) ->
      explain("the message is too long.", "слишком длинный текст.")
    sessions.NullCharacter ->
      explain("a null character.", "в тексте есть нулевой символ.")
    sessions.RequestKeyReused ->
      explain("this post was already received.", "это сообщение уже получено.")
    sessions.ModelNotSelected ->
      notice("choose a model. ", "выберите модель. ", True)
    sessions.OtherModel ->
      explain(
        "a message cannot change the model. Omit the model line to continue or change the model on the web between turns.",
        "сменить модель в сообщении нельзя. Уберите строку с моделью или смените её на сайте между запросами.",
      )
    sessions.OtherAgent ->
      explain(
        "choose an agent in a new conversation.",
        "выберите агента в новом разговоре.",
      )
    sessions.AgentQuarantined ->
      explain("the agent is quarantined.", "агент на карантине.")
    sessions.ModelUnavailable ->
      notice(
        "the model is unavailable. For an existing conversation, choose another model on the web between turns. For a first message: ",
        "модель недоступна. Если беседа уже начата, выберите другую модель на сайте между запросами. Если это первое сообщение, укажите модель так: ",
        True,
      )
    sessions.InvalidSessionId
    | sessions.InvalidRequestKey
    | sessions.InvalidTurnId
    | sessions.InvalidClaimKey
    | sessions.InvalidCode
    | sessions.InvalidSandboxName
    | sessions.InvalidClaimNumber
    | sessions.InvalidLease
    | sessions.InvalidSequence
    | sessions.EmptyAnswer
    | sessions.SharedConversation
    | sessions.TurnIdReused
    | sessions.UnknownMessage
    | sessions.UnknownTurn
    | sessions.UnknownSession
    | sessions.NotClaimed
    | sessions.ClaimLost
    | sessions.TurnFinished
    | sessions.TurnStopped
    | sessions.StopNotRequested
    | sessions.ClaimFinished
    | sessions.TryAgain
    | sessions.StoreDefect(_) -> log.failed(Error(reason), "a message")
  }
}
