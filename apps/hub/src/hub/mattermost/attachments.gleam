//// Files between a direct channel and the conversation behind it: what a person
//// attached to a post, and what the agent handed over during a turn.

import files
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context, type Mattermost}
import hub/file_api
import hub/mattermost/log
import mattermost.{type File, type Message, type Post}

/// How long a post waits for a file that Mattermost does not give or that we
/// cannot keep now. The later posts of its channel wait too, and one of them may
/// answer a confirmation.
const patience_ms = 300_000

/// What became of the files of a post.
pub type Received {
  /// The message with a line for each file.
  Received(text: String)
  /// The post cannot be a message, and why in words for the person.
  Refused(reason: String)
}

type Trouble {
  Refuse(reason: String)
  /// A later pass may have more luck.
  Later(log.Postponed)
}

/// Keeps the files of a post in its conversation. A repeat keeps nothing twice,
/// and an error leaves the post for a later pass.
pub fn receive(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: String,
) -> Result(Received, log.Postponed) {
  let received = case post.files, access.sandbox(context) {
    [], _ -> Ok(post.message)
    _, None -> Error(Refuse("the agent has no sandbox here to open files."))
    attached, Some(_) -> {
      // Before the first fetch: Mattermost may take far larger files.
      let surface = bot.api.surface
      use _ <- result.try(list.try_each(attached, within_limit(surface, _)))
      list.try_map(attached, keep(context, bot, post, session_id, person, _))
      |> result.map(file_api.with_files(post.message, _))
    }
  }
  case received {
    Ok(text) -> Ok(Received(text))
    Error(Refuse(reason:)) -> Ok(Refused(reason))
    Error(Later(postponed)) -> Error(postponed)
  }
}

fn within_limit(
  surface: mattermost.Surface,
  file: File,
) -> Result(Nil, Trouble) {
  case file.bytes > files.byte_limit {
    True -> Error(refuse(surface, file, "is over 10 MB"))
    False -> Ok(Nil)
  }
}

/// The name is the text of whoever made the file.
fn refuse(surface: mattermost.Surface, file: File, why: String) -> Trouble {
  Refuse("a file " <> why <> ".\n" <> mattermost.code_block(surface, file.name))
}

fn keep(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: String,
  file: File,
) -> Result(files.File, Trouble) {
  let surface = bot.api.surface
  let unreadable = refuse(surface, file, "cannot be read")
  let waited_ms = context.clock.now() * 1000 - post.create_at
  let in_time = fn(trouble, postponed) {
    case waited_ms > patience_ms {
      True -> trouble
      False -> Later(postponed)
    }
  }
  use read <- result.try(case bot.api.file(file.id) {
    // Not every chat says the size of a file before it is fetched.
    Error(failure) if failure == mattermost.over_limit ->
      Error(refuse(surface, file, "is over 10 MB"))
    read -> Ok(read)
  })
  use found <- result.try(
    read
    |> result.map_error(mattermost.api_failure_to_string)
    |> log.failed("a file")
    |> result.map_error(in_time(unreadable, _)),
  )
  use content <- result.try(option.to_result(found, unreadable))
  files.attach(
    context.db,
    context.bucket,
    session_id:,
    person_id: person,
    name: file.name,
    content:,
  )
  |> result.map_error(fn(refusal) {
    case refusal {
      files.TooLarge -> refuse(surface, file, "is over 10 MB")
      files.Empty -> refuse(surface, file, "is empty")
      files.InvalidName -> refuse(surface, file, "has no usable name")
      files.NoRoom ->
        refuse(
          surface,
          file,
          "has no room, because your files take 1 GB: delete some",
        )
      files.TryAgain ->
        in_time(refuse(surface, file, "could not be kept"), log.Waiting)
      files.Failed(_) -> {
        let _ = log.failed(Error(refusal), "a file")
        refuse(surface, file, "could not be kept")
      }
    }
  })
}

/// Posts the files that the agent handed over in the turn, after its answer. It
/// is one attempt: a file that does not get there is named, and it stays in the
/// conversation. `allowed` is asked before each post, since an upload takes time.
pub fn send(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
  allowed: fn() -> Bool,
) -> Nil {
  let given =
    files.list(context.db, session_id: message.session_id)
    |> log.failed("the files of a session")
    |> result.unwrap([])
    |> list.filter(fn(file) { file.turn_id == Some(turn_id) })
  let post = fn(text, ids) {
    case allowed() {
      True ->
        bot.api.send(message.channel_id, text, ids)
        |> result.map_error(mattermost.api_failure_to_string)
      False -> Error("the account is no longer theirs")
    }
    |> log.failed("the files of a result")
  }
  let missing =
    list.sized_chunk(given, mattermost.post_files)
    |> list.flat_map(fn(chunk) {
      let #(ids, missing) =
        list.map(chunk, upload(context, bot, message, _))
        |> result.partition
      // `partition` turns the order around.
      let posted = ids == [] || post("", list.reverse(ids)) == Ok(Nil)
      case posted {
        True -> list.reverse(missing) |> list.map(fn(file) { file.name })
        False -> list.map(chunk, fn(file) { file.name })
      }
    })
  let _ = case missing {
    [] -> Ok(Nil)
    _ ->
      post(
        "Files that could not be posted here. They are in the conversation"
          <> " `"
          <> mattermost.conversation(bot.api.surface)
          <> "` of Kumonren:\n"
          <> mattermost.code_block(bot.api.surface, string.join(missing, "\n")),
        [],
      )
  }
  Nil
}

/// A file that did not get to Mattermost.
type NotUploaded {
  NotUploaded(name: String)
}

/// What a post takes.
fn upload(
  context: Context,
  bot: Mattermost,
  message: Message,
  file: files.File,
) -> Result(mattermost.Upload, NotUploaded) {
  let missing = NotUploaded(name: file.name)
  use found <- result.try(
    files.read(
      context.db,
      context.bucket,
      session_id: message.session_id,
      file_id: file.id,
    )
    |> log.failed("a file")
    |> result.replace_error(missing),
  )
  use whole <- result.try(option.to_result(found, missing))
  bot.api.upload(message.channel_id, whole.name, whole.content)
  |> result.map_error(mattermost.api_failure_to_string)
  |> log.failed("a file")
  |> result.replace_error(missing)
}
