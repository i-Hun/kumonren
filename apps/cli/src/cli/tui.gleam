//// One process owns the screen and editor. The existing chat runs alongside
//// it so a slow hub request never holds the terminal open on an interrupt.

import cli/chat
import cli/chat_screen.{type Display, type Input}
import cli/exit
import cli/hub.{type Hub}
import cli/tui_keys.{type Keys}
import cli/tui_render.{type Buffer, type Size}
import ffi
import gleam/erlang/process.{type Selector, type Subject}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const available = ffi.terminal_present

const enter = "\u{1b}[?1049h\u{1b}[?2004h\u{1b}[2J"

const leave = "\u{1b}[?2004l\u{1b}[?1049l"

type Outcome {
  ChatDone(Result(exit.Code, hub.Failure))
  TerminalLost
}

type Event {
  Output(Display, Subject(Nil))
  Key(String, Subject(Nil))
  Paint
  Resize
  Done(Outcome)
}

type Panel {
  Panel(title: String, text: Buffer)
}

type State {
  State(
    size: Size,
    title: String,
    transcript: Buffer,
    /// The text that came last, which a question is about.
    said: String,
    panel: Option(Panel),
    keys: Keys,
    notice: String,
    offset: Int,
    painting: Bool,
  )
}

type Terminal {
  Terminal(
    events: Subject(Event),
    selector: Selector(Event),
    lines: Subject(Input),
    dimensions: fn() -> #(Int, Int),
  )
}

pub fn run(
  hub: Hub,
  team: Option(String),
  name: Option(String),
  model: Option(String),
) -> Result(exit.Code, hub.Failure) {
  let outcome =
    ffi.terminal_session(enter, leave, fn(read, dimensions, stop) {
      run_screen(read, dimensions, stop, fn(terminal) {
        chat.serve(hub, team, name, model, terminal)
      })
    })
  case outcome {
    Ok(ChatDone(result)) -> result
    Ok(TerminalLost) | Error(_) -> {
      io.println_error("Cannot use the full-screen terminal.")
      Ok(exit.Refused)
    }
  }
}

fn run_screen(
  read: fn() -> Result(String, ffi.TerminalFailure),
  dimensions: fn() -> #(Int, Int),
  stop: Subject(Nil),
  chat: fn(chat_screen.Terminal) -> Result(exit.Code, hub.Failure),
) -> Outcome {
  let events = process.new_subject()
  let ready = process.new_subject()
  let driver =
    process.spawn_unlinked(fn() {
      let lines = process.new_subject()
      process.send(ready, lines)
      let terminal =
        chat_screen.Fullscreen(lines, fn(output) {
          process.call_forever(events, Output(output, _))
        })
      process.send(events, Done(ChatDone(chat(terminal))))
    })
  let selector =
    process.new_selector()
    |> process.select(events)
    |> process.select_map(stop, fn(_) { Done(ChatDone(Ok(exit.Success))) })
    |> process.select_specific_monitor(process.monitor(driver), fn(_) {
      Done(TerminalLost)
    })
  let terminal =
    Terminal(events, selector, process.receive_forever(ready), dimensions)
  let reader = process.spawn_unlinked(fn() { read_keys(read, events) })
  let _ = process.send_after(events, 150, Resize)
  let size = measure(terminal)
  let state =
    State(
      size,
      "Opening chat…",
      tui_render.empty(size),
      "",
      None,
      tui_keys.new(),
      "",
      0,
      False,
    )
  let outcome = loop(terminal, schedule(terminal, state))
  process.kill(reader)
  process.kill(driver)
  outcome
}

fn read_keys(
  read: fn() -> Result(String, ffi.TerminalFailure),
  events: Subject(Event),
) -> Nil {
  case read() {
    Ok(key) -> {
      process.call_forever(events, Key(key, _))
      read_keys(read, events)
    }
    Error(_) -> process.send(events, Done(ChatDone(Ok(exit.Success))))
  }
}

fn loop(terminal: Terminal, state: State) -> Outcome {
  case process.selector_receive_forever(terminal.selector) {
    Done(outcome) -> outcome
    Paint ->
      advance(terminal, repaint(terminal, State(..state, painting: False)))
    Resize -> {
      let _ = process.send_after(terminal.events, 150, Resize)
      advance(terminal, resize(terminal, state))
    }
    Output(output, reply) -> {
      let state = show(state, output)
      let next = case output {
        chat_screen.Question(..)
        | chat_screen.Conversation(..)
        | chat_screen.ScopeRefused(_) -> repaint(terminal, state)
        chat_screen.Taken(_) -> Ok(state)
        chat_screen.Text(_)
        | chat_screen.Panel(..)
        | chat_screen.Transcript
        | chat_screen.QuestionEnded -> Ok(schedule(terminal, state))
      }
      process.send(reply, Nil)
      advance(terminal, next)
    }
    Key(key, reply) -> {
      process.send(reply, Nil)
      case key {
        "\u{3}" | "\u{4}" -> ChatDone(Ok(exit.Success))
        _ -> advance(terminal, edit(terminal, state, key))
      }
    }
  }
}

fn advance(
  terminal: Terminal,
  next: Result(State, ffi.TerminalFailure),
) -> Outcome {
  case next {
    Ok(state) -> loop(terminal, state)
    Error(_) -> TerminalLost
  }
}

