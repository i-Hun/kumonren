//// A hub with a synthetic Mattermost whose channel a team shares.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/mattermost/delivery
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Sent}
import hub/support.{type Turn, Turn}
import mattermost
import mattermost_rooms as rooms
import people
import rights
import sessions

pub const bot_name = "kumonren"

pub type Shared {
  Shared(hub: Hub, room: mattermost.Channel, team: String, admin: String)
}

/// Sharing is on, the channel is allowed and has a team board.
pub fn shared(run: fn(Shared) -> Nil) -> Nil {
  shared_on(mattermost.on_mattermost, run)
}

/// `shared` in another chat: its room and its accounts are of that one.
pub fn shared_on(surface: mattermost.Surface, run: fn(Shared) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let store = mattermost.postgres(hub.database, surface)
  let hub = mattermost_support.Hub(..hub, store:)
  support.drain(hub.context)
  use admin <- company_people.with_administrator(hub.database)
  let team = company_people.team_of(hub.database, admin, people.local_user.id)
  let id = support.fresh("room")
  let room = mattermost.Channel(id:, kind: "O", name: id, last_post_at: 0)
  let assert Ok(Nil) = rooms.set_sharing(hub.database, True)
  let assert Ok(Nil) =
    rooms.see(hub.database, surface, [
      rooms.Listed(id, id, False),
    ])
  let assert Ok(True) = rooms.allow(hub.database, id, Some(team))
  settle_outbox(hub)
  run(Shared(hub:, room:, team:, admin:))
  support.drain(hub.context)
}

fn settle_outbox(hub: Hub) -> Nil {
  // Draining old turns can leave results in the shared outbox. Deliver them
  // offline before the test installs the transport whose calls it observes.
  let offline =
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) { Ok(Nil) })
  let assert [bot] = offline.chats
  delivery.deliver(offline, bot, fn() { True })
}

/// A linked person, a member of the team of the channel or not.
pub fn person(shared: Shared, member: Bool) -> Person {
  let id = company_people.someone(shared.hub.database, "Bo").id
  let assert Ok(_) = case member {
    True ->
      rights.change_role(
        rights.postgres(shared.hub.database),
        scope: "team/" <> shared.team,
        member: id,
        role: Some(rights.Member),
        seen: 0,
        person: shared.admin,
      )
      |> ignore
    False -> Ok(Nil)
  }
  mattermost_support.linked_to(shared.hub, id)
}

fn ignore(done: Result(a, b)) -> Result(Nil, b) {
  case done {
    Ok(_) -> Ok(Nil)
    Error(error) -> Error(error)
  }
}

/// A post far ahead of the yes of the administrator.
pub fn post(person: Person, root: String, text: String) -> rooms.Post {
  rooms.Post(
    id: support.fresh("post"),
    root_id: root,
    user_id: person.account,
    message: text,
    automated: False,
    create_at: 9_000_000_000_000,
    edit_at: 0,
    delete_at: 0,
    has_files: False,
  )
}

/// The context with a Mattermost whose channel has these posts. A thread is the
/// posts of it, as Mattermost gives them.
pub fn context(shared: Shared, posts: List(rooms.Post)) -> Context {
  let hub = shared.hub
  let send = fn(channel, text) {
    process.send(hub.sent, Sent(channel, text))
    Ok(Nil)
  }
  let room = mattermost_support.newer(shared.room)
  let context = mattermost_support.with_mattermost(hub, [room], [], send)
  let chat =
    rooms.Rooms(
      channels: fn() {
        process.send(hub.reads, "channels")
        Ok([rooms.Listed(room.id, room.name, room.kind == "P")])
      },
      name: fn() { Ok(bot_name) },
      account: fn(user) {
        Ok(rooms.Account(user, bot: string.starts_with(user, "robot")))
      },
      posts: fn(channel, _) {
        process.send(hub.reads, channel)
        Ok(posts)
      },
      thread: fn(root) {
        process.send(hub.reads, "thread " <> root)
        Ok(
          list.filter(posts, fn(post) {
            post.id == root || post.root_id == root
          }),
        )
      },
      files: fn(post) {
        process.send(hub.reads, "files " <> post)
        Ok([])
      },
    )
  Context(..context, rooms: Some(chat))
}

pub fn pass(shared: Shared, posts: List(rooms.Post)) -> Nil {
  poller.pass(context(shared, posts))
}

/// What the bot wrote, and where.
pub fn sent(shared: Shared) -> List(#(String, String)) {
  mattermost_support.drain(shared.hub.sent)
  |> list.filter(fn(sent) { string.starts_with(sent.channel, shared.room.id) })
  |> list.map(fn(sent) { #(sent.channel, sent.text) })
}

/// Claims until the turn whose message holds `marker` comes.
pub fn claim(shared: Shared, marker: String) -> #(Turn, String) {
  claim_from(shared.hub.context, marker, 100)
}

fn claim_from(context: Context, marker: String, left: Int) -> #(Turn, String) {
  let assert True = left > 0
  let key = support.fresh("claim")
  case support.claim(context, key) {
    #(204, _) -> claim_from(context, marker, left - 1)
    #(status, body) -> {
      assert status == 200
      case string.contains(support.text_of(body, "question"), marker) {
        True -> #(
          Turn(
            support.text_of(body, "turn_id"),
            support.text_of(body, "token"),
            key,
          ),
          body,
        )
        False -> claim_from(context, marker, left - 1)
      }
    }
  }
}

pub fn tools(body: String) -> List(String) {
  let assert Ok(tools) =
    json.parse(body, decode.at(["tools"], decode.list(decode.string)))
  tools
}

/// The messages of the conversation of this person in the thread of `root`.
pub fn entries(
  shared: Shared,
  person: Person,
  root: String,
) -> List(sessions.Entry) {
  case rooms.find_thread(shared.hub.database, shared.room.id, root, person.id) {
    Ok(Some(session_id)) -> {
      let assert Ok(entries) =
        sessions.read_session(shared.hub.context.turns, session_id:)
      entries
    }
    Ok(None) -> []
    Error(_) -> panic as "no thread"
  }
}

pub fn session(shared: Shared, person: Person, root: String) -> String {
  let assert Ok(Some(id)) =
    rooms.find_thread(shared.hub.database, shared.room.id, root, person.id)
  id
}
