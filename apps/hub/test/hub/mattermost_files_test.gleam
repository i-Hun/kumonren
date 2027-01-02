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
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Hub}
import hub/support
import identity
import mattermost
import pog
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
  file: Result(Option(BitArray), mattermost.ApiFailure),
  takes: fn(String) -> Bool,
) -> List(Seen) {
  use context, _ <- passing(hub, person, posts, file, takes)
  poller.pass(context)
}

fn passing(
  hub: Hub,
  person: Person,
  posts: List(mattermost.Post),
  file: Result(Option(BitArray), mattermost.ApiFailure),
  takes: fn(String) -> Bool,
  run: fn(Context, context.Mattermost) -> Nil,
) -> List(Seen) {
  let seen: Subject(Seen) = process.new_subject()
  let own = person.channel.id
  let api =
    mattermost.Api(
      surface: mattermost.on_mattermost,
      me: fn() { Ok(mattermost_support.bot) },
      channels: fn() { Ok([mattermost_support.newer(person.channel)]) },
      posts: fn(_, _) { Ok(posts) },
      send: fn(channel, text, files) {
        // A test that left a result waiting has a channel of its own.
        case channel == own {
          True -> process.send(seen, Said(text, list.map(files, id_of)))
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
            Ok(mattermost.Stored(name))
          }
          False -> Error(mattermost.refused(413))
        }
      },
    )
  let bot = Mattermost(store: hub.store, api:)
  run(Context(..hub.context, chats: [bot]), bot)
  mattermost_support.drain(seen)
}

fn id_of(file: mattermost.Attachment) -> String {
  case file {
    mattermost.Stored(id:) -> id
    mattermost.Held(name:, ..) -> name
    mattermost.Button(label:, ..) -> label
  }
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
  let assert Ok(kept) = files.list(hub.database, session_id:)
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
    Context(..hub.context, accept_with_choice: fn(_, _, _, _, _) {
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

pub fn an_attachment_never_supplies_a_model_or_the_directive_newline_test() -> Nil {
  use hub <- with_hub
  let hub = mattermost_support.with_models(hub)
  let person = mattermost_support.linked(hub)
  let file = mattermost.File("f1", "model: studio", 6)
  list.each(["model: studio\n", "model: missing\nRead"], fn(message) {
    let post = with_files(person, message, [file])
    let assert [Said(text, [])] =
      pass(hub, person, [post], Error(mattermost.refused(500)), everything)
    assert string.contains(text, "Not accepted:")
    assert mattermost.is_handled(hub.store, post.id) == Ok(True)
    assert kept(hub, person) == []
    assert mattermost_support.entries(hub, person) == []
  })
  // Without a directive the first model serves, whatever a file is called.
  let post = with_files(person, "", [file])
  assert pass(hub, person, [post], Ok(Some(content)), everything)
    == [Fetched("f1")]
  let id = mattermost_support.session(hub, person)
  assert sessions.session_model(hub.database, session_id: id)
    == Ok(Some(support.model))
}

pub fn the_choice_precedes_the_text_and_files_of_a_post_test() -> Nil {
  use hub <- with_hub
  let hub = mattermost_support.with_models(hub)
  let person = mattermost_support.linked(hub)
  let post =
    with_files(person, "model: studio\nRead", [
      mattermost.File("f1", "a.csv", 6),
    ])
  assert pass(hub, person, [post], Ok(Some(content)), everything)
    == [Fetched("f1")]
  let assert [entry] = mattermost_support.entries(hub, person)
  let assert [file] = kept(hub, person)
  assert entry.text
    == "Read\n\n[attached file " <> file.id <> ": a.csv, 6 bytes]"
  let id = mattermost_support.session(hub, person)
  assert sessions.session_model(hub.database, session_id: id)
    == Ok(Some("studio"))
  let change =
    with_files(person, "model: " <> support.model <> "\nRead", post.files)
  let assert [Said(text, [])] =
    pass(hub, person, [change], Error(mattermost.refused(500)), everything)
  assert string.contains(text, "cannot change")
  let follow = with_files(person, "", [mattermost.File("f2", "b.csv", 6)])
  assert pass(hub, person, [follow], Ok(Some(content)), everything)
    == [Fetched("f2")]
  let assert [_, second] = mattermost_support.entries(hub, person)
  assert string.starts_with(second.text, "[attached file ")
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
  use #(content, reason) <- list.each([
    #(None, "cannot be read"),
    #(Some(<<>>), "is empty"),
  ])
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "Read", [mattermost.File("f1", "a.csv", 6)])
  let assert [Fetched("f1"), Said(text:, files: [])] =
    pass(hub, person, [post], Ok(content), everything)
  // The name could be a link: it is shown as it is.
  assert string.contains(text, reason <> ".\n```\na.csv\n```")
  assert mattermost_support.entries(hub, person) == []
  assert mattermost.is_handled(hub.store, post.id) == Ok(True)
}

