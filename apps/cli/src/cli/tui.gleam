//// One process owns the screen and editor. The existing chat runs alongside
//// it so a slow hub request never holds the terminal open on an interrupt.

import cli/chat
import cli/chat_screen.{type Display, type Input}
import cli/exit
import cli/hub.{type Hub}
import cli/tui_edit.{type Edit}
import cli/tui_render.{type Buffer, type Size}
import ffi
import gleam/erlang/process.{type Selector, type Subject}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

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
  Panel(title: String, rows: List(String))
}

type Question {
  Question(prompt: String, answers: Subject(Input))
}

type State {
  State(
    size: Size,
    title: String,
    transcript: Buffer,
    panel: Option(Panel),
    question: Option(Question),
    pending: Option(Subject(Input)),
    edit: Edit,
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
  let state =
    State(
      measure(terminal),
      "Opening chat…",
      tui_render.empty(),
      None,
      None,
      None,
      tui_edit.new(),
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
      case paint(state) {
        Ok(Nil) -> loop(terminal, State(..state, painting: False))
        Error(_) -> TerminalLost
      }
    Resize -> {
      let _ = process.send_after(terminal.events, 150, Resize)
      let size = measure(terminal)
      case size == state.size {
        True -> loop(terminal, state)
        False ->
          case ffi.write_terminal("\u{1b}[2J") {
            Ok(Nil) -> loop(terminal, schedule(terminal, State(..state, size:)))
            Error(_) -> TerminalLost
          }
      }
    }
    Output(output, reply) -> {
      let state = show(state, output)
      // The answer channel starts only once this prompt is on the terminal.
      let next = case output {
        chat_screen.Question(..) -> result.replace(paint(state), state)
        chat_screen.Taken(_) -> Ok(state)
        chat_screen.Text(_)
        | chat_screen.Conversation(_)
        | chat_screen.Panel(..)
        | chat_screen.Transcript
        | chat_screen.QuestionEnded -> Ok(schedule(terminal, state))
      }
      process.send(reply, Nil)
      case next {
        Error(_) -> TerminalLost
        Ok(state) -> loop(terminal, state)
      }
    }
    Key(key, reply) -> {
      process.send(reply, Nil)
      case tui_edit.key(state.edit, key) {
        tui_edit.Interrupt -> ChatDone(Ok(exit.Success))
        tui_edit.Editing(edit) ->
          loop(terminal, schedule(terminal, State(..state, edit:)))
        tui_edit.Rejected(edit) ->
          loop(
            terminal,
            schedule(
              terminal,
              State(
                ..state,
                edit:,
                notice: "Input too long or contains controls. Not sent.",
              ),
            ),
          )
        tui_edit.Submit(edit, text) ->
          loop(
            terminal,
            schedule(
              terminal,
              submit(terminal, State(..state, edit:, notice: ""), text),
            ),
          )
      }
    }
  }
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
      let rows =
        panel.rows
        |> list.drop(state.offset)
        |> list.take(tui_render.page(state.size))
        |> list.reverse
      #(panel.title, rows, 0)
    }
  }
  let prompt = case state.question, state.notice {
    Some(question), "" -> question.prompt
    Some(question), notice -> question.prompt <> " " <> notice
    None, "" -> "/help for commands; /up and /down scroll"
    None, notice -> notice
  }
  tui_render.frame(
    state.size,
    title,
    rows,
    offset,
    prompt,
    tui_edit.preview(state.edit),
  )
  |> ffi.write_terminal
}

fn show(state: State, display: Display) -> State {
  case display {
    chat_screen.Text(text) ->
      case state.panel {
        Some(_) -> State(..state, notice: tui_render.clip(text, 120))
        None ->
          State(..state, transcript: tui_render.append(state.transcript, text))
      }
    chat_screen.Conversation(place) -> {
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
        transcript: tui_render.empty(),
        panel: None,
        notice: "",
        offset: 0,
      )
    }
    chat_screen.Panel(title, rows) -> {
      let rows = rows |> list.take(120) |> list.map(tui_render.clip(_, 512))
      State(..state, panel: Some(Panel(title, rows)), notice: "", offset: 0)
    }
    chat_screen.Transcript -> State(..state, panel: None, notice: "", offset: 0)
    chat_screen.Question(prompt, answers) ->
      State(
        ..state,
        panel: None,
        question: Some(Question(prompt, answers)),
        edit: tui_edit.clear(state.edit),
        notice: "",
        offset: 0,
      )
    chat_screen.QuestionEnded -> {
      let pending = case state.question, state.pending {
        Some(question), Some(pending) if question.answers == pending -> None
        _, pending -> pending
      }
      State(..state, question: None, pending:, notice: "", offset: 0)
    }
    chat_screen.Taken(source) ->
      case state.pending, state.question {
        _, Some(question) if question.answers == source -> state
        Some(pending), _ if pending == source -> State(..state, pending: None)
        _, _ -> state
      }
  }
}

fn submit(terminal: Terminal, state: State, text: String) -> State {
  case text, tui_render.usable(state.size), state.pending {
    "/up", _, _ -> scroll(state, -1)
    "/down", _, _ -> scroll(state, 1)
    _, False, _ -> state
    _, True, Some(_) ->
      State(..state, notice: "Previous input is still pending.")
    _, True, None -> {
      let destination = case state.question {
        Some(question) -> question.answers
        None -> terminal.lines
      }
      process.send(destination, chat_screen.Typed(text))
      State(..state, pending: Some(destination))
    }
  }
}

fn scroll(state: State, direction: Int) -> State {
  let #(length, direction) = case state.panel {
    None -> #(list.length(tui_render.rows(state.transcript)), 0 - direction)
    Some(panel) -> #(list.length(panel.rows), direction)
  }
  let offset =
    int.clamp(
      state.offset + direction * tui_render.page(state.size),
      0,
      int.max(0, length - tui_render.page(state.size)),
    )
  State(..state, offset:)
}
