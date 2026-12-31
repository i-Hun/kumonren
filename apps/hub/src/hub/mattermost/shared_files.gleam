//// The text files that the sender attached to their own mention, read for the
//// model in a channel that was opted in. Their text becomes part of the message
//// in the sender's own conversation and is kept there like any message.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/mattermost/shared_input
import mattermost.{type ApiFailure, type File}

const most_files = 3

const most_characters = 20_000

/// UTF-8 takes at most four bytes for a character.
const most_bytes = 80_000

/// Escapes make the JSON of a file longer than its text. This leaves room for
/// the longest request.
const most_line_characters = 23_000

/// As long as a direct channel waits for a file.
const patience_ms = 300_000

/// What became of the files of a mention.
pub type Read {
  /// One JSON object for each file.
  Read(lines: List(String))
  /// The mention cannot be run, and why in words for the person.
  Refused(reason: String)
}

type Trouble {
  Refuse(reason: String)
  /// A later pass may have more luck.
  Later(log.Postponed)
}

type Explain =
  fn(String, String, String) -> Trouble

pub fn read(
  context: Context,
  bot: Mattermost,
  person: Recipient,
  attached: fn() -> Result(List(File), ApiFailure),
  written_ms: Int,
) -> Result(Read, log.Postponed) {
  let waited_ms = context.clock.now() * 1000 - written_ms
  let explain = fn(name, en, ru) {
    let why = recipient.say(person.language, en, ru)
    let named = case name {
      "" -> ""
      // The name is the text of whoever made the file.
      _ -> "\n" <> mattermost.code_block(bot.api.surface, name)
    }
    Refuse(why <> "." <> named)
  }
  let fetched = fn(found: Result(a, ApiFailure), unreadable) {
    result.map_error(found, fn(failure) {
      let logged =
        Error(mattermost.api_failure_to_string(failure)) |> log.failed("a file")
      case logged {
        Error(postponed) if waited_ms <= patience_ms -> Later(postponed)
        _ -> unreadable
      }
    })
  }
  let found = {
    let unlisted =
      explain("", "the files cannot be read", "не удалось прочитать файлы")
    use files <- result.try(fetched(attached(), unlisted))
    // All that the chat says of them is checked before the first fetch.
    use <- bool.guard(
      list.length(files) > most_files,
      Error(explain(
        "",
        "more than 3 files are attached",
        "прикреплено больше 3 файлов",
      )),
    )
    let declared = list.fold(files, 0, fn(sum, file) { sum + file.bytes })
    use <- bool.lazy_guard(declared > most_bytes, fn() {
      let largest =
        list.sort(files, fn(a, b) { int.compare(b.bytes, a.bytes) })
        |> list.first
      let name = case largest {
        Ok(file) -> file.name
        Error(Nil) -> ""
      }
      Error(too_long(explain, name))
    })
    use #(lines, _) <- result.try(
      list.try_fold(files, #([], 0), fn(state, file) {
        let #(lines, characters) = state
        use text <- result.try(text_of(bot, file, explain, fetched))
        let characters = characters + string.length(text)
        use <- bool.guard(
          characters > most_characters,
          Error(too_long(explain, file.name)),
        )
        let line = shared_input.file_line(file.name, text)
        Ok(#([line, ..lines], characters))
      }),
    )
    let size = list.fold(lines, 0, fn(sum, line) { sum + string.length(line) })
    case size > most_line_characters {
      True -> Error(too_long(explain, ""))
      False -> Ok(list.reverse(lines))
    }
  }
  case found {
    Ok(lines) -> Ok(Read(lines))
    Error(Refuse(reason:)) -> Ok(Refused(reason))
    Error(Later(postponed)) -> Error(postponed)
  }
}

fn too_long(explain: Explain, name: String) -> Trouble {
  explain(
    name,
    "the files hold more than 20,000 characters of text",
    "в файлах больше 20 000 символов текста",
  )
}

fn text_of(
  bot: Mattermost,
  file: File,
  explain: Explain,
  fetched: fn(Result(option.Option(BitArray), ApiFailure), Trouble) ->
    Result(option.Option(BitArray), Trouble),
) -> Result(String, Trouble) {
  let unreadable =
    explain(file.name, "a file cannot be read", "не удалось прочитать файл")
  use found <- result.try(case bot.api.file(file.id) {
    // Not every chat says the size of a file before it is fetched.
    Error(failure) if failure == mattermost.over_limit ->
      Error(too_long(explain, file.name))
    found -> fetched(found, unreadable)
  })
  use content <- result.try(case found {
    Some(content) -> Ok(content)
    None -> Error(unreadable)
  })
  use <- bool.guard(
    bit_array.byte_size(content) > most_bytes,
    Error(too_long(explain, file.name)),
  )
  let binary = explain(file.name, "a file is not text", "файл не текстовый")
  use text <- result.try(
    bit_array.to_string(content) |> result.replace_error(binary),
  )
  case string.contains(text, "\u{0000}") {
    True -> Error(binary)
    False -> Ok(text)
  }
}
