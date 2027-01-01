//// A card that came from the chat bot tells the chat what became of it, on
//// PostgreSQL.

import autonomy_store
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string
import hub/context.{type Context, Context, Mattermost}
import hub/delegation_support as turns
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Hub, Sent}
import hub/support.{type Turn}
import hub/team_board/due
import hub/team_board/settle
import mattermost
import person_autonomy

/// A hub with sandboxes whose chat takes everything.
fn with_chat(run: fn(Hub, Person, Context) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let hub = Hub(..hub, context: support.with_sandboxes(hub.context))
  support.drain(hub.context)
  let person = mattermost_support.linked(hub)
  // Else the agent decides about the result, and the person hears of that.
  let assert Ok(Nil) =
    autonomy_store.choose_mode(
      hub.context.database,
      person.id,
      person_autonomy.Limited,
    )
  let context =
    mattermost_support.with_mattermost(
      hub,
      [person.channel],
      [],
      fn(channel, text) {
        process.send(hub.sent, Sent(channel, text))
        Ok(Nil)
      },
    )
  run(hub, person, context)
  support.drain(hub.context)
}

fn say(hub: Hub, person: Person, context: Context, text: String) -> Turn {
  mattermost_support.pass(hub, person, [mattermost_support.post(person, text)])
  turns.take(context, text).0
}

fn add(context: Context, turn: Turn, title: String) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "tasks", support.fresh("call"), [
      #("action", json.string("add")),
      #("title", json.string(title)),
      #("body", json.string("Goal of " <> title)),
      #("assignee", json.string("agent")),
    ])
  Nil
}

pub fn a_card_made_in_the_chat_reports_there_once_test() -> Nil {
  use hub, person, context <- with_chat
  let turn = say(hub, person, context, support.fresh("chat"))
  let title = support.fresh("Report")
  add(context, turn, title)
  turns.finish(context, turn, "Added")
  due.pass(context)
  turns.finish(context, turns.take(context, title).0, "The figures match")
  poller.pass(context)
  let _ = mattermost_support.said(hub, person)

  settle.pass(context)
  settle.pass(context)
  let #(told, claim) = turns.take(context, title)
  assert string.contains(claim, "Personal board update")
  turns.finish(context, told, "The report is ready")
  poller.pass(context)
  poller.pass(context)
  let assert [said] = mattermost_support.said(hub, person)
  assert string.contains(said, "The report is ready")
}

/// The web shows its own conversations.
pub fn a_card_made_on_the_web_says_nothing_in_the_chat_test() -> Nil {
  use hub, person, context <- with_chat
  let first = say(hub, person, context, support.fresh("chat"))
  turns.finish(context, first, "Hello")
  poller.pass(context)
  let assert [_] = mattermost_support.said(hub, person)
  let text = support.fresh("web")
  let assert Ok(session) = context.conversations.open(person.id, text, text)
  let assert Ok(_) = context.accept_message(session, "first", text, person.id)
  let turn = turns.take(context, text).0
  let title = support.fresh("Report")
  add(context, turn, title)
  turns.finish(context, turn, "Added")
  due.pass(context)
  turns.finish(context, turns.take(context, title).0, "The figures match")
  settle.pass(context)
  turns.finish(context, turns.take(context, title).0, "The report is ready")
  poller.pass(context)
  assert mattermost_support.said(hub, person) == []
}

/// Told without the chat, the card would never report there.
pub fn a_chat_that_cannot_be_read_delays_the_report_test() -> Nil {
  use hub, person, context <- with_chat
  let turn = say(hub, person, context, support.fresh("chat"))
  let title = support.fresh("Report")
  add(context, turn, title)
  turns.finish(context, turn, "Added")
  due.pass(context)
  turns.finish(context, turns.take(context, title).0, "The figures match")
  let assert [bot] = context.chats
  use nowhere <- support.nowhere
  let broken =
    Mattermost(
      ..bot,
      store: mattermost.postgres(nowhere, mattermost.on_mattermost),
    )
  let broken = Context(..context, chats: [broken])
  // The first pass ends the card, the next one tells of it.
  settle.pass(broken)
  settle.pass(broken)
  assert list.length(mattermost_support.entries(hub, person)) == 1
  settle.pass(context)
  assert list.length(mattermost_support.entries(hub, person)) == 2
}