pub fn a_file_over_the_limit_is_known_before_any_is_kept_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let post =
    with_files(person, "Read", [
      mattermost.File("f1", "a.csv", 6),
      mattermost.File("f2", "b.zip", files.byte_limit + 1),
    ])
  let assert [Said(text:, files: [])] =
    pass(hub, person, [post], Ok(Some(content)), everything)
  assert string.contains(text, "is over 10 MB.\n```\nb.zip\n```")
  assert kept(hub, person) == []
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

/// It waits, but not for ever: the later posts of the channel wait with it.
pub fn a_file_that_cannot_be_fetched_now_keeps_the_post_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "Read", [mattermost.File("f1", "a.csv", 6)])
  let at = fn(seconds) {
    let clock = identity.clock(now: fn() { post.create_at / 1000 + seconds })
    let context = Context(..hub.context, clock:)
    pass(
      Hub(..hub, context:),
      person,
      [post],
      Error(mattermost.refused(500)),
      everything,
    )
  }
  assert at(300) == [Fetched("f1")]
  assert mattermost.is_handled(hub.store, post.id) == Ok(False)
  let assert [Fetched("f1"), Said(text:, files: [])] = at(301)
  assert string.contains(text, "cannot be read")
  assert mattermost.is_handled(hub.store, post.id) == Ok(True)
}

/// The next post may be a yes that somebody waits for.
pub fn a_bucket_that_is_away_keeps_the_post_no_longer_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let post = with_files(person, "Read", [mattermost.File("f1", "a.csv", 6)])
  let bucket = support.configuration().bucket
  let at = fn(seconds) {
    let clock = identity.clock(now: fn() { post.create_at / 1000 + seconds })
    let context = Context(..hub.context, clock:, bucket:)
    pass(Hub(..hub, context:), person, [post], Ok(Some(content)), everything)
  }
  assert at(300) == [Fetched("f1")]
  let assert [Fetched("f1"), Said(text:, files: [])] = at(301)
  assert string.contains(text, "could not be kept")
  assert mattermost.is_handled(hub.store, post.id) == Ok(True)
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

pub fn the_files_of_a_turn_follow_its_answer_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 11)
  let #(posts, uploads) =
    pass(hub, person, [], Ok(None), everything)
    |> list.partition(is_post)
  let channel = person.channel.id
  let names = list.map(kept(hub, person), fn(file) { file.name })
  assert list.length(names) == 11
  assert uploads
    == list.map(names, fn(name) { Uploaded(channel, name, content) })
  // A post takes ten files.
  let assert [Said(text:, files: []), Said("", first), Said("", rest)] = posts
  assert string.contains(text, "the answer")
  assert list.append(first, rest) == names
  assert list.length(first) == mattermost.post_files

  // Those of an earlier turn do not come again.
  answered(hub, person, 0)
  let assert [Said(files: [], ..)] = pass(hub, person, [], Ok(None), everything)
  Nil
}

