//// Rules of a sandbox. Pure: no driver, network or clock.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

const name_limit = 40

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// Longest run of one command.
pub const seconds_limit = 600

/// Most output that is kept, in bytes.
pub const output_limit = 200_000

const command_limit = 100_000

/// The name of the agent that owns the sandbox. It becomes a part of container
/// and disk names, so it allows little. Only `name` can build one.
pub opaque type Name {
  Name(value: String)
}

/// A command that passed every rule. Only `command` can build one.
pub opaque type Command {
  Command(text: String, seconds: Int)
}

/// Why a text cannot name a sandbox.
pub type InvalidName {
  EmptyName
  NameTooLong(characters: Int)
  /// It has something else than small letters, digits and hyphens.
  ForbiddenCharacter(name: String)
  /// It begins or ends with a hyphen.
  OuterHyphen(name: String)
}

/// Why a command was not sent.
pub type InvalidCommand {
  EmptyCommand
  CommandTooLong
  NullCharacter
  InvalidTimeout
}

/// What the command left behind. `extent` says whether the end of the text is
/// missing.
pub type Output {
  Output(text: String, exit_code: Int, ending: Ending, extent: Extent)
}

/// How a command came to its end.
pub type Ending {
  Exited
  /// Its time was over.
  TimedOut
}

/// Whether an output holds all that the command printed.
pub type Extent {
  Whole
  Cut
}

/// What a sandbox is now, whatever runs it.
pub type State {
  Absent
  /// Ready for commands.
  Running
  /// On its way to another state.
  Changing
  /// Its disk is there, nothing runs.
  Stopped
  /// It died, or it lacks a protection that every sandbox has now. A stop and a
  /// start bring it back with its disk.
  Broken
}

/// 1 to 40 lower-case letters, digits and hyphens, with none at the ends.
pub fn name(value: String) -> Result(Name, InvalidName) {
  let characters = string.to_graphemes(value)
  let allowed = list.all(characters, string.contains(name_characters, _))
  let length = list.length(characters)
  use <- bool.guard(length == 0, Error(EmptyName))
  use <- bool.guard(length > name_limit, Error(NameTooLong(length)))
  use <- bool.guard(!allowed, Error(ForbiddenCharacter(value)))
  case string.starts_with(value, "-") || string.ends_with(value, "-") {
    True -> Error(OuterHyphen(value))
    False -> Ok(Name(value))
  }
}

/// The checked text.
pub fn value(name: Name) -> String {
  name.value
}

/// The text may take 100,000 bytes, the run up to `seconds_limit`.
pub fn command(
  text text: String,
  seconds seconds: Int,
) -> Result(Command, InvalidCommand) {
  use <- bool.guard(string.trim(text) == "", Error(EmptyCommand))
  use <- bool.guard(
    string.code_unit_size(text) > command_limit,
    Error(CommandTooLong),
  )
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NullCharacter))
  use <- bool.guard(
    seconds < 1 || seconds > seconds_limit,
    Error(InvalidTimeout),
  )
  Ok(Command(text:, seconds:))
}

/// A host of the internet that sandboxes may reach. Only `hosts` can build one.
pub opaque type Host {
  Host(name: String)
}

/// Why a name is no host of the list.
pub type InvalidHost {
  /// A name without a dot belongs to no host of the internet.
  NoDomain(host: String)
  HostTooLong(host: String)
  InvalidLabel(host: String)
  /// An address, not a name.
  Address(host: String)
}

/// Reads the list of the operator: names with commas between them. No address
/// and no wildcard, because the two proxies read a wildcard differently.
pub fn hosts(text: String) -> Result(List(Host), InvalidHost) {
  string.split(text, ",")
  |> list.map(string.trim)
  |> list.filter(fn(name) { name != "" })
  |> list.unique
  |> list.try_map(host)
}

fn host(name: String) -> Result(Host, InvalidHost) {
  let labels = string.split(name, ".")
  let label_fits = fn(label) {
    let length = string.length(label)
    let characters = string.to_graphemes(label)
    length > 0
    && length < 64
    && list.all(characters, string.contains(name_characters, _))
    && !string.starts_with(label, "-")
    && !string.ends_with(label, "-")
  }
  let is_address = list.last(labels) |> result.try(int.parse) |> result.is_ok
  use <- bool.guard(list.length(labels) < 2, Error(NoDomain(name)))
  use <- bool.guard(string.length(name) > 253, Error(HostTooLong(name)))
  use <- bool.guard(!list.all(labels, label_fits), Error(InvalidLabel(name)))
  use <- bool.guard(is_address, Error(Address(name)))
  Ok(Host(name))
}

/// The checked name.
pub fn host_name(host: Host) -> String {
  host.name
}

/// The hosts that one operation asks for. `None` is all that the operator
/// allows.
pub type Allowed =
  Option(List(String))

/// What two lists both allow, so it is never more than either of them.
pub fn both(one: Allowed, other: Allowed) -> Allowed {
  case one, other {
    None, any | any, None -> any
    Some(names), Some(others) ->
      Some(list.filter(names, list.contains(others, _)))
  }
}

/// Those of the operator that the operation asks for, and never another one.
pub fn narrow(ceiling: List(Host), allowed: Allowed) -> List(Host) {
  case allowed {
    None -> ceiling
    Some(names) ->
      list.filter(ceiling, fn(host) { list.contains(names, host.name) })
  }
}

/// A connection that the proxy of a sandbox refused.
pub type Denial {
  /// `at` counts nanoseconds from 1970.
  Denial(at: Int, text: String)
}

/// The command as the model wrote it.
pub fn text(command: Command) -> String {
  command.text
}

/// How long the command may run.
pub fn seconds(command: Command) -> Int {
  command.seconds
}

/// The script did not come to its end, so nobody knows what the command did.
pub type UnreadableOutput {
  /// The last line is not the three numbers of the script.
  NoResultLine(last: String)
}

/// Reads what `run-command.sh` prints: the output and a last line with three
/// numbers. An error means that the script itself did not work.
pub fn read_output(printed: String) -> Result(Output, UnreadableOutput) {
  case string.split(printed, "\n") |> list.reverse {
    [last, ..lines] ->
      case string.split(last, " ") |> list.try_map(int.parse) {
        Ok([exit_code, timed_out, cut]) ->
          Ok(
            Output(
              text: lines |> list.reverse |> string.join("\n"),
              exit_code:,
              ending: case timed_out == 1 {
                True -> TimedOut
                False -> Exited
              },
              extent: case cut == 1 {
                True -> Cut
                False -> Whole
              },
            ),
          )
        _ -> Error(NoResultLine(last))
      }
    [] -> Error(NoResultLine(""))
  }
}
