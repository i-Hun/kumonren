//// What a person set about their agent, kept in PostgreSQL. The rules are in
//// `person_autonomy`. Every change needs the transaction of the caller.

import autonomy/depth/postgres as depth
import autonomy/erase/sql as erasing
import autonomy/read/postgres as read
import autonomy/write/handler as write_handler
import autonomy/write/postgres as write_postgres
import autonomy/write/sql as writing
import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import person_autonomy.{
  type Aspect, type Conversation, type Level, type Mode, type Settings,
  type Value, AgentDecides, AskAboutAll, AskMe, Chosen, Conversation, Limited,
  Settings,
}
import pog
import storage

/// The most tools with a rule of their own that one person has.
pub const max_tools = write_handler.max_tools

/// The most characters of the name of a tool.
pub const max_tool_characters = 200

/// The most characters of the words of a person that a conversation keeps.
pub const max_quote_characters = 500

pub const max_delegation_depth = 8

pub const delegation_depth = depth.read

pub const set_delegation_depth = depth.set

pub const lock_delegation_depth = depth.lock

pub type Refusal {
  /// The installation asks about this.
  Locked
  /// Not a tool name, or too long.
  InvalidTool
  TooManyTools
  QuoteTooLong
  /// The words hold a character that cannot be stored.
  NotText
  NotStored(storage.Failure)
}

/// What the person set. A stored word that nobody knows is left out.
pub fn settings(
  database: pog.Connection,
  person person: String,
) -> Result(Settings, storage.Failure) {
  use rows <- result.map(read.settings(database, person))
  list.fold(rows, default_settings(), setting)
}

pub type SettingsSnapshot {
  SettingsSnapshot(settings: Settings, has_mode_reset_overrides: Bool)
}

/// The settings and whether a different mode would remove a saved override.
pub fn settings_snapshot(
  database: pog.Connection,
  person person: String,
) -> Result(SettingsSnapshot, storage.Failure) {
  use rows <- result.map(read.settings(database, person))
  let resets =
    list.any(rows, fn(row) {
      row.2 == "agent" && { row.0 == "aspect" || row.0 == "tool" }
    })
  SettingsSnapshot(list.fold(rows, default_settings(), setting), resets)
}

/// Of a person who has not set anything.
pub fn default_settings() -> Settings {
  Settings(
    mode: person_autonomy.default_mode,
    changes: dict.new(),
    tools: dict.new(),
  )
}

/// The saved settings of the supplied people, in one database snapshot.
/// A person without any settings is absent.
pub fn settings_for_people(
  database: pog.Connection,
  people: List(String),
) -> Result(Dict(String, Settings), storage.Failure) {
  use rows <- result.map(read.settings_for_people(database, people))
  list.fold(rows, dict.new(), fn(found, entry) {
    let #(person, row) = entry
    let settings =
      dict.get(found, person) |> result.lazy_unwrap(default_settings)
    dict.insert(found, person, setting(settings, row))
  })
}

fn setting(found: Settings, row: read.Row) -> Settings {
  case row {
    // A word that nobody knows asks more, never less.
    #("mode", _, word) ->
      Settings(
        ..found,
        mode: person_autonomy.mode(word) |> result.unwrap(Limited),
      )
    #("aspect", id, word) ->
      case person_autonomy.aspect(id), value_of(word) {
        Ok(aspect), Ok(value) ->
          Settings(..found, changes: dict.insert(found.changes, aspect, value))
        Ok(_), Error(_) | Error(_), _ -> found
      }
    #("tool", tool, word) ->
      case value_of(word) {
        Ok(value) ->
          Settings(..found, tools: dict.insert(found.tools, tool, value))
        Error(_) -> found
      }
    _ -> found
  }
}

type UnknownWord {
  UnknownWord
}

