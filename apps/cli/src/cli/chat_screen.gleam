//// The terminal of a chat: what the person types, when it counts, and what is
//// on the screen.

import cli/command.{type Place}
import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None, Some}
import gleam/string

/// What the person typed, or that they typed their last line.
pub type Input {
  Typed(String)
  Closed
}

/// The terminal: the lines of the person and the screen.
pub type Terminal {
  Terminal(lines: Subject(Input), print: fn(String) -> Nil)
  Fullscreen(lines: Subject(Input), draw: fn(Display) -> Nil)
}

pub type Display {
  Text(String)
  Conversation(Place, List(String))
  ScopeRefused(String)
  Panel(title: String, rows: List(String))
  Transcript
  Question(prompt: String, answers: Subject(Input))
  QuestionEnded
  Taken(Subject(Input))
}

pub opaque type Screen {
  Screen(
    terminal: Terminal,
    /// Lines typed while a turn ran, to be taken after it.
    later: Subject(String),
    /// The latest read-only fullscreen navigation to run after the turn.
    navigation: Subject(String),
    /// Kept once the input has ended, which is told only once.
    over: Subject(Bool),
    /// Whether the last text on the screen left its line open.
    open: Subject(Bool),
    /// Whether a /quit waits among the lines that were put aside.
    leaving: Subject(Bool),
  )
}

pub fn new(terminal: Terminal) -> Screen {
  Screen(
    terminal,
    process.new_subject(),
    process.new_subject(),
    process.new_subject(),
    process.new_subject(),
    process.new_subject(),
  )
}

/// The oldest line that waits, or the next one typed.
pub fn next(screen: Screen) -> Input {
  case process.receive(screen.later, 0) {
    Ok(line) -> Typed(line)
    Error(Nil) ->
      case process.receive(screen.navigation, 0) {
        Ok(command) -> Typed(command)
        Error(Nil) -> wait(screen)
      }
  }
}

/// How often a question on the screen is checked to be still wanted.
const look_every_ms = 2000

/// Asks, and takes a line typed after the question was on the screen. What was
/// typed before must not count as a yes to what the person had not seen, but a
/// /stop or /quit typed before counts at once. `None`: `open` said that the
/// question is not wanted any more.
pub fn answer(
  screen: Screen,
  question: String,
  open: fn() -> Bool,
) -> Option(Input) {
  case screen.terminal {
    Terminal(lines:, ..) ->
      after_earlier(screen, fn() {
        ask(screen, question)
        await(screen, lines, open)
      })
    Fullscreen(..) -> {
      // Only the input channel used after the question is painted can answer it.
      let answers = process.new_subject()
      line_ended(screen)
      display(screen, Question(question, answers))
      let answer = after_earlier(screen, fn() { await(screen, answers, open) })
      display(screen, QuestionEnded)
      answer
    }
  }
}

fn after_earlier(screen: Screen, ask: fn() -> Option(Input)) -> Option(Input) {
  case put_aside(screen), cell(screen.leaving, False) {
    Some(command), _ -> Some(Typed(command))
    None, True -> Some(Typed("/quit"))
    None, False -> ask()
  }
}

fn put_aside(screen: Screen) -> Option(String) {
  case typed(screen) {
    Some(Typed("/stop")) -> Some("/stop")
    Some(Typed("/quit")) | Some(Typed("/exit")) -> Some("/quit")
    Some(Typed(line)) -> {
      keep(screen, line)
      put_aside(screen)
    }
    Some(Closed) -> put_aside(screen)
    None -> None
  }
}

fn await(
  screen: Screen,
  lines: Subject(Input),
  open: fn() -> Bool,
) -> Option(Input) {
  case cell(screen.over, False) {
    True -> Some(Closed)
    False ->
      case process.receive(lines, look_every_ms) {
        Ok(input) -> Some(heard(screen, lines, input))
        Error(Nil) ->
          case open() {
            True -> await(screen, lines, open)
            False -> {
              case screen.terminal {
                Terminal(print:, ..) -> print("\n")
                Fullscreen(..) -> Nil
              }
              None
            }
          }
      }
  }
}

