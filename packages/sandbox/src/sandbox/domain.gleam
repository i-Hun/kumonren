//// Rules of a sandbox. Pure: no driver, network or clock.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox/words.{type Instance}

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

/// A host of the internet that sandboxes may reach, on one port. A name that
/// begins with `*.` stands for every name with one label in that place. Only
/// `hosts` can build one.
pub opaque type Host {
  Host(name: String, port: Int)
}

/// The port of a host that names none.
const https = 443

/// Why a name is no host of the list.
pub type InvalidHost {
  /// A name without a dot belongs to no host of the internet.
  NoDomain(host: String)
  HostTooLong(host: String)
  InvalidLabel(host: String)
  /// What follows the colon is no port.
  InvalidPort(host: String)
  /// A wildcard needs two labels after it, so that it never spans a top level.
  WideWildcard(host: String)
  /// An address, not a name.
  Address(host: String)
}

/// Reads a list of hosts with commas between them: `name`, `name:port`, and
/// `*.name` for one label in front of a name. No address.
pub fn hosts(text: String) -> Result(List(Host), InvalidHost) {
  string.split(text, ",")
  |> list.map(string.trim)
  |> list.filter(fn(name) { name != "" })
  |> list.unique
  |> list.try_map(host)
}

fn host(text: String) -> Result(Host, InvalidHost) {
  use #(name, port) <- result.try(case string.split(text, ":") {
    [name] -> Ok(#(name, https))
    [name, port] ->
      case int.parse(port) {
        // `+80` and `080` are no second way to write a port.
        Ok(number) if number > 0 && number < 65_536 ->
          case int.to_string(number) == port {
            True -> Ok(#(name, number))
            False -> Error(InvalidPort(text))
          }
        Ok(_) | Error(Nil) -> Error(InvalidPort(text))
      }
    _ -> Error(InvalidLabel(text))
  })
  let #(wildcard, base) = case name {
    "*." <> base -> #(True, base)
    _ -> #(False, name)
  }
  let labels = string.split(base, ".")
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
  let short = case wildcard {
    True -> WideWildcard(text)
    False -> NoDomain(text)
  }
  use <- bool.guard(list.length(labels) < 2, Error(short))
  use <- bool.guard(string.length(name) > 253, Error(HostTooLong(text)))
  use <- bool.guard(!list.all(labels, label_fits), Error(InvalidLabel(text)))
  use <- bool.guard(is_address, Error(Address(text)))
  Ok(Host(name, port))
}

/// The checked text: the name, and the port unless it is 443.
pub fn host_name(host: Host) -> String {
  case host.port == https {
    True -> host.name
    False -> host.name <> ":" <> int.to_string(host.port)
  }
}

/// The name without the port.
pub fn bare_name(host: Host) -> String {
  host.name
}

pub fn port(host: Host) -> Int {
  host.port
}

/// Whether everything that `target` stands for is within `rule`.
fn covers(rule: Host, target: Host) -> Bool {
  rule.port == target.port
  && {
    rule.name == target.name
    || case rule.name, string.split_once(target.name, ".") {
      "*." <> base, Ok(#(label, rest)) -> label != "*" && rest == base
      _, _ -> False
    }
  }
}

/// What two lists of rules both allow. A wildcard stands for one label, so two
/// rules either share nothing or one is within the other.
fn shared(one: List(Host), other: List(Host)) -> List(Host) {
  let within = fn(these, those) {
    list.filter(these, fn(host) { list.any(those, covers(_, host)) })
  }
  list.append(within(one, other), within(other, one)) |> list.unique
}

fn read(names: List(String)) -> List(Host) {
  list.filter_map(names, host)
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
      Some(shared(read(names), read(others)) |> list.map(host_name))
  }
}

/// Those of the operator that the operation asks for, and never another one.
pub fn narrow(ceiling: List(Host), allowed: Allowed) -> List(Host) {
  case allowed {
    None -> ceiling
    Some(names) -> shared(ceiling, read(names))
  }
}

/// A connection that the proxy of a sandbox let through or refused.
pub type Decision {
  /// `at` counts nanoseconds from 1970.
  Decision(at: Int, text: String, refused: Bool)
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

/// An image in place of the default one: its name in the list of the operator
/// and the reference it stands for.
pub type AskedImage {
  AskedImage(name: String, reference: String)
}

/// Limits in place of the default ones, under their name.
pub type AskedSize {
  AskedSize(name: String, cpus: Int, memory_mb: Int)
}

/// What a sandbox is asked to be made with. `None` asks for nothing.
pub type Asked {
  Asked(image: Option(AskedImage), size: Option(AskedSize))
}

/// An image by its name and reference, a size by its name, processors and
/// memory.
pub fn asked(
  image: Option(#(String, String)),
  size: Option(#(String, Int, Int)),
) -> Asked {
  Asked(
    option.map(image, fn(image) { AskedImage(image.0, image.1) }),
    option.map(size, fn(size) { AskedSize(size.0, size.1, size.2) }),
  )
}

/// The names that a sandbox was made with.
pub type Made {
  Made(image: Option(String), size: Option(String))
}

/// The sandbox was made with something else than what is asked for.
pub type Misfit {
  OtherImage
  OtherSize
}

/// The labels of a sandbox that keep the names it was made with.
pub const image_label = "kumonren.dev/image"

pub const size_label = "kumonren.dev/size"

/// Whether a sandbox that was made like this has what is asked for. What is not
/// asked for fits every sandbox, and no sandbox yet fits every choice.
pub fn fits(made: Option(Made), asked: Asked) -> Result(Nil, Misfit) {
  case made {
    None -> Ok(Nil)
    Some(made) -> {
      let image = option.map(asked.image, fn(image) { image.name })
      let size = option.map(asked.size, fn(size) { size.name })
      use <- bool.guard(image != None && image != made.image, Error(OtherImage))
      use <- bool.guard(size != None && size != made.size, Error(OtherSize))
      Ok(Nil)
    }
  }
}

/// Whether the list names this host, as `name` or `name:port`, and the
/// operator allows it. A wildcard is no host to reach.
pub fn may_reach(
  ceiling: List(Host),
  allowed: Allowed,
  target: String,
) -> Bool {
  case host(target) {
    Ok(target) ->
      !string.starts_with(target.name, "*.")
      && list.any(narrow(ceiling, allowed), covers(_, target))
    Error(_) -> False
  }
}

/// What a driver tells of the running of a sandbox.
pub type Evidence {
  /// This driver keeps no such evidence.
  NotRecorded
  /// There is nothing to look at now.
  NoInstance
  /// `uid` tells one instance from another and is shown to nobody.
  Seen(uid: String, instance: Instance)
}

/// The state and the evidence of one observation.
pub type Look {
  Look(state: State, evidence: Evidence)
}
