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

/// What became of the files of a post.
pub type Received {
  /// The message with a line for each file.
  Received(text: String)
  /// The post cannot be a message, and why in words for the person.
  Refused(reason: String)
}

/// Keeps the files of a post in its conversation. A repeat keeps nothing twice,
/// and an error leaves the post for a later pass.
pub fn receive(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: String,
) -> Result(Received, Nil) {
  case post.files, access.sandbox(context) {
    [], _ -> Ok(Received(post.message))
    _, None -> Ok(Refused("the agent has no sandbox here to open files."))
    attached, Some(_) -> {
      use kept <- result.map(
        list.try_map(attached, keep(context, bot, session_id, person, _)),
      )
      case result.all(kept) {
        Ok(kept) -> Received(file_api.with_files(post.message, kept))
        Error(reason) -> Refused(reason)
      }
    }
  }
}

fn keep(
  context: Context,
  bot: Mattermost,
  session_id: String,
  person: String,
  file: File,
) -> Result(Result(files.File, String), Nil) {
  let refused = fn(reason) { Ok(Error("the file " <> file.name <> reason)) }
  // Checked before the fetch: Mattermost may take far larger files.
  case file.bytes > files.byte_limit {
    True -> refused(" is over 10 MB.")
    False -> {
      use found <- result.try(bot.api.file(file.id) |> log.failed("a file"))
      case found {
        None -> refused(" cannot be read.")
        Some(content) -> {
          let kept =
            files.attach(
              context.db,
              session_id:,
              person_id: person,
              name: file.name,
              content:,
            )
          case kept {
            Ok(kept) -> Ok(Ok(kept))
            Error(files.TooLarge) -> refused(" is over 10 MB.")
            Error(files.Empty) -> refused(" is empty.")
            Error(files.InvalidName) -> refused(" has no usable name.")
            Error(files.NoRoom) ->
              refused(" has no room: your files take 1 GB. Delete some.")
            Error(files.TryAgain) | Error(files.Failed(_)) ->
              log.failed(Error(kept), "a file")
          }
        }
      }
    }
  }
}

/// Posts a result with the files that the agent handed over in the turn. A file
/// that Mattermost does not take is named instead: the person must get the
/// answer in any case.
pub fn send(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
  text: String,
) -> Result(Nil, Nil) {
  use known <- result.try(
    files.list(context.db, session_id: message.session_id)
    |> log.failed("the files of a session"),
  )
  // `partition` turns the order around once more.
  let #(posted, missing) =
    list.reverse(known)
    |> list.filter(fn(file) { file.turn_id == Some(turn_id) })
    |> list.map(upload(context, bot, message, _))
    |> result.partition
  let note = case missing {
    [] -> ""
    _ ->
      "Files that could not be posted here. They are in the conversation"
      <> " `mattermost` of Kumoren:\n"
      <> mattermost.code_block(string.join(missing, "\n"))
      <> "\n"
  }
  let say = fn(text, ids) {
    bot.api.send(message.channel_id, text, ids) |> log.failed("a result")
  }
  let text = mattermost.limit(note <> text)
  case list.sized_chunk(posted, mattermost.post_files) {
    [] -> say(text, [])
    [first, ..rest] -> {
      use Nil <- result.try(say(text, first))
      list.try_each(rest, say("", _))
    }
  }
}

/// The id that a post takes, or the name of a file that has none.
fn upload(
  context: Context,
  bot: Mattermost,
  message: Message,
  file: files.File,
) -> Result(String, String) {
  let id = {
    use found <- result.try(
      files.read(context.db, session_id: message.session_id, file_id: file.id)
      |> log.failed("a file"),
    )
    use whole <- result.try(option.to_result(found, Nil))
    bot.api.upload(message.channel_id, whole.name, whole.content)
    |> log.failed("a file")
  }
  result.replace_error(id, file.name)
}
