//// What the hub answers to the `tasks` tool, as the text for the agent.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string

/// The hub answers with one task, a plan or the board.
pub fn decoder(chat: String) -> Decoder(String) {
  let one = {
    use task <- decode.field("task", line(chat))
    use comments <- decode.optional_field(
      "comments",
      [],
      decode.list(comment()),
    )
    use attempts <- decode.optional_field(
      "attempts",
      [],
      decode.list(attempt()),
    )
    use files <- decode.optional_field("files", [], decode.list(card_file()))
    decode.success(
      task
      <> string.concat(comments)
      <> string.concat(attempts)
      <> string.concat(files),
    )
  }
  let all = {
    use models <- decode.field("models", decode.list(decode.string))
    use lines <- decode.field("tasks", decode.list(line(chat)))
    let board = case lines {
      [] -> "the board has no tasks"
      _ -> string.join(lines, "\n")
    }
    decode.success(
      "This chat: "
      <> chat
      <> ". Allowed models: "
      <> string.join(models, ", ")
      <> "\n"
      <> board,
    )
  }
  decode.one_of(one, [all, planned()])
}

/// A project as the hub stored it.
fn planned() -> Decoder(String) {
  let card = {
    use ref <- decode.field("ref", decode.optional(decode.string))
    use id <- decode.field("id", decode.string)
    use title <- decode.field("title", decode.string)
    let ref = case ref {
      Some(ref) -> " (" <> ref <> ")"
      None -> ""
    }
    decode.success("\n" <> id <> ref <> " " <> title)
  }
  use project <- decode.subfield(["planned", "project"], decode.string)
  use held <- decode.subfield(["planned", "held"], decode.bool)
  use cards <- decode.subfield(["planned", "cards"], decode.list(card))
  let state = case held {
    True ->
      ". Nothing has started: the person sees the graph on their board and starts it there."
    False -> ". Cards with nothing to wait for start now."
  }
  decode.success(
    "Stored the project "
    <> project
    <> " with "
    <> int.to_string(list.length(cards))
    <> " cards"
    <> state
    <> string.concat(cards),
  )
}

fn comment() -> Decoder(String) {
  use kind <- decode.field("kind", decode.string)
  use author <- decode.field("author", decode.string)
  use text <- decode.field("text", decode.string)
  decode.success("\n" <> kind <> " (" <> author <> "): " <> text)
}

fn card_file() -> Decoder(String) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use bytes <- decode.field("bytes", decode.int)
  decode.success(
    "\n  File: "
    <> name
    <> " ("
    <> int.to_string(bytes)
    <> " bytes, id: "
    <> id
    <> ")",
  )
}

fn file() -> Decoder(String) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use turn <- decode.field("turn_id", decode.string)
  use conversation <- decode.field("conversation", decode.string)
  use bytes <- decode.field("bytes", decode.int)
  decode.success(
    "\n  File: "
    <> name
    <> " ("
    <> int.to_string(bytes)
    <> " bytes, id: "
    <> id
    <> ", turn: "
    <> turn
    <> ", conversation: "
    <> conversation
    <> ")",
  )
}

fn attempt() -> Decoder(String) {
  use revision <- decode.field("revision", decode.int)
  use summary <- decode.field("result", decode.optional(decode.string))
  use note <- decode.field("note", decode.optional(decode.string))
  use answer <- decode.field("answer", decode.optional(decode.string))
  use files <- decode.optional_field("files", [], decode.list(file()))
  let field = fn(label, value) {
    case value {
      Some(text) -> "\n  " <> label <> ": " <> text
      None -> ""
    }
  }
  decode.success(
    "\nAttempt "
    <> int.to_string(revision)
    <> field("Result", summary)
    <> field("Decision", answer)
    <> field("Note", note)
    <> string.concat(files),
  )
}

fn line(chat: String) -> Decoder(String) {
  use id <- decode.field("id", decode.string)
  use title <- decode.field("title", decode.string)
  use status <- decode.field("status", decode.string)
  use priority <- decode.optional_field("priority", "normal", decode.string)
  use parts <- decode.field("parts", decode.list(decode.string))
  use assignee <- decode.optional_field(
    "assignee",
    None,
    decode.optional(decode.string),
  )
  use count <- decode.optional_field("comment_count", 0, decode.int)
  use review <- decode.optional_field("review_required", False, decode.bool)
  use block <- decode.optional_field(
    "block",
    None,
    decode.optional(decode.at(["note"], decode.string)),
  )
  use model <- decode.field("model", decode.optional(decode.string))
  use source <- decode.field("model_source", decode.optional(decode.string))
  use revision <- decode.field("revision", decode.int)
  // A closed task in the board comes without its body.
  use body <- decode.optional_field("body", "", decode.string)
  let assignment = case assignee {
    None -> ""
    Some(who) -> " [assignee: " <> who <> "]"
  }
  let parts = case parts, assignee {
    [], _ -> ""
    _, None -> " (parts: " <> string.join(parts, ", ") <> ")"
    _, Some(_) -> " (waits for: " <> string.join(parts, ", ") <> ")"
  }
  let body = case body {
    "" -> ""
    _ -> "\n  " <> string.replace(body, "\n", "\n  ")
  }
  let comments = case count {
    0 -> ""
    _ -> " [comments: " <> int.to_string(count) <> "]"
  }
  let review = case review {
    True -> " [review required]"
    False -> ""
  }
  let reason = case block {
    Some(note) -> "\n  Blocked: " <> note
    None -> ""
  }
  let urgency = case priority {
    "normal" -> ""
    other -> " [priority: " <> other <> "]"
  }
  let choice = case model, source {
    Some(name), Some(from) -> name <> " (" <> from <> ")"
    Some(name), None -> name
    None, _ -> "not selected"
  }
  let warning = case
    assignee == None
    && model != Some(chat)
    && status != "done"
    && status != "cancelled"
  {
    True -> " Do not work on this task in this chat."
    False -> ""
  }
  decode.success(
    id
    <> " ["
    <> status
    <> "] "
    <> title
    <> assignment
    <> urgency
    <> parts
    <> " [model: "
    <> choice
    <> ", revision: "
    <> int.to_string(revision)
    <> "]"
    <> review
    <> comments
    <> warning
    <> body
    <> reason,
  )
}
