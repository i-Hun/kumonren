//// Files in the direct channel of the bot, on a real PostgreSQL: a synthetic
//// Mattermost gives and takes their bytes.

import files
import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Hub}
import hub/support
import mattermost
import sessions

const content = <<"a;b\n":utf8, 0, 255>>

/// What the bot did, in its order.
type Seen {
  Fetched(id: String)
  Uploaded(channel: String, name: String, content: BitArray)
  Said(text: String, files: List(String))
}

fn with_hub(run: fn(Hub) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let context = support.in_sandbox(hub.context, support.fresh("box"))
  run(Hub(..hub, context:))
}

/// One pass, and what the bot did in the channel of this person. An upload gets
/// its name as the id.
fn pass(
  hub: Hub,
  person: Person,
  posts: List(mattermost.Post),
  file: Result(Option(BitArray), String),
  takes: fn(String) -> Bool,
) -> List(Seen) {
  let seen: Subject(Seen) = process.new_subject()
  let own = person.channel.id
  let api =
    mattermost.Api(
      me: fn() { Ok(mattermost_support.bot) },
      channels: fn() { Ok([mattermost_support.newer(person.channel)]) },
      posts: fn(_, _) { Ok(posts) },
      send: fn(channel, text, files) {
        // A test that left a result waiting has a channel of its own.
        case channel == own {
          True -> process.send(seen, Said(text, files))
          False -> Nil
        }
        Ok(Nil)
      },
      file: fn(id) {
        process.send(seen, Fetched(id))
        file
      },
      upload: fn(channel, name, content) {
        case takes(name) {
          True -> {
            process.send(seen, Uploaded(channel, name, content))
            Ok(name)
          }
          False -> Error("status 413")
        }
      },
    )
  let bot = Mattermost(store: hub.store, api:)
  poller.pass(Context(..hub.context, mattermost: Some(bot)))
  mattermost_support.drain(seen)
}

fn everything(_name: String) -> Bool {
  True
}

fn with_files(
  person: Person,
  text: String,
  files: List(mattermost.File),
) -> mattermost.Post {
  mattermost.Post(..mattermost_support.post(person, text), files:)
}

fn kept(hub: Hub, person: Person) -> List(files.File) {
  let session_id = mattermost_support.session(hub, person)
  let assert Ok(kept) = files.list(hub.db, session_id:)
  kept
}

pub fn the_files_of_a_post_go_to_the_agent_with_its_text_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let post =
    with_files(person, "What is in them?", [
      mattermost.File("f1", "a.csv", 6),
      mattermost.File("f2", "b.csv", 6),
    ])
  // The files are kept, and then the message is not: the post comes again.
  let busy =
    Context(..hub.context, accept_message: fn(_, _, _, _) {
      Error(sessions.TryAgain)
    })
  let busy = Hub(..hub, context: busy)
  let fetched = [Fetched("f1"), Fetched("f2")]
  assert pass(busy, person, [post], Ok(Some(content)), everything) == fetched
  assert pass(hub, person, [post], Ok(Some(content)), everything) == fetched

  let found = kept(hub, person)
  assert list.map(found, fn(file) { #(file.name, file.bytes, file.turn_id) })
    == [#("a.csv", 6, None), #("b.csv", 6, None)]
  let assert [entry] = mattermost_support.entries(hub, person)
  let lines =
    list.map(found, fn(file) {
      "\n[attached file " <> file.id <> ": " <> file.name <> ", 6 bytes]"
    })
  assert entry.text == "What is in them?\n" <> string.concat(lines)
}

pub fn a_post_may_be_a_file_and_nothing_else_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "", [mattermost.File("f1", "a.csv", 6)])
  assert pass(hub, person, [post], Ok(Some(content)), everything)
    == [Fetched("f1")]
  let assert [entry] = mattermost_support.entries(hub, person)
  assert string.starts_with(entry.text, "[attached file ")
}

/// The person hears why, and the post does not stop the later ones.
pub fn a_file_that_cannot_be_kept_refuses_the_post_test() -> Nil {
  use hub <- with_hub
  use #(bytes, file, reason) <- list.each([
    #(files.byte_limit + 1, Ok(Some(content)), "a.csv is over 10 MB"),
    #(6, Ok(None), "a.csv cannot be read"),
    #(0, Ok(Some(<<>>)), "a.csv is empty"),
  ])
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "Read", [mattermost.File("f1", "a.csv", bytes)])
  let seen = pass(hub, person, [post], file, everything)
  // A file over the limit is not even fetched.
  assert list.contains(seen, Fetched("f1")) == { bytes <= files.byte_limit }
  let assert Ok(Said(text:, files: [])) = list.last(seen)
  assert string.contains(text, reason)
  assert mattermost_support.entries(hub, person) == []
  assert mattermost.is_handled(hub.store, post.id) == Ok(True)
}

pub fn without_a_sandbox_a_file_is_refused_test() -> Nil {
  use hub <- with_hub
  let hub = Hub(..hub, context: Context(..hub.context, sandbox: None))
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "Read", [mattermost.File("f1", "a.csv", 6)])
  let assert [Said(text:, files: [])] =
    pass(hub, person, [post], Ok(Some(content)), everything)
  assert string.contains(text, "no sandbox")
}

pub fn a_file_that_cannot_be_fetched_now_keeps_the_post_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "Read", [mattermost.File("f1", "a.csv", 6)])
  assert pass(hub, person, [post], Error("timeout"), everything)
    == [Fetched("f1")]
  assert mattermost.is_handled(hub.store, post.id) == Ok(False)
}

/// A turn of this person that gave so many files and ended.
fn answered(hub: Hub, person: Person, count: Int) -> Nil {
  let text = support.fresh("question")
  let post = mattermost_support.post(person, text)
  let _ = pass(hub, person, [post], Ok(None), everything)
  let turn = mattermost_support.claim(hub, text)
  list.repeat(Nil, count)
  |> list.index_map(fn(_, index) { index })
  |> list.each(fn(index) {
    let assert #(200, _) =
      support.call(hub.context, turn, turn.token, "files", "key", [
        #("action", json.string("send")),
        #("name", json.string("out/" <> int.to_string(index) <> ".csv")),
        #("content", json.string(bit_array.base64_encode(content, True))),
      ])
    Nil
  })
  mattermost_support.finish(hub, turn)
}

pub fn the_files_of_a_turn_come_with_its_answer_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 11)
  let #(uploads, posts) =
    pass(hub, person, [], Ok(None), everything)
    |> list.split(11)
  let names = list.map(kept(hub, person), fn(file) { file.name })
  assert list.length(names) == 11
  let expected = Uploaded(person.channel.id, "0.csv", content)
  assert list.contains(uploads, expected)
  // A post takes ten files.
  let assert [Said(text:, files: first), Said(text: "", files: rest)] = posts
  assert string.contains(text, "the answer")
  assert list.append(first, rest) == names
  assert list.length(first) == mattermost.post_files

  // Those of an earlier turn do not come again.
  answered(hub, person, 0)
  let assert [Said(files: [], ..)] = pass(hub, person, [], Ok(None), everything)
  Nil
}

/// Its limit for a file may be lower than ours. The answer must not wait.
pub fn a_file_that_mattermost_refuses_is_named_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 2)
  let takes = fn(name) { name != "0.csv" }
  let assert [Uploaded(..), Said(text:, files: ["1.csv"])] =
    pass(hub, person, [], Ok(None), takes)
  assert string.contains(text, "could not be posted")
  assert string.contains(text, "0.csv")
  assert string.contains(text, "the answer")
}
