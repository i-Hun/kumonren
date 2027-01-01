//// Text for a terminal. What the hub sends may hold text of a model or of a
//// tool, so no character of it may move the cursor or hide what is shown.

import cli/command.{type Place}
import cli/conversation.{
  type Card, type Listed, type Message, type Question, type State,
}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string

/// Control characters and those that turn the direction of text are written out.
pub fn clean(text: String) -> String {
  string.to_utf_codepoints(text)
  |> list.map(fn(codepoint) {
    let code = string.utf_codepoint_to_int(codepoint)
    case is_shown(code) {
      True -> string.from_utf_codepoints([codepoint])
      False -> "\\u{" <> int.to_base16(code) <> "}"
    }
  })
  |> string.concat
}

/// For a field of a card, so that no value can look like another line of it.
fn line(text: String) -> String {
  clean(text) |> string.replace("\n", "\\n")
}

fn is_shown(code: Int) -> Bool {
  case code {
    9 | 10 -> True
    _ if code < 32 -> False
    _ if code >= 127 && code <= 159 -> False
    0x200E | 0x200F | 0x061C -> False
    _ if code >= 0x202A && code <= 0x202E -> False
    _ if code >= 0x2066 && code <= 0x2069 -> False
    _ -> True
  }
}

/// A conversation of a list: what a command needs to name it, then its title.
pub fn listed(found: Listed) -> String {
  let place = case found.team {
    Some(team) -> line(found.name) <> " --team " <> line(team)
    None -> line(found.name)
  }
  string.join([place, line(found.last_message_at), line(found.title)], "  ")
}

/// What one line of the history says.
pub fn message(message: Message) -> String {
  let said = "> " <> indented(clean(message.text))
  let answered = case message.turn {
    Some(turn) -> ["\n", state(turn.state)]
    None -> []
  }
  string.concat([said, ..answered])
}

fn indented(text: String) -> String {
  string.replace(text, "\n", "\n> ")
}

fn state(state: State) -> String {
  case state {
    conversation.Running -> "(running)"
    conversation.Stopping -> "(stopping)"
    conversation.Stopped -> "(stopped)"
    conversation.Waiting(card: Some(_), ..) ->
      "(waits for your yes: `kumonren follow`)"
    conversation.Waiting(question: Some(_), ..) ->
      "(asks you something: `kumonren follow`)"
    conversation.Waiting(..) -> "(waits, and goes on by itself)"
    conversation.Done(answer) -> clean(answer)
    conversation.Failed(code) -> "(failed: " <> clean(code) <> ")"
  }
}

/// The call of a card, for a person who answers at this prompt.
pub fn card_to_decide(card: Card) -> String {
  string.join(["The agent waits for your yes.", ..called(card)], "\n")
}

/// The call of a card that a rule gives to other people to answer.
pub fn card_of_others(card: Card, names: List(String)) -> String {
  let asked =
    "The agent waits for the yes of " <> line(string.join(names, ", ")) <> "."
  list.append([asked, ..called(card)], ["/stop stops the turn, /quit leaves."])
  |> string.join("\n")
}

fn called(card: Card) -> List(String) {
  let earlier = case card.earlier_outcome_unknown {
    True -> [
      "An earlier try of this call may have been done. Check before a yes.",
    ]
    False -> []
  }
  // The arguments may be longer than a screen, so what matters comes before.
  list.flatten([
    ["Tool: " <> line(card.tool)],
    earlier,
    [
      "Until: " <> line(card.expires_at),
      "Arguments: " <> line(card.arguments),
    ],
  ])
}

pub fn card(card: Card, place: Place) -> String {
  let target = line(card.id) <> " " <> line(card.digest)
  list.append(["The agent waits for your yes.", ..called(card)], [
    "Allow once: kumonren approve " <> words(place) <> " " <> target,
    "Refuse:     kumonren deny " <> words(place) <> " " <> target,
    "Then:       kumonren follow " <> words(place),
  ])
  |> string.join("\n")
}

/// A question with its options by number, for an answer at this prompt.
pub fn question_to_answer(question: Question) -> String {
  let options =
    list.index_map(question.options, fn(option, at) {
      "  " <> int.to_string(at + 1) <> ". " <> line(option)
    })
  list.flatten([
    ["The agent asks: " <> line(question.text)],
    options,
    [
      "Without an answer it takes \""
      <> line(question.default)
      <> "\" at "
      <> line(question.expires_at)
      <> ".",
    ],
  ])
  |> string.join("\n")
}

pub fn question(question: Question, place: Place) -> String {
  let options =
    list.map(question.options, fn(option) { "  - " <> line(option) })
  list.flatten([
    ["The agent asks: " <> line(question.text)],
    options,
    [
      "Without an answer it takes \""
        <> line(question.default)
        <> "\" at "
        <> line(question.expires_at)
        <> ".",
      "Answer: kumonren answer "
        <> words(place)
        <> " "
        <> line(question.id)
        <> " \"your answer\"",
      "Then:   kumonren follow " <> words(place),
    ],
  ])
  |> string.join("\n")
}

/// The arguments that name a conversation in a command.
fn words(place: Place) -> String {
  case place.team {
    None -> place.name
    Some(team) -> place.name <> " --team " <> team
  }
}

/// Microdollars as dollars, with all six places.
pub fn money(micro: Int) -> String {
  let fraction = int.to_string(micro % 1_000_000) |> string.pad_start(6, "0")
  "$" <> int.to_string(micro / 1_000_000) <> "." <> fraction
}
