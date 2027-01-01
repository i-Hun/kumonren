//// What a trigger is. Pure. `starts` says when it starts next.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub const name_limit = 100

/// Leaves room in a message for the line that says which trigger sent it.
pub const prompt_limit = 16_000

/// Characters of a script.
pub const script_limit = 4000

/// How many a person has at once.
pub const per_person = 100

const expression_limit = 100

const field_limit = 200

/// How many values a filter of events may have, and the characters of each.
const values_limit = 20

const value_limit = 100

pub type Plan {
  Once(at: Int)
  /// Five fields of cron, or a word such as `@daily`, on the clock of an IANA
  /// zone. A day of the month and a day of the week that are both given must
  /// both match.
  Cron(expression: String, zone: String)
  /// Each time another program sends an event that passes this check, and, if
  /// `only` is given, that it narrows to.
  Event(check: Check, only: Option(Only))
}

/// How a program shows that an event is its own. Header names are lower case.
pub type Check {
  /// The signature of Standard Webhooks, over the id, the time and the body.
  Standard
  /// The HMAC-SHA256 of the body in hex in this header, with or without
  /// `sha256=` before it.
  Signed(header: String)
  /// The secret itself in this header.
  Token(header: String)
}

pub fn expression(plan: Plan) -> Option(#(String, String)) {
  case plan {
    Cron(expression:, zone:) -> Some(#(expression, zone))
    Once(_) | Event(..) -> None
  }
}

pub fn checked_by(plan: Plan) -> Option(#(String, String)) {
  case plan {
    Event(check:, ..) ->
      case check {
        Standard -> Some(#("standard", "webhook-signature"))
        Signed(header:) -> Some(#("signed", header))
        Token(header:) -> Some(#("token", header))
      }
    Once(_) | Cron(..) -> None
  }
}

pub fn narrowed_to(plan: Plan) -> Option(#(String, List(String))) {
  case plan {
    Event(only: Some(Only(field:, values:)), ..) -> Some(#(field, values))
    Event(only: None, ..) | Once(_) | Cron(..) -> None
  }
}

/// Where the result of a run goes besides its conversation.
pub type Report {
  /// Nowhere else.
  Kept
  /// To the chat of the person.
  Chat
  /// To the chat, unless the agent says that there is nothing to report.
  ChatIfNews
}

/// The word that the store and the API hold.
pub fn report_name(report: Report) -> String {
  case report {
    Kept -> "kept"
    Chat -> "chat"
    ChatIfNews -> "chat_if_news"
  }
}

/// No report has this name.
pub type UnknownReport {
  UnknownReport
}

pub fn report_named(name: String) -> Result(Report, UnknownReport) {
  case name {
    "kept" -> Ok(Kept)
    "chat" -> Ok(Chat)
    "chat_if_news" -> Ok(ChatIfNews)
    _ -> Error(UnknownReport)
  }
}

/// Which events start a run: those whose JSON body has one of these values in
/// this field. The field is named by the keys that lead to it, with dots, such
/// as `object_attributes.action`.
pub type Only {
  Only(field: String, values: List(String))
}

/// What a person asks for.
pub type Draft {
  Draft(
    /// A team of theirs, whose agent does the work; none: their own agent.
    team: Option(String),
    name: String,
    /// The message of each run.
    prompt: String,
    /// A conversation that is there already and hears each run; none: each run
    /// begins a new one.
    conversation: Option(String),
    plan: Plan,
    /// A command that runs before the model. The model is called only when it
    /// does not end with 0.
    script: Option(String),
    report: Report,
    /// The thread destination of a team where each run is posted, instead of
    /// the chat of the person.
    destination: Option(String),
  )
}

/// A draft whose result goes to the person, not to a thread.
pub fn draft(
  team: Option(String),
  name: String,
  prompt: String,
  conversation: Option(String),
  plan: Plan,
  script: Option(String),
  report: Report,
) -> Draft {
  Draft(
    team:,
    name:,
    prompt:,
    conversation:,
    plan:,
    script:,
    report:,
    destination: None,
  )
}

pub fn posting(draft: Draft, destination: Option(String)) -> Draft {
  Draft(..draft, destination:)
}

/// The next start: its instant, and the number that no other start of the
/// trigger has, so that several hubs make one run of it.
pub type Start {
  Start(at: Int, slot: Int)
}

/// The database represents the absence of a start by zero.
pub fn start_times(start: Option(Start)) -> #(Int, Int) {
  case start {
    Some(start) -> #(start.at, start.slot)
    None -> #(0, 0)
  }
}

pub type Invalid {
  InvalidName
  InvalidPrompt
  InvalidExpression
  UnknownZone
  /// A single time that has passed, or an expression that never matches.
  NeverStarts
  InvalidHeader
  InvalidScript
  InvalidFilter
  InvalidLoop
  InvalidDestination
}

/// The code of what is wrong with a draft.
pub fn invalid_code(invalid: Invalid) -> String {
  case invalid {
    InvalidName -> "invalid_name"
    InvalidPrompt -> "invalid_prompt"
    InvalidExpression -> "invalid_expression"
    UnknownZone -> "unknown_zone"
    NeverStarts -> "never_starts"
    InvalidHeader -> "invalid_header"
    InvalidScript -> "invalid_script"
    InvalidFilter -> "invalid_filter"
    InvalidLoop -> "invalid_loop"
    InvalidDestination -> "invalid_destination"
  }
}

/// The draft with its name trimmed, or the first thing that is wrong with it.
pub fn checked(draft: Draft) -> Result(Draft, Invalid) {
  let name = string.trim(draft.name)
  let one_line = !string.contains(name, "\n") && !string.contains(name, "\r")
  use <- bool.guard(
    name == "" || string.length(name) > name_limit || !one_line,
    Error(InvalidName),
  )
  use <- bool.guard(
    string.trim(draft.prompt) == ""
      || string.length(draft.prompt) > prompt_limit
      || string.contains(draft.prompt, "\u{0}"),
    Error(InvalidPrompt),
  )
  let script = option.unwrap(draft.script, "-")
  use <- bool.guard(
    string.trim(script) == ""
      || string.length(script) > script_limit
      || string.contains(script, "\u{0}"),
    Error(InvalidScript),
  )
  // A run that is posted to others begins its own conversation: it must hear
  // nothing that was said before.
  use <- bool.guard(
    draft.destination != None
      && {
      draft.team == None || draft.report == Kept || draft.conversation != None
    },
    Error(InvalidDestination),
  )
  case draft.plan {
    Cron(expression:, ..) ->
      case string.length(expression) > expression_limit {
        True -> Error(InvalidExpression)
        False -> Ok(Draft(..draft, name:))
      }
    Once(_) -> Ok(Draft(..draft, name:))
    Event(check:, only:) -> {
      use <- bool.guard(
        !option.unwrap(option.map(only, is_filter), True),
        Error(InvalidFilter),
      )
      case check {
        Standard -> Ok(Draft(..draft, name:))
        Signed(header:) | Token(header:) ->
          case is_header(header) {
            True -> Ok(Draft(..draft, name:))
            False -> Error(InvalidHeader)
          }
      }
    }
  }
}

fn is_filter(only: Only) -> Bool {
  let short = fn(text, limit) {
    string.length(text) <= limit && !string.contains(text, "\u{0}")
  }
  let count = list.length(only.values)
  short(only.field, field_limit)
  && !list.contains(string.split(only.field, "."), "")
  && count > 0
  && count <= values_limit
  && list.all(only.values, fn(value) {
    value != "" && short(value, value_limit)
  })
}

/// A lower-case name, as the server gives the headers of a request.
fn is_header(name: String) -> Bool {
  let letters = "abcdefghijklmnopqrstuvwxyz0123456789-_"
  name != ""
  && string.length(name) <= 100
  && list.all(string.to_graphemes(name), string.contains(letters, _))
}
