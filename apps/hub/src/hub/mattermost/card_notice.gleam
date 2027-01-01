//// A card of a team that came to wait for a person is told in their chat to
//// whoever started its attempt, once for each wait. The notice names the card;
//// it is read and answered on the board. Who was told is kept as a handled
//// post of the chat.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/home
import hub/mattermost/log
import hub/mattermost/notice_send
import hub/mattermost/recipient
import mattermost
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
    let mark = "waits-" <> card.task_id <> "-" <> int.to_string(card.since)
    // An unreadable mark counts as told: the next pass looks again.
    let told =
      mattermost.is_handled(bot.store, mark)
      |> log.failed("a notice")
      |> result.unwrap(True)
    use <- bool.guard(told, Nil)
    let _ = notice(context, bot, card, mark, still_mine)
    Nil
  }
  Nil
}

fn notice(
  context: Context,
  bot: Mattermost,
  card: Waiting,
  mark: String,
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
    Some(home.Home(account:, channel:, ..)) -> {
      use active <- result.try(
        context.is_active(card.starter)
        |> log.failed("whether a person is active"),
      )
      // Somebody who left the team reads nothing of its board.
      let member =
        rights.check(
          rights.postgres(context.database),
          person: card.starter,
          action: rights.Use,
          scope: card.board_id,
        )
      use <- bool.guard(!active || member != Ok(Nil), Ok(Nil))
      // The pass renews its hold before each message.
      use <- bool.guard(!still_mine(), Ok(Nil))
      use Nil <- result.try(notice_send.send(
        bot,
        channel,
        text(context, bot, card),
      ))
      mattermost.handled(bot.store, mark, channel, account)
      |> log.failed("a notice")
    }
  }
}

fn text(context: Context, bot: Mattermost, card: Waiting) -> String {
  let language = recipient.of(context.database, card.starter).language
  let say = fn(english, russian) { recipient.say(language, english, russian) }
  let heading = case card.blocked {
    True ->
      say(
        "A card of your team waits for you, it cannot go on:",
        "Карточка вашей команды ждёт вас, дальше она идти не может:",
      )
    False ->
      say(
        "A card of your team waits for you, its result is ready for review:",
        "Карточка вашей команды ждёт вас, результат готов к проверке:",
      )
  }
  recipient.limit(
    language,
    heading
      <> "\n"
      <> mattermost.code_block(bot.api.surface, card.title)
      <> "\n"
      <> say(
      "Open it on the board of the web.",
      "Откройте её на доске на сайте.",
    ),
  )
}