/// The next hub goes on with the files, and does not say the answer again.
pub fn files_come_after_a_hub_that_died_between_them_and_the_answer_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 1)
  let dies = fn(_) { panic as "the hub dies" }
  let pid =
    process.spawn_unlinked(fn() {
      use context, bot <- passing(hub, person, [], Ok(None), dies)
      // The lease of the dead pass runs out before the next one.
      poller.pass_as(context, bot, "dead", lease_ms: 1)
    })
  let monitor = process.monitor(pid)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(20_000)
  process.sleep(10)
  let assert [Uploaded(..), Said("", ["0.csv"])] =
    pass(hub, person, [], Ok(None), everything)
  assert pass(hub, person, [], Ok(None), everything) == []
}

pub fn files_come_after_a_list_of_them_that_could_not_be_read_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 1)
  let rename = fn(from, to) {
    let assert Ok(_) =
      pog.query("alter table files." <> from <> " rename to " <> to)
      |> pog.execute(hub.database)
    Nil
  }
  let assert [Said(text:, files: [])] = {
    use context, bot <- passing(hub, person, [], Ok(None), everything)
    let send = fn(channel, text, files) {
      rename("file", "hidden_file")
      bot.api.send(channel, text, files)
    }
    let api = mattermost.Api(..bot.api, send:)
    poller.pass(Context(..context, chats: [Mattermost(..bot, api:)]))
    rename("hidden_file", "file")
  }
  assert string.contains(text, "the answer")
  let assert [Uploaded(..), Said("", ["0.csv"])] =
    pass(hub, person, [], Ok(None), everything)
  assert pass(hub, person, [], Ok(None), everything) == []
}

fn is_post(seen: Seen) -> Bool {
  case seen {
    Said(..) -> True
    Fetched(_) | Uploaded(..) -> False
  }
}

/// Its limit for a file may be lower than ours. The answer is there already and
/// does not come again.
pub fn a_file_that_mattermost_refuses_is_named_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 2)
  let takes = fn(name) { name != "0.csv" }
  let assert [
    Said(text: answer, files: []),
    Uploaded(..),
    Said("", ["1.csv"]),
    Said(text: note, files: []),
  ] = pass(hub, person, [], Ok(None), takes)
  assert string.contains(answer, "the answer")
  assert string.contains(note, "could not be posted")
  assert string.contains(note, "0.csv")
  assert pass(hub, person, [], Ok(None), takes) == []
}

/// An upload takes time, and the account may change hands meanwhile.
pub fn files_stop_when_the_account_is_unlinked_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  answered(hub, person, 1)
  let takes = fn(_) {
    let assert Ok(Nil) = mattermost.unlink(hub.store, person.id)
    True
  }
  let assert [Said(..), Uploaded(..)] = pass(hub, person, [], Ok(None), takes)
  Nil
}

/// A chat cannot put a file into the box of the person.
pub fn an_undo_names_the_files_to_attach_again_test() -> Nil {
  use hub <- with_hub
  let person = mattermost_support.linked(hub)
  let text = support.fresh("read")
  let post = with_files(person, text, [mattermost.File("f1", "a.csv", 6)])
  let _ = pass(hub, person, [post], Ok(Some(content)), everything)
  let assert [entry] = mattermost_support.entries(hub, person)
  mattermost_support.finish(hub, mattermost_support.claim(hub, entry.text))
  let undo = mattermost_support.post(person, "undo")
  let said =
    pass(hub, person, [undo], Ok(None), everything)
    |> list.filter_map(fn(seen) {
      case seen {
        Said(text:, ..) -> Ok(text)
        Fetched(..) | Uploaded(..) -> Error(Nil)
      }
    })
    |> string.join("\n")
  assert string.contains(said, text)
  assert string.contains(said, "Attach these files again")
  assert string.contains(said, "a.csv")
}
