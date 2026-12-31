//// What a signed-in person does with the links to their accounts on the chats.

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

/// A code to send to the bot of any chat. It replaces the one before.
pub fn code(
  context: Context,
  bot: Mattermost,
  person: Person,
) -> Result(String, NotChanged) {
  case mattermost.issue_code(bot.store, person.id) {
    Ok(code) -> {
      changed(context, "chat", person, ".code")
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
  let chat = mattermost.conversation(bot.api.surface)
  case mattermost.unlink(bot.store, person.id) {
    Ok(Nil) -> Ok(changed(context, chat, person, ".unlink"))
    Error(_) -> {
      log_failure()
      Error(NotChanged)
    }
  }
}

fn changed(
  context: Context,
  chat: String,
  person: Person,
  what: String,
) -> Nil {
  record.keep(
    context,
    record.action(audit.Person(person.id), None, chat <> what, chat, audit.Done),
  )
}

fn log_failure() -> Nil {
  wisp.log_warning("mattermost: the link was not changed")
}
