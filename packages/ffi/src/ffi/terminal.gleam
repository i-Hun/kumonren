//// The controlling terminal is not standard input. Keep raw bytes, including
//// line endings, intact. Output from a port can be folded without retaining it.

import exception
import ffi/signal
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/process.{type Subject}
import gleam/result
import gleam/string

pub type Terminal

pub type Failure {
  Unavailable
}

@external(erlang, "Elixir.Ffi.Terminal", "redirected_input")
pub fn redirected_input() -> Bool

@external(erlang, "Elixir.Ffi.Terminal", "open")
pub fn open() -> Result(Terminal, Failure)

@external(erlang, "Elixir.Ffi.Terminal", "read")
pub fn read(terminal: Terminal) -> Result(Int, Failure)

@external(erlang, "Elixir.Ffi.Terminal", "write")
pub fn write(text: String) -> Result(Nil, Failure)

@external(erlang, "Elixir.Ffi.Terminal", "run")
pub fn run(
  path: String,
  args: List(String),
  from state: state,
  with fold: fn(state, BitArray) -> state,
) -> Result(#(Int, state), Failure)

/// One line typed at the terminal, never shown. It fails where the terminal
/// cannot hide it.
@external(erlang, "Elixir.Ffi.Terminal", "secret")
pub fn secret(prompt: String) -> Result(String, Failure)

pub fn present() -> Bool {
  is_terminal(atom.create("stdin")) && is_terminal(atom.create("stdout"))
}

@external(erlang, "prim_tty", "isatty")
fn is_terminal(fd: Atom) -> Bool

/// Own the raw mode until `run` returns, including on an interrupt. The app
/// owns the screen contents and chooses which bytes mean an interrupt.
pub fn session(
  enter: String,
  leave: String,
  run: fn(fn() -> Result(String, Failure), fn() -> #(Int, Int), Subject(Nil)) ->
    a,
) -> Result(a, Failure) {
  let ready = process.new_subject()
  let done = process.new_subject()
  let owner =
    process.spawn_unlinked(fn() {
      let start = process.new_subject()
      let interrupt = process.new_subject()
      process.send(ready, #(start, interrupt))
      process.receive_forever(start)
      process.send(
        done,
        raw(enter, leave, fn() { run(read_char, size, interrupt) }),
      )
    })
  use <- exception.defer(fn() { process.kill(owner) })
  let #(start, interrupt) = process.receive_forever(ready)
  let on_interrupt = fn() {
    let stopped =
      process.select_specific_monitor(
        process.new_selector(),
        process.monitor(owner),
        fn(_) { Nil },
      )
    process.send(interrupt, Nil)
    let _ = process.selector_receive(stopped, 2000)
    Nil
  }
  signal.with_terminal_interrupts(on_interrupt, fn() {
    let events =
      process.new_selector()
      |> process.select(done)
      |> process.select_specific_monitor(process.monitor(owner), fn(_) {
        Error(Unavailable)
      })
    process.send(start, Nil)
    process.selector_receive_forever(events)
  })
  |> result.replace_error(Unavailable)
  |> result.flatten
}

fn raw(enter: String, leave: String, run: fn() -> a) -> Result(a, Failure) {
  use original <- result.try(settings(["-g"]))
  use <- exception.defer(fn() { settings([original]) })
  use Nil <- result.try(mode("raw"))
  use <- exception.defer(fn() { mode("cooked") })
  // OTP's raw mode leaves ISIG enabled. Read Ctrl+C as a byte instead.
  use _ <- result.try(settings(["-isig"]))
  use <- exception.defer(fn() { write(leave) })
  use Nil <- result.map(write(enter))
  run()
}

fn settings(args: List(String)) -> Result(String, Failure) {
  case terminal_settings(args, bit_array.append) {
    Ok(#(0, output)) ->
      output
      |> bit_array.to_string
      |> result.map(string.trim)
      |> result.replace_error(Unavailable)
    Ok(#(_, _)) -> Error(Unavailable)
    Error(failure) -> Error(failure)
  }
}

@external(erlang, "Elixir.Ffi.Terminal", "settings")
fn terminal_settings(
  args: List(String),
  fold: fn(BitArray, BitArray) -> BitArray,
) -> Result(#(Int, BitArray), Failure)

fn mode(mode: String) -> Result(Nil, Failure) {
  case
    interactive(#(atom.create("noshell"), atom.create(mode)))
    == atom.to_dynamic(atom.create("ok"))
  {
    True -> Ok(Nil)
    False -> Error(Unavailable)
  }
}

@external(erlang, "shell", "start_interactive")
fn interactive(mode: #(Atom, Atom)) -> Dynamic

fn read_char() -> Result(String, Failure) {
  case decode.run(read_one("", 1), decode.string) {
    Ok(char) if char != "" -> Ok(char)
    _ -> Error(Unavailable)
  }
}

@external(erlang, "Elixir.IO", "getn")
fn read_one(prompt: String, count: Int) -> Dynamic

fn size() -> #(Int, Int) {
  #(result.unwrap(rows(), 24), result.unwrap(columns(), 80))
}

@external(erlang, "io", "rows")
fn rows() -> Result(Int, Dynamic)

@external(erlang, "io", "columns")
fn columns() -> Result(Int, Dynamic)
