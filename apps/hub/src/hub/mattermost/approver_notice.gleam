//// Approvers hear once about a waiting call in their linked chat. The
//// conversation owner also hears about tool approvals on a running card. The notice
//// names the tool and for whom; the call is shown and answered on the web.
//// Who was told is kept as a handled post of the chat, so a notice that did not
//// go is tried again at a later pass, until the question ends.

import approval_rules.{type Asked}
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/keyed_prepared
import hub/mattermost/home
import hub/mattermost/log
import hub/mattermost/notice_send
import hub/mattermost/recipient
import hub/memory_consent
import hub/named_approvers
import hub/team_approvers
import mattermost
import sessions

const prefix = "asked-"

/// One pass over the open questions. A notice that fails holds up no other. It
/// ends when the pass is no longer `still_mine`.
pub fn tell(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
) -> Nil {
  let _ = {
    // Recorded recipients, not today's named rules, determine who is waiting.
    use waiting <- result.map(
      approval_rules.all_waiting(context.database)
      |> log.failed("the open questions"),
    )
    use asked <- list.each(waiting)
    let _ = question(context, bot, asked, still_mine)
    Nil
  }
  Nil
}

fn question(
  context: Context,
  bot: Mattermost,
  asked: Asked,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use #(owner, session) <- result.try(
    approval_api.owner_of(context, asked.turn_id)
    |> log.failed("the owner of a question"),
  )
  let turn = team_approvers.Turn(session, asked.turn_id)
  // Keyed writes and mode changes open their own questions outside named approvals.
  let ask_owner =
    asked.tool != keyed_prepared.tool
    && asked.tool != memory_consent.mode_tool
    && list.contains(asked.approvers, owner)
  use card <- result.try(case ask_owner {
    True ->
      named_approvers.on_card(context.database, turn)
      |> log.failed("the card of a question")
    False -> Ok(False)
  })
  let recipients =
    list.filter(asked.approvers, fn(one) {
      one != approval_rules.automatic && { one != owner || card }
    })
  use <- bool.guard(recipients == [], Ok(Nil))
  use current <- result.try(
    team_approvers.current(context.database, asked.request_id, turn, recipients)
    |> log.failed("the approvers of a question"),
  )
  let untold =
    list.filter(current, fn(one) {
      let id = mark(asked, one)
      // The owner's latest chat can change while the card still waits.
      case one == owner {
        True -> !list.any(context.chats, told(_, id))
        False -> !told(bot, id)
      }
    })
  use <- bool.guard(untold == [], Ok(Nil))
  // A stopped turn leaves its question open until it expires. A waiting one
  // reads as running here.
  use state <- result.map(
    sessions.read_turn(context.database, turn_id: asked.turn_id)
    |> log.failed("the turn of a question"),
  )
  let goes_on = state == sessions.Running || state == sessions.Waiting
  use <- bool.guard(!goes_on, Nil)
  use approver <- list.each(untold)
  let _ = notice(context, bot, asked, owner, approver, still_mine)
  Nil
}

fn mark(asked: Asked, approver: String) -> String {
  prefix <> asked.request_id <> "-" <> approver
}

/// An unreadable mark counts as told: the next pass looks again.
fn told(bot: Mattermost, id: String) -> Bool {
  mattermost.is_handled(bot.store, id)
  |> log.failed("a notice")
  |> result.unwrap(True)
}

fn notice(
  context: Context,
  bot: Mattermost,
  asked: Asked,
  owner: String,
  approver: String,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use chat <- result.try(
    home.of(context, approver) |> log.failed("the chat of an approver"),
  )
  case chat {
    // They may link a chat while the question is still open.
    None -> Ok(Nil)
    // The bot of the chat where they wrote last tells them, and no other.
    Some(home.Home(bot: theirs, ..)) if theirs.api.surface != bot.api.surface ->
      Ok(Nil)
    Some(home.Home(account:, channel:, ..)) -> {
      use active <- result.try(
        context.is_active(approver) |> log.failed("whether a person is active"),
      )
      use <- bool.guard(!active, Ok(Nil))
      use text <- result.try(text(context, bot, asked, owner, approver))
      // The pass renews its hold before each message.
      use <- bool.guard(!still_mine(), Ok(Nil))
      use Nil <- result.try(notice_send.send(bot, channel, text))
      mattermost.handled(bot.store, mark(asked, approver), channel, account)
      |> log.failed("a notice")
    }
  }
}

/// The arguments stay on the web: they may be private and long.
fn text(
  context: Context,
  bot: Mattermost,
  asked: Asked,
  owner: String,
  approver: String,
) -> Result(String, log.Postponed) {
  let language = recipient.of(context.database, approver).language
  use names <- result.map(
    named_approvers.names(context, [owner])
    |> log.failed("the name of a person"),
  )
  let say = fn(english, russian) { recipient.say(language, english, russian) }
  let heading =
    say("A call waits for your approval:", "Вызов ждёт вашего подтверждения:")
  let tools =
    named_approvers.tools(asked.tool, asked.arguments) |> string.join(", ")
  let person = say("For: ", "Для кого: ") <> string.join(names, ", ")
  let answer =
    say(
      "See it and answer on the Approvals page of the web before ",
      "Посмотреть и ответить можно на странице «Согласования» на сайте до ",
    )
  recipient.limit(
    language,
    heading
      <> "\n"
      <> mattermost.code_block(bot.api.surface, tools <> "\n" <> person)
      <> "\n"
      <> answer
      <> recipient.deadline(language, asked.expires_at)
      <> ".",
  )
}
