//// Two hubs on one database and one chat: each message is sent by one of them.

import gleam/erlang/process
import gleam/list
import hub/context.{type Context}
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Sent}
import hub/support

/// Far longer than any pass of this test.
const lease_ms = 60_000

/// One pass over the one chat of this hub.
fn pass_as(context: Context, holder: String, lease_ms lease_ms: Int) -> Nil {
  let assert [bot] = context.chats
  poller.pass_as(context, bot, holder, lease_ms:)
}

/// A person whose answer waits to be sent.
fn answered(hub: Hub) -> Person {
  let person = mattermost_support.linked(hub)
  let text = support.fresh("question")
  mattermost_support.pass(hub, person, [mattermost_support.post(person, text)])
  mattermost_support.finish(hub, mattermost_support.claim(hub, text))
  person
}

/// A hub that records what it sends. `after` runs once the chat of this person
/// has a message and before the hub marks it.
fn sending(hub: Hub, person: Person, after: fn() -> Nil) -> Context {
  mattermost_support.with_mattermost(
    hub,
    [person.channel],
    [],
    fn(channel, text) {
      process.send(hub.sent, Sent(channel, text))
      case channel == person.channel.id {
        True -> after()
        False -> Nil
      }
      Ok(Nil)
    },
  )
}

pub fn one_of_two_hubs_sends_a_message_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = answered(hub)
  let other = sending(hub, person, fn() { Nil })
  // The other hub passes while the first has sent and not yet marked.
  let first = sending(hub, person, fn() { pass_as(other, "second", lease_ms:) })
  pass_as(first, "first", lease_ms:)
  pass_as(other, "second", lease_ms:)
  assert list.length(mattermost_support.said(hub, person)) == 1
}

/// The chat has the message and the database does not know: it is sent again,
/// by whoever runs a pass once the lease of the stopped hub has run out.
pub fn a_crash_after_a_send_sends_the_message_once_more_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = answered(hub)
  let stopping = sending(hub, person, fn() { panic as "the hub stops here" })
  let other = sending(hub, person, fn() { Nil })
  let crashed =
    process.spawn_unlinked(fn() { pass_as(stopping, "stopped", lease_ms: 2000) })
  let monitor = process.monitor(crashed)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(5000)
  pass_as(other, "second", lease_ms:)
  assert list.length(mattermost_support.said(hub, person)) == 1
  process.sleep(2100)
  pass_as(other, "second", lease_ms:)
  pass_as(other, "second", lease_ms:)
  assert list.length(mattermost_support.said(hub, person)) == 1
}
