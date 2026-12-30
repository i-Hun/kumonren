//// A conversation at the terminal, line by line. One process reads the person,
//// this one sends, shows the turn as it runs and asks them for the yes or the
//// answer that the turn waits for.

import cli/api
import cli/chat_ask
import cli/chat_board
import cli/chat_screen.{type Screen, type Terminal, Closed, Terminal, Typed}
import cli/chat_turn
import cli/command.{type Place, Place}
import cli/conversation.{type Message}
import cli/exit
import cli/hub.{type Hub}
import cli/paste
import cli/submit
import cli/view
import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import input

type Chat {
  Chat(hub: Hub, team: Option(String), model: Option(String), screen: Screen)
}

/// How many messages of a conversation are shown when it is opened.
const history = 10

const full_help =
  "/list shows conversations; /open NAME [--team T] opens one.
/new [NAME] [--team T] starts one; /chat returns to the transcript.
/cards shows the current board; /up and /down scroll.
/stop stops a turn; /quit leaves."

pub const help =
  "Type a message and press Enter. While the agent works, /stop stops it.
/list            your conversations
/open NAME       go to a conversation; NAME --team T for one of a team
/new [NAME]      start one
/stop            stop what runs
/quit            leave; while a turn runs, once it has ended"

/// The chat of this terminal.
pub fn run(
  hub: Hub,
  team: Option(String),
  name: Option(String),
  model: Option(String),
) -> Result(exit.Code, hub.Failure) {
  ffi.ready_stdio_for_protocol()
  let lines = process.new_subject()
  let line = fn() { input.input("") |> result.replace_error(paste.NoLine) }
  process.spawn(fn() { paste.read(line, lines) })
  use <- paste.marked
  serve(hub, team, name, model, Terminal(lines, io.print))
}

/// The chat on any terminal, until the person leaves.
pub fn serve(
  hub: Hub,
  team: Option(String),
  name: Option(String),
  model: Option(String),
  terminal: Terminal,
) -> Result(exit.Code, hub.Failure) {
  let chat = Chat(hub, team, model, chat_screen.new(terminal))
  use name <- result.try(case name, model {
    Some(name), _ -> Ok(name)
    // A conversation keeps its model, so a chosen one starts a new one.
    None, Some(_) -> Ok(new_name())
    None, None -> latest(chat)
  })
  chat_screen.say(chat.screen, "/help lists the commands.")
  use messages <- result.map(chat_ask.read(hub, Place(team, name)))
  let place = Place(team, name)
  case show(chat, place, messages) {
    chat_turn.Stays -> prompt(chat, place)
    chat_turn.Leaves -> exit.Success
  }
}

/// The conversation that had a message last, or a new one.
fn latest(chat: Chat) -> Result(String, hub.Failure) {
  use #(found, _) <- result.map(conversations(chat))
  case list.find(found, fn(one) { one.team == chat.team }) {
    Ok(one) -> one.name
    Error(Nil) -> new_name()
  }
}

fn conversations(
  chat: Chat,
) -> Result(#(List(conversation.Listed), Option(String)), hub.Failure) {
  use body <- result.try(hub.call(chat.hub, api.Conversations(None), "", []))
  hub.read(body, conversation.list_decoder(), "the conversations")
}

fn new_name() -> String {
  "chat-"
  <> string.lowercase(bit_array.base16_encode(crypto.strong_random_bytes(4)))
}

/// Shows where the conversation stands, and follows what still runs in it.
fn show(chat: Chat, place: Place, messages: List(Message)) -> chat_turn.After {
  let older = list.length(messages) - history
  let lines = list.drop(messages, older) |> list.map(view.message)
  let lines = case older > 0 {
    True -> [
      "(" <> int.to_string(older) <> " earlier messages not shown)",
      ..lines
    ]
    False -> lines
  }
  case chat_screen.fullscreen(chat.screen) {
    True -> chat_screen.conversation(chat.screen, place, lines)
    False -> {
      let name = case place.team {
        None -> view.clean(place.name)
        Some(team) -> view.clean(place.name <> " --team " <> team)
      }
      chat_screen.say(chat.screen, case messages {
        [] -> "New conversation " <> name
        _ -> "Conversation " <> name
      })
      list.each(lines, chat_screen.say(chat.screen, _))
    }
  }
  case conversation.first_active(messages) {
    Some(_) -> chat_turn.follow(chat.hub, place, chat.screen, None)
    None -> chat_turn.Stays
  }
}

fn prompt(chat: Chat, place: Place) -> exit.Code {
  chat_screen.ask(chat.screen, "> ")
  case chat_screen.next(chat.screen) {
    Closed -> exit.Success
    Typed("/quit") | Typed("/exit") -> exit.Success
    Typed(line) ->
      case heard(chat, place, line) {
        #(place, chat_turn.Stays) -> prompt(chat, place)
        #(_, chat_turn.Leaves) -> exit.Success
      }
  }
}

