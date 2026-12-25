//// What a signed-in person does with the link to their Mattermost account.

import audit
import gleam/option.{None}
import hub/context.{type Context}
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
  store: mattermost.Store,
  person: Person,
) -> Result(String, NotChanged) {
  case mattermost.issue_code(store, person.id) {
    Ok(code) -> {
      changed(context, person, "mattermost.code")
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
  store: mattermost.Store,
  person: Person,
) -> Result(Nil, NotChanged) {
  case mattermost.unlink(store, person.id) {
    Ok(Nil) -> Ok(changed(context, person, "mattermost.unlink"))
    Error(_) -> {
      log_failure()
      Error(NotChanged)
    }
  }
}

fn changed(context: Context, person: Person, name: String) -> Nil {
  record.keep(
    context,
    record.action(audit.Person(person.id), None, name, "mattermost", audit.Done),
  )
}

fn log_failure() -> Nil {
  wisp.log_warning("mattermost: the link was not changed")
}