fn value_of(word: String) -> Result(Value, UnknownWord) {
  case word {
    "ask" -> Ok(AskMe)
    "agent" -> Ok(AgentDecides)
    _ -> Error(UnknownWord)
  }
}

/// A different mode removes overrides that let the agent decide and keeps
/// explicit requests to ask.
pub fn choose_mode(
  transaction: pog.Connection,
  person person: String,
  mode mode: Mode,
) -> Result(Nil, Refusal) {
  write_handler.choose_mode(transaction, person, mode)
  |> result.map_error(write_failure)
}

/// Lowers the personal default without clearing aspect or tool rules or
/// changing any conversation's selection.
pub fn lower(
  transaction: pog.Connection,
  person person: String,
  mode mode: Mode,
) -> Result(Nil, Refusal) {
  write_handler.lower(transaction, person, mode)
  |> result.map_error(write_failure)
}

/// Normally the value of the mode removes the difference. Where the mode asks
/// anyway, an explicit ask about Review, Final or Machine stays.
pub fn set_aspect(
  transaction: pog.Connection,
  person person: String,
  level level: Level,
  aspect aspect: Aspect,
  value value: Value,
) -> Result(Nil, Refusal) {
  use <- bool.guard(person_autonomy.locked(level, aspect), Error(Locked))
  write_handler.set_aspect(transaction, person, aspect, value)
  |> result.map_error(write_failure)
}

/// Takes just this aspect back to what the mode says.
pub fn reset_aspect(
  transaction: pog.Connection,
  person person: String,
  aspect aspect: Aspect,
) -> Result(Nil, Refusal) {
  write_handler.reset_aspect(transaction, person, aspect)
  |> result.map_error(write_failure)
}

/// Takes the changed aspects back to the mode. The tool rules stay.
pub fn reset(
  transaction: pog.Connection,
  person person: String,
) -> Result(Nil, Refusal) {
  write_handler.reset(transaction, person)
  |> result.map_error(write_failure)
}

/// `None` removes the rule.
pub fn set_tool(
  transaction: pog.Connection,
  person person: String,
  tool tool: String,
  value value: Option(Value),
) -> Result(Nil, Refusal) {
  use <- bool.guard(!is_tool(tool), Error(InvalidTool))
  write_handler.set_tool(transaction, person, tool, value)
  |> result.map_error(fn(refusal) {
    case refusal {
      write_handler.TooManyTools -> TooManyTools
      write_handler.NotStored(failure) -> write_failure(failure)
    }
  })
}

fn is_tool(tool: String) -> Bool {
  let plain =
    !string.contains(tool, "\u{0000}")
    && !string.contains(tool, " ")
    && !string.contains(tool, "\n")
    && !string.contains(tool, "\t")
  plain
  && list.length(string.to_utf_codepoints(tool)) <= max_tool_characters
  && case string.split(tool, "/") {
    ["send"]
    | ["bash"]
    | ["browser_open"]
    | ["browser_read"]
    | ["browser_click"]
    | ["browser_type"]
    | ["browser_screenshot"]
    | ["browser_sign_in"] -> True
    [server, name] -> server != "" && name != ""
    _ -> False
  }
}

fn write_failure(failure: write_postgres.WriteFailure) -> Refusal {
  NotStored(case failure {
    write_postgres.Unavailable -> storage.Unavailable
    write_postgres.Broken(detail) -> storage.Defect(detail)
  })
}

/// Sets the mode of one conversation of `person`, or with `None` lets it follow
/// their settings. The caller checks that the conversation is theirs.
pub fn set_conversation(
  transaction: pog.Connection,
  person person: String,
  session_id session_id: String,
  value value: Option(Conversation),
) -> Result(Nil, Refusal) {
  case value {
    None ->
      write_postgres.drop_conversation(transaction, session_id)
      |> result.map_error(NotStored)
    Some(Conversation(mode:, quote:)) -> {
      let quote = option.unwrap(quote, "")
      use <- bool.guard(string.contains(quote, "\u{0000}"), Error(NotText))
      use <- bool.guard(
        list.length(string.to_utf_codepoints(quote)) > max_quote_characters,
        Error(QuoteTooLong),
      )
      let mode = case mode {
        Chosen(mode) -> person_autonomy.mode_word(mode)
        AskAboutAll -> "ask"
      }
      write_postgres.put_conversation(
        transaction,
        session_id:,
        person:,
        mode:,
        quote:,
      )
      |> result.map_error(NotStored)
    }
  }
}

