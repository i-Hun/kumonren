//// A call that waits for a named approver who is not the person of the
//// conversation is told to them in their chat, once. The notice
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
import hub/mattermost/home
import hub/mattermost/log
import hub/mattermost/recipient
import hub/named_approvers
import hub/team_approvers
import mattermost
import mattermost_notice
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
    use rules <- result.try(
      named_approvers.rules(context) |> log.failed("the approval rules"),
    )
    // Keep the notice pass limited to installations using approval rules.
    use <- bool.guard(rules == [], Ok(Nil))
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
  use current <- result.try(
    team_approvers.current(
      context.database,
      asked.request_id,
      turn,
      asked.approvers,
    )
    |> log.failed("the approvers of a question"),
  )
  // The person of the conversation has the card there.
  let others =
    list.filter(current, fn(one) {
      one != owner && one != approval_rules.automatic
    })
  let untold = list.filter(others, fn(one) { !told(bot, asked, one) })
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
fn told(bot: Mattermost, asked: Asked, approver: String) -> Bool {
  mattermost.is_handled(bot.store, mark(asked, approver))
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
      use Nil <- result.try(send(bot, channel, text))
      mattermost.handled(bot.store, mark(asked, approver), channel, account)
      |> log.failed("a notice")
    }
  }
}

/// Also well when the chat may have the message, as a second one is worse than
/// none, and when it will never take it: the call still waits on the web.
fn send(
  bot: Mattermost,
  channel: String,
  text: String,
) -> Result(Nil, log.Postponed) {
  case bot.api.send(channel, text, []) {
    Ok(Nil) -> Ok(Nil)
    // It goes out when the account writes, so there is nothing to log.
    Error(failure) if failure == mattermost.outside_window -> Error(log.Waiting)
    Error(failure) -> {
      let sent = Error(mattermost.api_failure_to_string(failure))
      let logged = log.failed(sent, "a notice")
      let next = mattermost_notice.next(bot.api.surface, failure, once: False)
      case
        next == mattermost_notice.Never
        || mattermost_notice.may_have_gone(failure)
      {
        True -> Ok(Nil)
        False -> logged
      }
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
