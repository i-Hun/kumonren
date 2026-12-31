//// A team whose chat channel the bot is in, a member with a direct channel of
//// their own, and a chat that records what goes out. For thread destinations.

import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/http.{Delete, Get, Post}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/conversation_list_support as public
import hub/mattermost/delivery
import hub/mattermost_support
import hub/support
import hub/team_board_support.{type World} as board
import hub/trigger_loop
import mattermost
import mattermost_rooms as rooms
import people.{type Person, Person}
import sessions
import triggers
import wisp/simulate

pub type Out {
  Said(channel: String, text: String, files: List(String))
  Uploaded(channel: String, name: String)
}

pub type Setup {
  Setup(
    world: World,
    context: Context,
    out: Subject(Out),
    room: String,
    /// The direct channel of Bo.
    direct: String,
    admin: Person,
  )
}

/// Run by the chat before it answers: a test revokes something there.
pub type During =
  fn(Out) -> Result(Nil, mattermost.ApiFailure)

pub fn quiet(_: Out) -> Result(Nil, mattermost.ApiFailure) {
  Ok(Nil)
}

pub fn with_setup(run: fn(Setup) -> Nil) -> Nil {
  use world <- board.with_world
  let room = support.fresh("room")
  let assert Ok(Nil) =
    rooms.see(world.database, mattermost.on_mattermost, [
      rooms.Listed(room, "ops", False),
    ])
  let store = mattermost.postgres(world.database, mattermost.on_mattermost)
  let account = support.fresh("account")
  let direct = support.fresh("direct")
  let assert Ok(code) = mattermost.issue_code(store, world.bo.id)
  let assert Ok(Some(_)) = mattermost.link(store, code, account)
  let assert Ok(Nil) =
    mattermost.accepted(
      store,
      support.fresh("hello"),
      direct,
      account,
      world.bo.id,
      support.fresh("session"),
      1,
    )
  let assert Ok(pending) = mattermost.pending(store)
  list.each(pending, fn(post) {
    let assert Ok(Nil) = mattermost.done(store, post.post_id)
  })
  let out = process.new_subject()
  let context = chat(world.context, out, quiet)
  let admin = Person(..people.local_user, id: world.admin)
  run(Setup(world:, context:, out:, room:, direct:, admin:))
}

/// The context with a chat that records what goes out.
pub fn chat(context: Context, out: Subject(Out), during: During) -> Context {
  let store = mattermost.postgres(context.database, mattermost.on_mattermost)
  let api =
    mattermost.Api(
      surface: mattermost.on_mattermost,
      me: fn() { Ok(mattermost_support.bot) },
      channels: fn() { Ok([]) },
      posts: fn(_, _) { Ok([]) },
      send: fn(channel, text, files) {
        let said = Said(channel, text, list.map(files, id_of))
        process.send(out, said)
        during(said)
      },
      file: fn(_) { Ok(None) },
      upload: fn(channel, name, _) {
        let uploaded = Uploaded(channel, name)
        process.send(out, uploaded)
        case during(uploaded) {
          Ok(Nil) -> Ok(mattermost.Stored(name))
          Error(failure) -> Error(failure)
        }
      },
    )
  Context(..context, chats: [Mattermost(store:, api:)])
}

fn id_of(file: mattermost.Attachment) -> String {
  case file {
    mattermost.Stored(id) -> id
    mattermost.Held(name:, ..) -> name
    mattermost.Button(label:, ..) -> label
  }
}

pub fn address(setup: Setup, root: String) -> String {
  rooms.address(setup.room, root)
}

/// What went to this room or to the direct channel of Bo since the last look.
pub fn sent(setup: Setup) -> List(Out) {
  mattermost_support.drain(setup.out)
  |> list.filter(fn(out) {
    out.channel == setup.direct || string.starts_with(out.channel, setup.room)
  })
}

pub fn texts(out: List(Out)) -> String {
  list.map(out, fn(one) {
    case one {
      Said(text:, files:, ..) -> text <> string.join(files, ",")
      Uploaded(name:, ..) -> name
    }
  })
  |> string.join("\n")
}

pub fn add_as(
  setup: Setup,
  person: Person,
  thread: String,
  team: String,
) -> #(Int, String) {
  add_in(setup, person, setup.room, thread, team)
}

pub fn add_in(
  setup: Setup,
  person: Person,
  channel: String,
  thread: String,
  team: String,
) -> #(Int, String) {
  let body =
    simulate.json_body(
      simulate.request(Post, "/"),
      json.object([
        #("channel", json.string(channel)),
        #("thread", json.string(thread)),
        #("team", json.string(team)),
      ]),
    )
  public.call(setup.context, person, Post, "thread-destinations", [], body)
}

