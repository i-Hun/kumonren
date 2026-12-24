//// What the action log keeps of the Mattermost surface. Tests share one
//// database, so entries are read from a mark and by their actor.

import audit
import gleam/http
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support
import hub/context.{Context, Conversations}
import hub/mattermost_support.{type Hub}
import hub/router
import hub/support
import mattermost
import people
import rights
import storage
import wisp/simulate

/// The entries after the mark that have one of these names. The names of this
/// surface are written by this file and the other Mattermost tests only, so an
/// anonymous one is matched by name.
fn written(
  hub: Hub,
  from: Int,
  actor: audit.Actor,
  name: String,
) -> List(audit.RecordedAction) {
  action_log_support.after(hub.db, from)
  |> list.filter(fn(entry) {
    entry.action.actor == actor && entry.action.name == name
  })
}

fn one(
  name: String,
  actor: audit.Actor,
  outcome: audit.Outcome,
) -> List(action_log_support.Who) {
  [#(name, actor, None, outcome)]
}

fn targets(entries: List(audit.RecordedAction)) -> List(String) {
  list.map(entries, fn(entry) { entry.action.target })
}

pub fn a_link_code_from_the_bot_is_recorded_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.person()
  let assert Ok(code) = mattermost.issue_code(hub.store, person.id)
  let from = action_log_support.mark(hub.db)
  let command = mattermost_support.post(person, "link " <> code)
  mattermost_support.pass(hub, person, [command])
  mattermost_support.pass(hub, person, [command])
  let actor = audit.Person(person.id)
  let found = written(hub, from, actor, "mattermost.link")
  assert action_log_support.who(found)
    == one("mattermost.link", actor, audit.Done)
  assert targets(found) == ["mattermost"]
}

pub fn a_wrong_link_code_is_recorded_without_the_code_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.person()
  let from = action_log_support.mark(hub.db)
  let command = mattermost_support.post(person, "link WRONGCODE")
  mattermost_support.pass(hub, person, [command])
  mattermost_support.pass(hub, person, [command])
  let found = written(hub, from, audit.Anonymous, "mattermost.link")
  assert action_log_support.who(found)
    == one("mattermost.link", audit.Anonymous, audit.Denied)
  assert targets(found) == ["mattermost"]
  assert !string.contains(string.inspect(found), "WRONGCODE")
}

pub fn a_post_of_an_unlinked_account_is_recorded_once_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.person()
  let from = action_log_support.mark(hub.db)
  let hello = mattermost_support.post(person, "hello")
  mattermost_support.pass(hub, person, [hello])
  mattermost_support.pass(hub, person, [hello])
  let found = written(hub, from, audit.Anonymous, "mattermost.post")
  assert action_log_support.who(found)
    == one("mattermost.post", audit.Anonymous, audit.Denied)
  assert targets(found) == ["mattermost"]
}

pub fn a_post_of_a_closed_person_is_recorded_once_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let closed =
    mattermost_support.Hub(
      ..hub,
      context: Context(..hub.context, may_start: fn(_) {
        Error(people.PersonDisabled)
      }),
    )
  let from = action_log_support.mark(hub.db)
  let hello = mattermost_support.post(person, "hello")
  mattermost_support.pass(closed, person, [hello])
  mattermost_support.pass(closed, person, [hello])
  let actor = audit.Person(person.id)
  let found = written(hub, from, actor, "mattermost.post")
  assert action_log_support.who(found)
    == one("mattermost.post", actor, audit.Denied)
  assert targets(found) == ["mattermost"]
}

pub fn opening_the_conversation_is_recorded_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let from = action_log_support.mark(hub.db)
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, "hello"),
  ])
  let actor = audit.Person(person.id)
  let found = written(hub, from, actor, "conversation.access")
  assert action_log_support.who(found)
    == one("conversation.access", actor, audit.Allowed)
  let assert [target] = targets(found)
  assert string.starts_with(target, "session/")
}

pub fn a_refused_conversation_is_recorded_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let conversations =
    Conversations(..hub.context.conversations, open: fn(_, _, _) {
      Error(rights.NotFound)
    })
  let refusing =
    mattermost_support.Hub(
      ..hub,
      context: Context(..hub.context, conversations:),
    )
  let from = action_log_support.mark(hub.db)
  let hello = mattermost_support.post(person, "hello")
  mattermost_support.pass(refusing, person, [hello])
  let actor = audit.Person(person.id)
  let found = written(hub, from, actor, "conversation.access")
  assert action_log_support.who(found)
    == one("conversation.access", actor, audit.Denied)
  assert targets(found) == ["conversation"]
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
}

pub fn a_permission_that_cannot_be_recorded_is_not_given_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let broken =
    mattermost_support.Hub(
      ..hub,
      context: Context(..hub.context, record: fn(_) {
        Error(storage.Unavailable)
      }),
    )
  let hello = mattermost_support.post(person, "hello")
  mattermost_support.pass(broken, person, [hello])
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  mattermost_support.pass(hub, person, [hello])
  assert mattermost.is_handled(hub.store, hello.id) == Ok(True)
}

pub fn a_link_code_and_an_unlink_on_the_web_are_recorded_test() -> Nil {
  use hub <- mattermost_support.hub
  let context =
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) { Ok(Nil) })
  let session =
    action_log_support.cookie(action_log_support.local_login(
      context,
      support.access_token,
    ))
  let shown =
    simulate.request(http.Get, "/mattermost")
    |> simulate.header("cookie", session)
    |> router.handle(context)
  let csrf = action_log_support.hidden(simulate.read_body(shown), "csrf")
  let submit = fn(action) {
    simulate.request(http.Post, "/mattermost")
    |> simulate.header("cookie", session)
    |> simulate.form_body([#("csrf", csrf), #("action", action)])
    |> router.handle(context)
  }
  let from = action_log_support.mark(hub.db)
  let actor = audit.Person("local")
  assert submit("code").status == 200
  assert submit("unlink").status == 200
  let code = written(hub, from, actor, "mattermost.code")
  assert action_log_support.who(code)
    == one("mattermost.code", actor, audit.Done)
  assert targets(code) == ["mattermost"]
  let unlink = written(hub, from, actor, "mattermost.unlink")
  assert action_log_support.who(unlink)
    == one("mattermost.unlink", actor, audit.Done)
  assert targets(unlink) == ["mattermost"]
}