/// One line at the prompt. Answers the conversation that is open after it.
fn heard(chat: Chat, place: Place, line: String) -> #(Place, chat_turn.After) {
  let stays = fn() { #(place, chat_turn.Stays) }
  use <- bool.lazy_guard(string.contains(line, "\n"), fn() {
    #(place, sent(chat, place, line))
  })
  let full = chat_screen.fullscreen(chat.screen)
  case line {
    "" -> stays()
    "/help" if full -> {
      chat_screen.panel(chat.screen, "Help", string.split(full_help, "\n"))
      stays()
    }
    "/help" -> {
      chat_screen.say(chat.screen, help)
      stays()
    }
    "/cards" if full -> {
      chat_board.show(chat.hub, chat.screen, place.team)
      stays()
    }
    "/chat" if full -> {
      chat_screen.transcript(chat.screen)
      stays()
    }
    "/list" if full -> {
      list_panel(chat)
      stays()
    }
    "/list" -> {
      listed(chat)
      stays()
    }
    "/stop" -> {
      stop_running(chat, place)
      stays()
    }
    "/new" -> go_to(chat, place, new_name(), New)
    "/new " <> words -> go_to(chat, place, words, New)
    "/open " <> words -> go_to(chat, place, words, Known)
    "/" <> word -> {
      // More than a word is a text that begins with a path.
      use <- bool.lazy_guard(
        string.contains(word, " ") || string.contains(word, "/"),
        fn() { #(place, sent(chat, place, line)) },
      )
      chat_screen.say(chat.screen, "No such command. /help lists them.")
      stays()
    }
    text -> #(place, sent(chat, place, text))
  }
}

fn list_panel(chat: Chat) -> Nil {
  let rows = case conversations(chat) {
    Error(failure) -> [hub.describe(failure)]
    Ok(#([], _)) -> ["No conversations."]
    Ok(#(found, more)) -> {
      let rows = list.take(found, 120) |> list.map(view.listed)
      case more {
        None -> rows
        Some(_) -> list.append(rows, ["Older ones: kumonren list"])
      }
    }
  }
  chat_screen.panel(chat.screen, "Conversations", rows)
}

fn listed(chat: Chat) -> Nil {
  case conversations(chat) {
    Error(failure) -> chat_screen.say(chat.screen, hub.describe(failure))
    Ok(#(found, more)) -> {
      list.each(found, fn(one) {
        chat_screen.say(chat.screen, view.listed(one))
      })
      case more {
        Some(_) -> chat_screen.say(chat.screen, "Older ones: kumonren list")
        None -> Nil
      }
    }
  }
}

/// Whether a conversation must have been there before.
type Wanted {
  New
  Known
}

/// `words` are a name, with `--team NAME` for a conversation of a team, as
/// /list writes them.
fn go_to(
  chat: Chat,
  from: Place,
  words: String,
  wanted: Wanted,
) -> #(Place, chat_turn.After) {
  let stays = fn(text) {
    chat_screen.scope_refused(chat.screen, text)
    #(from, chat_turn.Stays)
  }
  let parts = string.split(words, " ") |> list.filter(fn(part) { part != "" })
  let place = case parts {
    // A name alone is a new one of this chat, or a personal one of /list.
    [name] ->
      case wanted {
        New -> named(chat.team, name)
        Known -> named(None, name)
      }
    [name, "--team", team] -> named(Some(team), name)
    _ -> None
  }
  case place {
    None -> stays("A name has letters, digits, - and _, up to 64.")
    Some(place) ->
      case chat_ask.read(chat.hub, place) {
        Error(failure) -> stays(hub.describe(failure))
        Ok(messages) ->
          case messages, wanted {
            [], Known ->
              stays("There is no such conversation. /new NAME starts one.")
            [], New | [_, ..], New | [_, ..], Known -> #(
              place,
              show(chat, place, messages),
            )
          }
      }
  }
}

/// `None`: a name that the API does not take.
fn named(team: Option(String), name: String) -> Option(Place) {
  let valid = fn(word) { command.name(word) |> option.from_result }
  use name <- option.then(valid(name))
  case team {
    None -> Some(Place(None, name))
    Some(team) ->
      valid(team) |> option.map(fn(team) { Place(Some(team), name) })
  }
}

fn stop_running(chat: Chat, place: Place) -> Nil {
  case chat_ask.read(chat.hub, place) {
    Error(failure) -> chat_screen.say(chat.screen, hub.describe(failure))
    Ok(messages) ->
      case conversation.active_turns(messages) {
        [] -> chat_screen.say(chat.screen, "Nothing runs here.")
        turns ->
          list.each(turns, fn(turn) {
            let _ = chat_ask.stop(chat.hub, place, chat.screen, turn)
            Nil
          })
      }
  }
}

fn sent(chat: Chat, place: Place, text: String) -> chat_turn.After {
  let full = chat_screen.fullscreen(chat.screen)
  chat_screen.transcript(chat.screen)
  let key = "chat-" <> bit_array.base16_encode(crypto.strong_random_bytes(16))
  let answer = {
    use body <- result.try(submit.post(chat.hub, place, text, chat.model, key))
    submit.sequence(body)
  }
  case answer {
    Error(failure) -> {
      chat_screen.say(chat.screen, hub.describe(failure))
      chat_turn.Stays
    }
    Ok(sequence) -> {
      case full {
        True -> chat_screen.say(chat.screen, "> " <> text)
        False -> Nil
      }
      chat_turn.follow(chat.hub, place, chat.screen, Some(sequence))
    }
  }
}