/// A line that has come already, without waiting for one.
pub fn typed(screen: Screen) -> Option(Input) {
  let lines = screen.terminal.lines
  case process.receive(lines, 0) {
    Ok(input) -> Some(heard(screen, lines, input))
    Error(Nil) -> None
  }
}

/// Leaves a line for the prompt.
pub fn keep(screen: Screen, line: String) -> Nil {
  case line, fullscreen(screen) {
    "/quit", _ | "/exit", _ -> {
      cell_set(screen.leaving, True)
      process.send(screen.later, line)
    }
    "/cards", True | "/chat", True | "/list", True | "/help", True ->
      cell_set(screen.navigation, line)
    // Full-screen input typed while busy cannot send a later message.
    _, True ->
      case switches_scope(line) {
        True -> scope_refused(screen, "Wait for the current turn to end.")
        False -> Nil
      }
    _, False -> process.send(screen.later, line)
  }
}

fn wait(screen: Screen) -> Input {
  case cell(screen.over, False) {
    True -> Closed
    False -> {
      let lines = screen.terminal.lines
      heard(screen, lines, process.receive_forever(lines))
    }
  }
}

fn heard(screen: Screen, lines: Subject(Input), input: Input) -> Input {
  display(screen, Taken(lines))
  case input {
    Closed -> cell_set(screen.over, True)
    Typed(_) -> Nil
  }
  input
}

/// Whether the input has ended, as far as it was read.
pub fn is_over(screen: Screen) -> Bool {
  cell(screen.over, False)
}

/// Text as it comes, which may stop in the middle of a line.
pub fn part(screen: Screen, text: String) -> Nil {
  display(screen, Text(text))
  cell_set(screen.open, !string.ends_with(text, "\n"))
}

/// Text on lines of its own.
pub fn say(screen: Screen, text: String) -> Nil {
  line_ended(screen)
  display(screen, Text(text <> "\n"))
}

/// Asks on a line that the answer is typed behind.
pub fn ask(screen: Screen, text: String) -> Nil {
  line_ended(screen)
  case screen.terminal {
    Terminal(print:, ..) -> print(text)
    Fullscreen(..) -> Nil
  }
}

pub fn line_ended(screen: Screen) -> Nil {
  case cell(screen.open, False) {
    True -> {
      display(screen, Text("\n"))
      cell_set(screen.open, False)
    }
    False -> Nil
  }
}

pub fn fullscreen(screen: Screen) -> Bool {
  case screen.terminal {
    Terminal(..) -> False
    Fullscreen(..) -> True
  }
}

pub fn switches_scope(line: String) -> Bool {
  case line {
    "/new" -> True
    "/open " <> _ | "/new " <> _ -> !string.contains(line, "\n")
    _ -> False
  }
}

pub fn scope_refused(screen: Screen, text: String) -> Nil {
  case screen.terminal {
    Terminal(..) -> say(screen, text)
    Fullscreen(..) -> display(screen, ScopeRefused(text))
  }
}

pub fn conversation(
  screen: Screen,
  place: Place,
  messages: List(String),
) -> Nil {
  display(screen, Conversation(place, messages))
}

pub fn panel(screen: Screen, title: String, rows: List(String)) -> Nil {
  display(screen, Panel(title, rows))
}

pub fn transcript(screen: Screen) -> Nil {
  display(screen, Transcript)
}

fn display(screen: Screen, event: Display) -> Nil {
  case screen.terminal {
    Fullscreen(draw:, ..) -> draw(event)
    Terminal(print:, ..) ->
      case event {
        Text(text) -> print(text)
        Conversation(..)
        | ScopeRefused(_)
        | Panel(..)
        | Transcript
        | Question(..)
        | QuestionEnded
        | Taken(_) -> Nil
      }
  }
}

/// A value that the callbacks of a screen keep between their calls.
pub fn cell(subject: Subject(a), or default: a) -> a {
  case process.receive(subject, 0) {
    Ok(value) -> {
      process.send(subject, value)
      value
    }
    Error(Nil) -> default
  }
}

pub fn cell_set(subject: Subject(a), value: a) -> Nil {
  let _ = process.receive(subject, 0)
  process.send(subject, value)
}
