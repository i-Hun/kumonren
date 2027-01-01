//// Files between a direct channel and the conversation behind it: what a person
//// attached to a post, and what the agent handed over during a turn.

import files
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context, type Mattermost}
import hub/file_api
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import mattermost.{type File, type Message, type Post}
import people.{type Language, English, Russian}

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
  person: Recipient,
) -> Result(Received, log.Postponed) {
  let received = case post.files, access.sandbox(context) {
    [], _ -> Ok(post.message)
    _, None ->
      Error(
        Refuse(recipient.say(
          person.language,
          "the agent has no sandbox here to open files.",
          "у агента нет песочницы для открытия файлов.",
        )),
      )
    attached, Some(_) -> {
      // Before the first fetch: Mattermost may take far larger files.
      let surface = bot.api.surface
      use _ <- result.try(
        list.try_each(attached, within_limit(surface, person.language, _)),
      )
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
  language: Language,
  file: File,
) -> Result(Nil, Trouble) {
  case file.bytes > files.byte_limit {
    True -> Error(too_large(surface, file, language))
    False -> Ok(Nil)
  }
}

fn too_large(
  surface: mattermost.Surface,
  file: File,
  language: Language,
) -> Trouble {
  refuse(
    surface,
    file,
    recipient.say(
      language,
      "a file is over 10 MB",
      "размер файла превышает 10 МБ",
    ),
  )
}

/// The name is the text of whoever made the file.
fn refuse(surface: mattermost.Surface, file: File, why: String) -> Trouble {
  Refuse(why <> ".\n" <> mattermost.code_block(surface, file.name))
}

fn keep(
  context: Context,
  bot: Mattermost,
  post: Post,
  session_id: String,
  person: Recipient,
  file: File,
) -> Result(files.File, Trouble) {
  let surface = bot.api.surface
  let explain = fn(en, ru) {
    refuse(surface, file, recipient.say(person.language, en, ru))
  }
  let unreadable = explain("a file cannot be read", "не удалось прочитать файл")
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
      Error(too_large(surface, file, person.language))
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
    context.database,
    context.bucket,
    session_id:,
    person_id: person.id,
    name: file.name,
    content:,
  )
  |> result.map_error(fn(refusal) {
    case refusal {
      files.TooLarge -> too_large(surface, file, person.language)
      files.Empty -> explain("a file is empty", "файл пуст")
      files.InvalidName ->
        explain("a file has no usable name", "недопустимое имя файла")
      files.NoRoom ->
        explain(
          "a file has no room, because your files take 1 GB: delete some",
          "ваши файлы уже занимают 1 ГБ. Удалите часть файлов, чтобы освободить место",
        )
      files.TryAgain | files.Failed(_) -> {
        let unsaved =
          explain("a file could not be kept", "не удалось сохранить файл")
        case refusal == files.TryAgain {
          True -> in_time(unsaved, log.Waiting)
          False -> {
            let _ = log.failed(Error(refusal), "a file")
            unsaved
          }
        }
      }
    }
  })
}

/// Posts the files that the agent handed over in the turn, after its answer. A
/// list that cannot be read leaves them for a later pass. Each file is tried
/// once: one that does not get there is named, and it stays in the conversation.
/// `allowed` is asked before each call, since an upload takes time.
pub fn send(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
  language: Language,
  allowed: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use given <- result.map(of_turn(context, message, turn_id))
  let missing = post_files(context, bot, message, given, allowed)
  let _ = case missing {
    [] -> Ok(Nil)
    _ -> {
      let name = mattermost.conversation(bot.api.surface)
      let note = case language {
        English ->
          "Files that could not be posted here. They are in the conversation `"
          <> name
          <> "` of Kumonren:\n"
        Russian ->
          "Не удалось отправить эти файлы в чат. Они доступны в беседе `"
          <> name
          <> "` в Kumonren:\n"
      }
      post(
        bot,
        message,
        allowed,
        note
          <> mattermost.code_block(bot.api.surface, string.join(missing, "\n")),
        [],
      )
    }
  }
  Nil
}

/// The files that the agent handed over in the turn.
pub fn of_turn(
  context: Context,
  message: Message,
  turn_id: String,
) -> Result(List(files.File), log.Postponed) {
  files.list(context.database, session_id: message.session_id)
  |> log.failed("the files of a session")
  |> result.map(list.filter(_, fn(file) { file.turn_id == Some(turn_id) }))
}

/// `send` without the note: the names of the files that did not get there.
pub fn post_files(
  context: Context,
  bot: Mattermost,
  message: Message,
  given: List(files.File),
  allowed: fn() -> Bool,
) -> List(String) {
  list.sized_chunk(given, mattermost.post_files)
  |> list.flat_map(fn(chunk) {
    let #(ids, missing) =
      list.map(chunk, upload(context, bot, message, _, allowed))
      |> result.partition
    // `partition` turns the order around.
    let posted =
      ids == [] || post(bot, message, allowed, "", list.reverse(ids)) == Ok(Nil)
    case posted {
      True -> list.reverse(missing) |> list.map(fn(file) { file.name })
      False -> list.map(chunk, fn(file) { file.name })
    }
  })
}

fn post(
  bot: Mattermost,
  message: Message,
  allowed: fn() -> Bool,
  text: String,
  ids: List(mattermost.Attachment),
) -> Result(Nil, log.Postponed) {
  case allowed() {
    True ->
      bot.api.send(message.channel_id, text, ids)
      |> result.map_error(mattermost.api_failure_to_string)
    False -> Error("the output may not go there any more")
  }
  |> log.failed("the files of a result")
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
  allowed: fn() -> Bool,
) -> Result(mattermost.Attachment, NotUploaded) {
  let missing = NotUploaded(name: file.name)
  use found <- result.try(
    files.read(
      context.database,
      context.bucket,
      session_id: message.session_id,
      file_id: file.id,
    )
    |> log.failed("a file")
    |> result.replace_error(missing),
  )
  use whole <- result.try(option.to_result(found, missing))
  use <- bool.guard(!allowed(), Error(missing))
  bot.api.upload(message.channel_id, whole.name, whole.content)
  |> result.map_error(mattermost.api_failure_to_string)
  |> log.failed("a file")
  |> result.replace_error(missing)
}
