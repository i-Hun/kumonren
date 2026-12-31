//// What a chat asks of its person during a turn, a yes for a card or an
//// answer to a question, and the requests to the hub that it shares with the
//// loop.

import cli/api
import cli/chat_screen.{type Screen, Closed, Typed}
import cli/command.{type Place}
import cli/conversation.{type Card, type Message, type Question}
import cli/hub.{type Hub}
import cli/view
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

/// Where the chat is: its hub, conversation and terminal.
pub type At {
  At(hub: Hub, place: Place, screen: Screen)
}

/// What became of a question to the person.
pub type Asked {
  Answered
  /// Nothing was decided. Ask again if the turn still waits for it.
  Again
  NoInput
  Quits
}

pub fn read(hub: Hub, place: Place) -> Result(List(Message), hub.Failure) {
  case hub.call(hub, api.Read(place), "", []) {
    Ok(body) -> hub.read(body, conversation.decoder(), "a conversation")
    // A new conversation has no message yet.
    Error(failure) ->
      case hub.is_missing(failure) {
        True -> Ok([])
        False -> Error(failure)
      }
  }
}

pub fn stop(hub: Hub, place: Place, screen: Screen, turn: String) -> Bool {
  case hub.call(hub, api.StopTurn(place, turn), "", []) {
    Ok(_) -> {
      chat_screen.say(screen, "Stop asked.")
      True
    }
    Error(failure) -> {
      chat_screen.say(screen, hub.describe(failure))
      False
    }
  }
}

/// Whether the turn still waits for this card or question. A hub that cannot be
/// read for a moment takes nothing back.
fn still_waits(at: At, turn: String, id: String) -> Bool {
  case read(at.hub, at.place) {
    Error(_) -> True
    Ok(messages) ->
      list.any(messages, fn(message) {
        case message.turn {
          Some(found) -> found.id == turn && waits_on(found.state, id)
          None -> False
        }
      })
  }
}

fn waits_on(state: conversation.State, id: String) -> Bool {
  case state {
    conversation.Waiting(Some(card), _) -> card.id == id
    conversation.Waiting(None, Some(question)) -> question.id == id
    conversation.Waiting(None, None)
    | conversation.Running
    | conversation.Stopping
    | conversation.Stopped
    | conversation.Done(..)
    | conversation.Failed(..) -> False
  }
}

/// A line for the card or question `id`. `Error`: there is none, and why.
fn line_for(
  at: At,
  turn: String,
  id: String,
  question: String,
) -> Result(String, Asked) {
  let open = fn() { still_waits(at, turn, id) }
  case chat_screen.answer(at.screen, question, open) {
    None -> {
      chat_screen.say(at.screen, "No answer is wanted any more.")
      Error(Answered)
    }
    Some(Closed) -> {
      chat_screen.say(at.screen, "No answer: the turn still waits.")
      Error(NoInput)
    }
    Some(Typed("/quit")) | Some(Typed("/exit")) -> Error(Quits)
    Some(Typed("/stop")) ->
      case stop(at.hub, at.place, at.screen, turn) {
        True -> Error(Answered)
        False -> Error(Again)
      }
    Some(Typed(line)) -> Ok(line)
  }
}

/// Asks for the yes to one call.
pub fn decide(at: At, turn: String, card: Card) -> Asked {
  chat_screen.say(at.screen, view.card_to_decide(card))
  let answer = line_for(at, turn, card.id, "Allow this once? [y/n] ")
  case result.map(answer, string.lowercase) {
    Error(asked) -> asked
    Ok("y") | Ok("yes") -> decided(at, turn, card, "approve")
    Ok("n") | Ok("no") -> decided(at, turn, card, "deny")
    Ok(_) -> {
      chat_screen.say(
        at.screen,
        "Not sent. y allows the call, n refuses it; /stop and /quit work too.",
      )
      Again
    }
  }
}

fn decided(at: At, turn: String, card: Card, decision: String) -> Asked {
  let body =
    json.to_string(
      json.object([
        #("decision", json.string(decision)),
        #("action_digest", json.string(card.digest)),
      ]),
    )
  let operation = api.DecideCard(at.place, turn, card.id)
  answered(at, hub.call(at.hub, operation, body, []))
}

pub fn reply(at: At, turn: String, question: Question) -> Asked {
  chat_screen.say(at.screen, view.question_to_answer(question))
  let full = chat_screen.fullscreen(at.screen)
  case line_for(at, turn, question.id, "Your answer: ") {
    Error(asked) -> asked
    Ok("") -> Again
    Ok("/help") | Ok("/list") | Ok("/new") | Ok("/new " <> _) -> command(at)
    Ok("/open " <> _) -> command(at)
    Ok("/cards") | Ok("/chat") if full -> command(at)
    Ok(line) -> {
      let body =
        json.to_string(
          json.object([#("answer", json.string(chosen(question, line)))]),
        )
      let operation = api.AnswerQuestion(at.place, turn, question.id)
      answered(at, hub.call(at.hub, operation, body, []))
    }
  }
}

fn command(at: At) -> Asked {
  chat_screen.say(
    at.screen,
    "Not sent. Answer the question first, or /stop or /quit.",
  )
  Again
}

/// The number of an option stands for its words, unless the line is one itself.
fn chosen(question: Question, line: String) -> String {
  case list.contains(question.options, line), int.parse(line) {
    False, Ok(number) if number > 0 ->
      list.drop(question.options, number - 1)
      |> list.first
      |> result.unwrap(line)
    _, _ -> line
  }
}

/// A refusal is shown, and the conversation says whether the turn still waits.
fn answered(at: At, outcome: Result(String, hub.Failure)) -> Asked {
  case outcome {
    Ok(_) -> Answered
    Error(failure) -> {
      chat_screen.say(at.screen, hub.describe(failure))
      Again
    }
  }
}