fn edit(
  terminal: Terminal,
  state: State,
  key: String,
) -> Result(State, ffi.TerminalFailure) {
  use state <- result.map(resize(terminal, state))
  let #(keys, action) = tui_keys.key(state.keys, key, terminal.lines)
  let state = State(..state, keys:)
  let state = case action {
    tui_keys.Edited -> state
    tui_keys.Notice(notice) -> State(..state, notice:)
    tui_keys.Scroll(direction) -> scroll(state, direction)
  }
  schedule(terminal, state)
}

fn resize(
  terminal: Terminal,
  state: State,
) -> Result(State, ffi.TerminalFailure) {
  let size = measure(terminal)
  case size == state.size {
    True -> Ok(state)
    False -> {
      use Nil <- result.map(ffi.write_terminal("\u{1b}[2J"))
      let panel =
        option.map(state.panel, fn(panel) {
          Panel(..panel, text: tui_render.resize(panel.text, size))
        })
      let transcript = tui_render.resize(state.transcript, size)
      let keys = tui_keys.hide(state.keys)
      let state = State(..state, size:, keys:, transcript:, panel:)
      schedule(terminal, case tui_keys.prompt(keys) {
        "" -> at(state, state.offset)
        _ -> at_question(state)
      })
    }
  }
}

fn repaint(
  terminal: Terminal,
  state: State,
) -> Result(State, ffi.TerminalFailure) {
  use state <- result.try(resize(terminal, state))
  use Nil <- result.map(paint(state))
  State(
    ..state,
    keys: tui_keys.painted(state.keys, tui_render.usable(state.size)),
  )
}

fn measure(terminal: Terminal) -> Size {
  let #(rows, columns) = terminal.dimensions()
  tui_render.size(rows, columns)
}

fn schedule(terminal: Terminal, state: State) -> State {
  case state.painting {
    True -> state
    False -> {
      let _ = process.send_after(terminal.events, 25, Paint)
      State(..state, painting: True)
    }
  }
}

fn paint(state: State) -> Result(Nil, ffi.TerminalFailure) {
  let #(title, rows, offset) = case state.panel {
    None -> #(state.title, tui_render.rows(state.transcript), state.offset)
    Some(panel) -> {
      let rows = tui_render.rows(panel.text)
      #(panel.title, rows, furthest(state, rows) - state.offset)
    }
  }
  let prompt = case tui_keys.prompt(state.keys), state.notice {
    "", "" -> "/help for commands; /up and /down scroll"
    "", notice -> notice
    prompt, "" -> prompt
    prompt, notice -> prompt <> " " <> notice
  }
  tui_render.frame(
    state.size,
    title,
    rows,
    offset,
    prompt,
    tui_keys.preview(state.keys),
  )
  |> ffi.write_terminal
}

fn show(state: State, display: Display) -> State {
  case display {
    chat_screen.Text(text) ->
      case state.panel {
        Some(_) -> State(..state, notice: tui_render.clip(text, 120))
        None ->
          State(
            ..state,
            transcript: tui_render.append(state.transcript, text),
            said: text,
          )
      }
    chat_screen.Conversation(place, messages) -> {
      let title =
        "Conversation: "
        <> place.name
        <> case place.team {
          None -> ""
          Some(team) -> " [Team: " <> team <> "]"
        }
      State(
        ..state,
        title:,
        transcript: lines(state.size, messages),
        said: "",
        panel: None,
        keys: tui_keys.scope_settled(state.keys),
        notice: "",
        offset: 0,
      )
    }
    chat_screen.ScopeRefused(text) ->
      State(
        ..state,
        keys: tui_keys.scope_settled(state.keys),
        panel: None,
        notice: text,
        offset: 0,
      )
    chat_screen.Panel(title, rows) -> {
      let text =
        list.take(rows, tui_render.kept_lines)
        |> list.map(string.replace(_, "\n", " "))
        |> lines(state.size, _)
      State(..state, panel: Some(Panel(title, text)), notice: "", offset: 0)
    }
    chat_screen.Transcript -> State(..state, panel: None, notice: "", offset: 0)
    chat_screen.Question(prompt, answers) ->
      State(
        ..state,
        panel: None,
        keys: tui_keys.question(state.keys, prompt, answers),
        notice: "",
      )
      |> at_question
    chat_screen.QuestionEnded ->
      State(
        ..state,
        keys: tui_keys.question_ended(state.keys),
        notice: "",
        offset: 0,
      )
    chat_screen.Taken(source) ->
      State(..state, keys: tui_keys.taken(state.keys, source))
  }
}

fn lines(size: Size, texts: List(String)) -> Buffer {
  list.fold(texts, tui_render.empty(size), fn(buffer, text) {
    tui_render.append(buffer, text <> "\n")
  })
}

fn scroll(state: State, direction: Int) -> State {
  let direction = case state.panel {
    None -> 0 - direction
    Some(_) -> direction
  }
  at(state, state.offset + direction * tui_render.page(state.size))
}

/// A question longer than the screen is read from its first row. The rows
/// before it can say why the last answer was not sent.
fn at_question(state: State) -> State {
  let question = tui_render.append(tui_render.empty(state.size), state.said)
  let page = tui_render.page(state.size)
  let before = int.min(2, page / 4)
  at(state, list.length(tui_render.rows(question)) + before - page)
}

/// Rows from the newest of the transcript, or from the first of a panel.
fn at(state: State, offset: Int) -> State {
  let text = case state.panel {
    None -> state.transcript
    Some(panel) -> panel.text
  }
  let furthest = furthest(state, tui_render.rows(text))
  State(..state, offset: int.clamp(offset, 0, furthest))
}

fn furthest(state: State, rows: List(String)) -> Int {
  int.max(0, list.length(rows) - tui_render.page(state.size))
}
