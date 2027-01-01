//// Rules of a sandbox. Pure: no driver, network or clock.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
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
