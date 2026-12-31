//// The service has no terminal. It leaves each question in a directory of the
//// account, and `machine review` shows it at a terminal and leaves the answer.

import cli/config
import cli/exit
import cli/machine
import cli/machine_command
import cli/view
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/io
import gleam/list
import gleam/result
import gleam/string
import simplifile

const pause = 200

/// Forgets the questions of an earlier run.
pub fn empty(directory: String) -> Result(Nil, simplifile.FileError) {
  use Nil <- result.try(case simplifile.delete(directory) {
    Error(simplifile.Enoent) -> Ok(Nil)
    other -> other
  })
  use Nil <- result.try(simplifile.create_directory_all(directory))
  simplifile.set_permissions_octal(directory, 0o700)
}

/// The side of the service.
pub fn ask(
  directory: String,
  prompt: String,
  deadline: machine_command.Deadline,
) -> machine_command.Reply {
  let name =
    directory <> "/" <> bit_array.base16_encode(crypto.strong_random_bytes(8))
  let reply = case put(name <> ".question", <<prompt:utf8>>) {
    Ok(Nil) -> answered(name <> ".answer", deadline)
    Error(_) -> machine_command.NoAnswer
  }
  let _ = simplifile.delete_all([name <> ".question", name <> ".answer"])
  reply
}

fn answered(
  path: String,
  deadline: machine_command.Deadline,
) -> machine_command.Reply {
  use <- bool.guard(machine_command.over(deadline), machine_command.NoAnswer)
  case simplifile.read_bits(path) {
    Ok(line) -> machine_command.Answer(line)
    Error(_) -> {
      process.sleep(pause)
      answered(path, deadline)
    }
  }
}

/// A reader never sees half of a file.
fn put(path: String, bytes: BitArray) -> Result(Nil, simplifile.FileError) {
  use Nil <- result.try(config.keep(path <> ".new", ""))
  use Nil <- result.try(simplifile.write_bits(path <> ".new", bytes))
  simplifile.rename(path <> ".new", path)
}

/// The side of the person, until the terminal closes.
pub fn run(directory: String) -> exit.Code {
  case machine.open_terminal() {
    Ok(answers) -> {
      io.println("Waiting for commands. Stop with Ctrl-C.")
      review(directory, answers)
    }
    Error(code) -> code
  }
}

pub fn review(
  directory: String,
  answers: Subject(machine_command.Reply),
) -> exit.Code {
  case questions(directory) {
    [] ->
      case process.receive(answers, pause) {
        Ok(machine_command.NoAnswer) -> machine.disconnected()
        Ok(machine_command.Answer(_)) | Error(Nil) -> review(directory, answers)
      }
    [name, ..] -> {
      let path = directory <> "/" <> name
      let deadline = machine_command.deadline(110_000)
      let reply = case simplifile.read(path <> ".question") {
        Ok(prompt) -> machine.ask(answers, view.clean(prompt), deadline)
        Error(_) -> machine_command.Answer(<<>>)
      }
      let waits = simplifile.is_file(path <> ".question") == Ok(True)
      case reply {
        machine_command.Answer(line) if waits ->
          case put(path <> ".answer", line) {
            Ok(Nil) -> {
              gone(path <> ".question", deadline)
              review(directory, answers)
            }
            Error(_) ->
              machine.stop("Cannot write to " <> directory, exit.Refused)
          }
        machine_command.Answer(_) -> {
          io.println("Too late: the service no longer waits for this command.")
          review(directory, answers)
        }
        machine_command.NoAnswer ->
          case machine_command.over(deadline) {
            True -> review(directory, answers)
            False -> machine.disconnected()
          }
      }
    }
  }
}

fn questions(directory: String) -> List(String) {
  simplifile.read_directory(directory)
  |> result.unwrap([])
  |> list.filter(string.ends_with(_, ".question"))
  |> list.map(string.drop_end(_, string.length(".question")))
}

/// Until the service took the answer, so that no question is asked twice.
fn gone(path: String, deadline: machine_command.Deadline) -> Nil {
  use <- bool.guard(machine_command.over(deadline), Nil)
  case simplifile.is_file(path) {
    Ok(True) -> {
      process.sleep(pause)
      gone(path, deadline)
    }
    Ok(False) | Error(_) -> Nil
  }
}
