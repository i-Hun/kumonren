//// The message that shows the card of a shared turn, after its reply. The card
//// may be answered only once the chat took this message.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/recipient
import mattermost.{type Message}
import mattermost_cards as cards
import mattermost_notice
import people.{type Language, English, Russian}
import sessions

/// Sends the card of this turn, if one waits. It is sent again only when the
/// chat surely did not take it; with no word from the chat it stays unanswerable,
/// and one that the chat will never take is dropped alone.
/// A turn that did not succeed offers no card.
pub fn show(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn: sessions.Turn,
  language: Language,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  let session = message.session_id
  case turn.state {
    sessions.Done(..) -> {
      // Also renews the lease of the pass before the send.
      use <- bool.guard(!still_mine(), Error(log.Elsewhere))
      use found <- result.try(
        cards.intend(context.database, session, turn.turn_id)
        |> log.failed("a card that waits"),
      )
      case found {
        None -> Ok(Nil)
        Some(card) -> send(context, bot, message, turn.turn_id, language, card)
      }
    }
    sessions.Stopped
    | sessions.Failed(..)
    | sessions.Running
    | sessions.Waiting
    | sessions.Stopping ->
      cards.drop_turn(context.database, session, turn.turn_id)
      |> log.failed("a card that waits")
  }
}

fn send(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
  language: Language,
  card: #(String, String),
) -> Result(Nil, log.Postponed) {
  let session = message.session_id
  let name = bot_name(context, bot.api.surface)
  let text = words(bot.api.surface, language, name, card.0, card.1)
  case bot.api.send(message.channel_id, text, []) {
    Ok(Nil) ->
      cards.shown(context.database, session, turn_id)
      |> log.failed("a card that waits")
    Error(failure) -> {
      let _ =
        Error(mattermost.api_failure_to_string(failure)) |> log.failed("a card")
      case mattermost_notice.next(bot.api.surface, failure, once: True) {
        mattermost_notice.CountsAsSent -> Ok(Nil)
        mattermost_notice.Later -> {
          use Nil <- result.try(
            cards.unsent(context.database, session, turn_id)
            |> log.failed("a card that waits"),
          )
          Error(log.NotTaken(card: None, for_good: False))
        }
        mattermost_notice.Never ->
          cards.drop_turn(context.database, session, turn_id)
          |> log.failed("a card that waits")
      }
    }
  }
}

/// Only where the chat tells it.
fn bot_name(context: Context, surface: mattermost.Surface) -> Option(String) {
  case surface == mattermost.on_mattermost, context.rooms {
    True, Some(chat) -> chat.name() |> option.from_result
    True, None | False, _ -> None
  }
}

fn words(
  surface: mattermost.Surface,
  language: Language,
  name: Option(String),
  title: String,
  description: String,
) -> String {
  let block = mattermost.code_block(surface, title <> "\n\n" <> description)
  let answer = fn(word) {
    case name {
      Some(name) -> "`@" <> name <> " " <> word <> "`"
      None -> "`" <> word <> "`"
    }
  }
  let how = case language, name {
    English, Some(_) ->
      "Reply "
      <> answer("yes")
      <> " to create it, or "
      <> answer("no")
      <> " to drop it."
    English, None ->
      "Reply here, mentioning me with "
      <> answer("yes")
      <> " to create it, or with "
      <> answer("no")
      <> " to drop it."
    Russian, Some(_) ->
      "Ответьте "
      <> answer("да")
      <> ", чтобы создать её, или "
      <> answer("нет")
      <> ", чтобы отменить."
    Russian, None ->
      "Ответьте здесь, упомянув меня со словом "
      <> answer("да")
      <> ", чтобы создать её, или "
      <> answer("нет")
      <> ", чтобы отменить."
  }
  let head =
    recipient.say(
      language,
      "This card is not created yet:",
      "Эта карточка ещё не создана:",
    )
  string.join([head, block, how], "\n")
}
