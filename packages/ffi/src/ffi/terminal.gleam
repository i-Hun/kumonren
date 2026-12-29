//// The controlling terminal is not standard input. Keep raw bytes, including
//// line endings, intact. Output from a port can be folded without retaining it.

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
