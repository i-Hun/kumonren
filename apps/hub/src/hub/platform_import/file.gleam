//// The file that another platform is imported from, as `docs/guide/import.md`
//// describes it. Reading is strict: a field or a section that is not named there
//// is refused, so that nothing in the file is passed over in silence.

import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import mattermost

pub const format = "kumonren-import"

pub const version = 1

/// Sections that are read and never imported.
pub const never_imported = ["roles", "keys", "approvals", "schedules"]

pub type File {
  File(
    /// The name of the platform and of this move, the same in a later file.
    source: String,
    people: List(Person),
    conversations: List(Conversation),
    chat_links: List(ChatLink),
    handled_posts: List(HandledPost),
    tasks: List(Task),
    skills: List(Skill),
    /// The sections of `never_imported` that are there, with their records.
    refused: List(#(String, Int)),
  )
}

/// `id` is how the rest of the file names the person.
pub type Person {
  Person(
    id: String,
    issuer: String,
    subject: String,
    name: String,
    shut_out: Bool,
  )
}

pub type Conversation {
  Conversation(
    id: String,
    person: String,
    /// The team whose agent it is with, none for the personal agent.
    team: Option(String),
    /// The name that the person knows it by.
    name: Option(String),
    title: Option(String),
    messages: List(Message),
  )
}

/// A message of the person with the answer of the agent.
pub type Message {
  Message(id: String, at: Timestamp, text: String, answer: String)
}

pub type ChatLink {
  ChatLink(person: String, account: String, chat: Option(mattermost.Surface))
}

pub type HandledPost {
  HandledPost(
    post: String,
    channel: String,
    account: String,
    chat: Option(mattermost.Surface),
  )
}

pub type Status {
  Open
  Done
  Cancelled
}

pub type Task {
  Task(
    id: String,
    team: String,
    title: String,
    body: String,
    status: Status,
    /// The id of a person, or `agent`.
    assignee: Option(String),
    /// What a done task gave.
    result: Option(String),
    waits_for: List(String),
  )
}

pub type Scope {
  Company
  Team(name: String)
  /// The scope of the author.
  Personal
}

pub type Skill {
  Skill(scope: Scope, name: String, author: String, files: List(SkillFile))
}

pub type SkillFile {
  SkillFile(path: String, text: String)
}

/// Why the text is not the documented file.
pub type Problem {
  NotJson
  /// Where in the file, and what should be there.
  NotAsDocumented(path: String, expected: String)
}

pub fn read(text: String) -> Result(File, Problem) {
  json.parse(text, file())
  |> result.map_error(fn(error) {
    case error {
      json.UnableToDecode([decode.DecodeError(expected:, path:, ..), ..]) ->
        NotAsDocumented(string.join(path, "."), expected)
      json.UnableToDecode([])
      | json.UnexpectedEndOfInput
      | json.UnexpectedByte(_)
      | json.UnexpectedSequence(_) -> NotJson
    }
  })
}

/// An object with these fields and no other.
fn object(fields: List(String), decoder: Decoder(a)) -> Decoder(a) {
  decode.dict(decode.string, decode.dynamic)
  |> decode.then(fn(found) {
    case list.find(dict.keys(found), fn(key) { !list.contains(fields, key) }) {
      Error(Nil) -> decoder
      Ok(key) ->
        decode.then(decoder, fn(value) {
          decode.failure(value, "no field " <> string.inspect(key))
        })
    }
  })
}

fn file() -> Decoder(File) {
  let fields = [
    "format",
    "version",
    "source",
    "people",
    "conversations",
    "chat_links",
    "handled_posts",
    "tasks",
    "skills",
    ..never_imported
  ]
  object(fields, {
    use found <- decode.field("format", decode.string)
    use number <- decode.field("version", decode.int)
    use source <- decode.field("source", identifier())
    use people <- list_of("people", person())
    use conversations <- list_of("conversations", conversation())
    use chat_links <- list_of("chat_links", chat_link())
    use handled_posts <- list_of("handled_posts", handled_post())
    use tasks <- list_of("tasks", task())
    use skills <- list_of("skills", skill())
    use roles <- records("roles")
    use keys <- records("keys")
    use approvals <- records("approvals")
    use schedules <- records("schedules")
    let read =
      File(
        source:,
        people:,
        conversations:,
        chat_links:,
        handled_posts:,
        tasks:,
        skills:,
        refused: [roles, keys, approvals, schedules] |> option.values,
      )
    case found == format && number == version {
      True -> decode.success(read)
      False -> decode.failure(read, "format kumonren-import of version 1")
    }
  })
}

fn list_of(
  name: String,
  item: Decoder(item),
  next: fn(List(item)) -> Decoder(a),
) -> Decoder(a) {
  decode.optional_field(name, [], decode.list(item), next)
}

/// A section that is only counted.
fn records(
  name: String,
  next: fn(Option(#(String, Int))) -> Decoder(a),
) -> Decoder(a) {
  let counted =
    decode.list(decode.dynamic)
    |> decode.map(fn(records: List(Dynamic)) {
      Some(#(name, list.length(records)))
    })
  decode.optional_field(name, None, counted, next)
}

/// A name that is not empty.
fn identifier() -> Decoder(String) {
  use text <- decode.then(decode.string)
  case string.trim(text) == "" || string.contains(text, "\u{0000}") {
    True -> decode.failure(text, "a text that is not empty")
    False -> decode.success(text)
  }
}

fn optional(
  name: String,
  value: Decoder(value),
  next: fn(Option(value)) -> Decoder(a),
) -> Decoder(a) {
  decode.optional_field(name, None, decode.optional(value), next)
}

fn person() -> Decoder(Person) {
  object(["id", "issuer", "subject", "name", "shut_out"], {
    use id <- decode.field("id", identifier())
    use issuer <- decode.field("issuer", decode.string)
    use subject <- decode.field("subject", decode.string)
    use name <- decode.optional_field("name", "", decode.string)
    use shut_out <- decode.optional_field("shut_out", False, decode.bool)
    decode.success(Person(id:, issuer:, subject:, name:, shut_out:))
  })
}

fn conversation() -> Decoder(Conversation) {
  object(["id", "person", "team", "name", "title", "messages"], {
    use id <- decode.field("id", identifier())
    use person <- decode.field("person", identifier())
    use team <- optional("team", identifier())
    use name <- optional("name", identifier())
    use title <- optional("title", decode.string)
    use messages <- decode.field("messages", decode.list(message()))
    decode.success(Conversation(id:, person:, team:, name:, title:, messages:))
  })
}

fn message() -> Decoder(Message) {
  object(["id", "at", "text", "answer"], {
    use id <- decode.field("id", identifier())
    use at <- decode.field("at", time())
    use text <- decode.field("text", decode.string)
    use answer <- decode.optional_field("answer", "", decode.string)
    decode.success(Message(id:, at:, text:, answer:))
  })
}

fn time() -> Decoder(Timestamp) {
  use text <- decode.then(decode.string)
  case timestamp.parse_rfc3339(text) {
    Ok(at) -> decode.success(at)
    Error(Nil) ->
      decode.failure(timestamp.from_unix_seconds(0), "a time of RFC 3339")
  }
}

fn chat_link() -> Decoder(ChatLink) {
  object(["person", "account", "chat"], {
    use person <- decode.field("person", identifier())
    use account <- decode.field("account", identifier())
    use chat <- chat()
    decode.success(ChatLink(person:, account:, chat:))
  })
}

fn handled_post() -> Decoder(HandledPost) {
  object(["post", "channel", "account", "chat"], {
    use post <- decode.field("post", identifier())
    use channel <- decode.field("channel", identifier())
    use account <- decode.field("account", identifier())
    use chat <- chat()
    decode.success(HandledPost(post:, channel:, account:, chat:))
  })
}

/// `None` for the one chat of the installation.
fn chat(next: fn(Option(mattermost.Surface)) -> Decoder(a)) -> Decoder(a) {
  let named = {
    use word <- decode.then(decode.string)
    case mattermost.surface_named(word) {
      Some(chat) -> decode.success(Some(chat))
      None -> decode.failure(None, "a chat")
    }
  }
  decode.optional_field("chat", None, named, next)
}

fn task() -> Decoder(Task) {
  let fields = [
    "id", "team", "title", "body", "status", "assignee", "result", "waits_for",
  ]
  object(fields, {
    use id <- decode.field("id", identifier())
    use team <- decode.field("team", identifier())
    use title <- decode.field("title", decode.string)
    use body <- decode.optional_field("body", "", decode.string)
    use status <- decode.field("status", status())
    use assignee <- optional("assignee", identifier())
    use result <- optional("result", decode.string)
    use waits_for <- list_of("waits_for", identifier())
    decode.success(Task(
      id:,
      team:,
      title:,
      body:,
      status:,
      assignee:,
      result:,
      waits_for:,
    ))
  })
}

fn status() -> Decoder(Status) {
  use text <- decode.then(decode.string)
  case text {
    "open" -> decode.success(Open)
    "done" -> decode.success(Done)
    "cancelled" -> decode.success(Cancelled)
    _ -> decode.failure(Open, "open, done or cancelled")
  }
}

fn skill() -> Decoder(Skill) {
  object(["scope", "name", "author", "files"], {
    use scope <- decode.field("scope", scope())
    use name <- decode.field("name", identifier())
    use author <- decode.field("author", identifier())
    use files <- decode.field("files", decode.list(skill_file()))
    decode.success(Skill(scope:, name:, author:, files:))
  })
}

fn scope() -> Decoder(Scope) {
  use text <- decode.then(decode.string)
  case text {
    "company" -> decode.success(Company)
    "personal" -> decode.success(Personal)
    "team/" <> name -> decode.success(Team(name))
    _ -> decode.failure(Company, "company, personal or team/NAME")
  }
}

fn skill_file() -> Decoder(SkillFile) {
  object(["path", "text"], {
    use path <- decode.field("path", decode.string)
    use text <- decode.field("text", decode.string)
    decode.success(SkillFile(path:, text:))
  })
}
