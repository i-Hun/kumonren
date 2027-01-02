//// Tell the starter of a team card when its current attempt needs a person.
//// The notice names the card; the person responds on the board. A handled
//// mark suppresses repeats, but a failed mark after a send can leave a repeat.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/home
import hub/mattermost/log
import hub/mattermost/notice_send
import hub/mattermost/recipient
import mattermost
import people.{type Language}
import rights
import task_waiting.{type Waiting}

/// One pass over the cards that wait. It ends when the pass is no longer
/// `still_mine`.
pub fn tell(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
) -> Nil {
  let _ = {
    use waiting <- result.map(
      task_waiting.team_cards(context.database)
      |> log.failed("the cards that wait"),
    )
    use card <- list.each(waiting)
    let _ = notice(context, bot, card, still_mine)
    Nil
  }
  Nil
}

fn notice(
  context: Context,
  bot: Mattermost,
  card: Waiting,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use chat <- result.try(
    home.of(context, card.starter) |> log.failed("the chat of a starter"),
  )
  case chat {
    None -> Ok(Nil)
    // The bot of the chat where they wrote last tells them, and no other.
    Some(home.Home(bot: theirs, ..)) if theirs.api.surface != bot.api.surface ->
      Ok(Nil)
    Some(home.Home(channel:, ..)) -> {
      use active <- result.try(
        context.is_active(card.starter)
        |> log.failed("whether a person is active"),
      )
      use <- bool.guard(!active, Ok(Nil))
      // Somebody who left the team reads nothing of its board.
      let can_use =
        rights.check(
          rights.postgres(context.database),
          person: card.starter,
          action: rights.Use,
          scope: card.board_id,
        )
      use <- bool.guard(can_use != Ok(Nil), Ok(Nil))
      let language = recipient.of(context.database, card.starter).language
      // Renew the lease, then check the selected wait as close to send as possible.
      use <- bool.guard(!still_mine(), Ok(Nil))
      use title <- result.try(
        task_waiting.current_title(context.database, card)
        |> log.failed("the card that waits"),
      )
      case title {
        None -> Ok(Nil)
        Some(title) -> {
          let text = text(language, bot, card.blocked, title)
          use Nil <- result.try(notice_send.send(bot, channel, text))
          task_waiting.mark_handled(context.database, card)
          |> log.failed("the receipt of a card notice")
          |> result.replace(Nil)
        }
      }
    }
  }
}

fn text(
  language: Language,
  bot: Mattermost,
  blocked: Bool,
  title: String,
) -> String {
  let say = fn(english, russian) { recipient.say(language, english, russian) }
  let heading = case blocked {
    True ->
      say(
        "A card of your team waits for you because it cannot continue:",
        "Карточка вашей команды ждёт вас, дальше она идти не может:",
      )
    False ->
      say(
        "A card of your team waits for you to review its result:",
        "Карточка вашей команды ждёт вас, результат готов к проверке:",
      )
  }
  recipient.limit(
    language,
    heading
      <> "\n"
      <> mattermost.code_block(bot.api.surface, title)
      <> "\n"
      <> say("Open it on your team board.", "Откройте её на доске на сайте."),
  )
}