/// The id of a new destination of the team of the world.
pub fn destination(setup: Setup, thread: String) -> String {
  let assert #(200, body) = add_as(setup, setup.admin, thread, setup.world.team)
  board.text(body, ["id"])
}

pub fn listed(
  setup: Setup,
  person: Person,
  team: option.Option(String),
) -> #(Int, String) {
  let get = simulate.request(Get, "/")
  let get = case team {
    None -> get
    Some(team) -> request.set_query(get, [#("team", team)])
  }
  public.call(setup.context, person, Get, "thread-destinations", [], get)
}

pub fn remove(setup: Setup, id: String) -> Nil {
  let assert #(204, _) =
    public.call(
      setup.context,
      setup.admin,
      Delete,
      "thread-destinations/{id}",
      [id],
      simulate.request(Delete, "/"),
    )
  Nil
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

fn later() -> String {
  timestamp.from_unix_seconds(now() + 3600)
  |> timestamp.to_rfc3339(calendar.utc_offset)
}

/// Bo asks for a run of the team that posts to a destination.
pub fn schedule(
  setup: Setup,
  prompt: String,
  extra: List(#(String, Json)),
) -> #(Int, String) {
  let body =
    simulate.json_body(
      simulate.request(Post, "/"),
      json.object([
        #("name", json.string("Morning report")),
        #("prompt", json.string(prompt)),
        #("at", json.string(later())),
        ..extra
      ]),
    )
  public.call(setup.context, setup.world.bo, Post, "triggers", [], body)
}

pub fn posting(setup: Setup, destination: String) -> List(#(String, Json)) {
  [
    #("team", json.string(setup.world.team)),
    #("report", json.string("chat")),
    #("destination", json.string(destination)),
  ]
}

/// Bo asks for a report that is posted only when there is news.
pub fn quietly(setup: Setup, destination: String) -> List(#(String, Json)) {
  list.key_set(
    posting(setup, destination),
    "report",
    json.string("chat_if_news"),
  )
}

/// Admits the runs that wait now.
pub fn run_due(setup: Setup) -> Nil {
  trigger_loop.pass(setup.context, now: now())
}

/// Admits what is due in an hour.
pub fn run_later(setup: Setup) -> Nil {
  trigger_loop.pass(setup.context, now: now() + 3601)
}

/// The same setup with a chat that does `during` at each call.
pub fn with_chat(setup: Setup, during: During) -> Setup {
  Setup(..setup, context: chat(setup.context, setup.out, during))
}

/// A destination of another team in the same channel.
pub fn other_team(setup: Setup) -> String {
  let team =
    company_people.team_of(
      setup.world.database,
      setup.world.admin,
      setup.world.bo.id,
    )
  let assert #(200, body) = add_as(setup, setup.admin, "sibling", team)
  board.text(body, ["id"])
}

/// A due run of a schedule that posts there; its id and its prompt.
pub fn fired(setup: Setup, destination: String) -> #(String, String) {
  let prompt = support.fresh("what is new")
  let assert #(200, body) = schedule(setup, prompt, posting(setup, destination))
  run_later(setup)
  #(board.text(body, ["id"]), prompt)
}

/// The engine answers, after it handed over these files.
pub fn answer(
  setup: Setup,
  prompt: String,
  text: String,
  files: List(String),
) -> Nil {
  let context = setup.context
  let #(turn, _) = board.engine_takes(setup.world, prompt)
  list.each(files, fn(name) {
    let assert #(200, _) =
      support.call(context, turn, turn.token, "files", support.fresh("call"), [
        #("action", json.string("send")),
        #("name", json.string(name)),
        #("content", json.string(bit_array.base64_encode(<<name:utf8>>, True))),
      ])
  })
  let assert Ok(_) =
    sessions.complete_turn(
      context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: json.object([#("text", json.string(text))]) |> json.to_string,
      private_draft: "PRIVATE-DRAFT",
    )
  Nil
}

pub fn deliver(context: Context) -> Nil {
  let assert [bot] = context.chats
  delivery.deliver(context, bot, fn() { True })
}

pub fn delivery_of(
  setup: Setup,
  id: String,
) -> option.Option(triggers.Delivery) {
  let assert Ok([past]) =
    triggers.history(setup.context.database, person_id: setup.world.bo.id, id:)
  past.delivery
}