/// `None` when the conversation follows the settings of its person.
pub fn conversation(
  database: pog.Connection,
  session_id session_id: String,
) -> Result(Option(Conversation), storage.Failure) {
  use found <- result.try(read.conversation(database, session_id))
  case found {
    None -> Ok(None)
    Some(#(word, quote)) -> conversation_from(word, quote) |> result.map(Some)
  }
}

/// Conversations with an explicit mode; those without one are absent.
pub fn conversations(
  database: pog.Connection,
  sessions: List(String),
) -> Result(Dict(String, Conversation), storage.Failure) {
  use <- bool.guard(sessions == [], Ok(dict.new()))
  use found <- result.try(read.conversations(database, sessions))
  list.try_fold(found, dict.new(), fn(modes, row) {
    let #(session, word, quote) = row
    use mode <- result.map(conversation_from(word, quote))
    dict.insert(modes, session, mode)
  })
}

fn conversation_from(
  word: String,
  quote: String,
) -> Result(Conversation, storage.Failure) {
  use mode <- result.map(case word {
    "ask" -> Ok(AskAboutAll)
    _ ->
      person_autonomy.mode(word)
      |> result.map(Chosen)
      |> result.replace_error(storage.Defect(
        "unknown mode of a conversation: " <> word,
      ))
  })
  let quote = case quote {
    "" -> None
    _ -> Some(quote)
  }
  Conversation(mode:, quote:)
}

/// What words in the chat may no longer do in one conversation.
pub type Changes {
  Changes(
    /// The last message of the person that has set a mode, 0 for none.
    used_sequence: Int,
    /// When the person last changed it in the web UI, in microseconds since
    /// 1970, 0 for never.
    web_at: Int,
  )
}

pub fn changes(
  database: pog.Connection,
  person person: String,
  session_id session_id: String,
) -> Result(Changes, storage.Failure) {
  use #(used_sequence, web_at) <- result.map(read.words_state(
    database,
    person,
    session_id,
  ))
  Changes(used_sequence:, web_at:)
}

/// Holds the other writes of the person until the transaction ends.
pub fn lock(
  transaction: pog.Connection,
  person person: String,
) -> Result(Nil, storage.Failure) {
  writing.lock_person(transaction, person)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// The person changed one conversation in the web UI, or with `None` their
/// settings.
pub fn changed_in_web(
  transaction: pog.Connection,
  person person: String,
  session_id session_id: Option(String),
) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(lock(transaction, person:))
  write_postgres.mark_web(transaction, person, option.unwrap(session_id, ""))
}

/// A message of the person has set a mode.
pub fn used_words(
  transaction: pog.Connection,
  person person: String,
  session_id session_id: String,
  sequence sequence: Int,
) -> Result(Nil, storage.Failure) {
  write_postgres.mark_used(transaction, person, session_id, sequence)
}

/// Deletes what belongs to these conversations, when they are erased.
pub fn erase_sessions(
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  erasing.erase_sessions(transaction, session_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// Deletes everything of a person, when their content is erased.
pub fn erase_person(
  transaction: pog.Connection,
  person person: String,
) -> Result(Nil, storage.Failure) {
  // The row lock makes a write in flight finish before the rows are deleted.
  use _ <- result.try(
    writing.lock_person(transaction, person)
    |> result.map_error(storage.failure),
  )
  erasing.erase_person(transaction, person)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
