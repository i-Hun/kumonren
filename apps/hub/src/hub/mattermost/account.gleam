//// What a signed-in person does with the link to their Mattermost account.

import audit
import gleam/option.{None}
import hub/context.{type Context, type Mattermost}
import hub/record
import mattermost
import people.{type Person}
import wisp

/// The database did not confirm the change. The person may try again.
pub type NotChanged {
  NotChanged
}

/// A code to send to the bot. It replaces the one before.
pub fn code(
  context: Context,
  bot: Mattermost,
  person: Person,
) -> Result(String, NotChanged) {
  case mattermost.issue_code(bot.store, person.id) {
    Ok(code) -> {
      changed(context, bot, person, ".code")
      Ok(code)
    }
    Error(_) -> {
      log_failure()
      Error(NotChanged)
    }
  }
}

/// The bot does not know the account after this.
pub fn unlink(
  context: Context,
  bot: Mattermost,
  person: Person,
) -> Result(Nil, NotChanged) {
  case mattermost.unlink(bot.store, person.id) {
    Ok(Nil) -> Ok(changed(context, bot, person, ".unlink"))
    Error(_) -> {
      log_failure()
      Error(NotChanged)
    }
  }
}

fn changed(
  context: Context,
  bot: Mattermost,
  person: Person,
  what: String,
) -> Nil {
  let chat = mattermost.conversation(bot.api.surface)
  record.keep(
    context,
    record.action(audit.Person(person.id), None, chat <> what, chat, audit.Done),
  )
}

fn log_failure() -> Nil {
  wisp.log_warning("mattermost: the link was not changed")
}
