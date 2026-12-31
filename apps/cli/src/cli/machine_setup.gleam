//// The files of the background service, and how a failed install brings the
//// previous ones back.

import cli/config
import cli/machine_command
import cli/machine_policy
import gleam/bool
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import shellout
import simplifile

pub const unit = "kumonren-machine.service"

pub fn connected(directory: String) -> String {
  directory <> "/connected"
}

pub fn own_policy(directory: String) -> String {
  directory <> "/policy"
}

/// What an install writes, file by file.
pub type Setup {
  Setup(hub: String, credential: String, service: String)
}

/// The setup that a failed install brings back.
pub type Previous {
  Previous(setup: Setup, running: Bool)
}

/// A failed or removed setup is not enabled. `show` answers for a missing unit
/// too, so an error means that systemd cannot be asked.
pub fn working(
  directory: String,
  file: String,
) -> Result(Option(Previous), #(Int, String)) {
  use state <- result.try(
    systemctl(["show", unit, "--property=ActiveState,UnitFileState"]),
  )
  let has = string.contains(state, _)
  use <- bool.guard(!has("ActiveState="), Error(#(1, state)))
  use <- bool.guard(!has("UnitFileState=enabled"), Ok(None))
  let running = !has("ActiveState=inactive") && !has("ActiveState=failed")
  let read = fn(path) { simplifile.read(path) |> option.from_result }
  Ok({
    use hub <- option.then(read(directory <> "/hub"))
    use credential <- option.then(read(directory <> "/credential"))
    use service <- option.map(read(file))
    Previous(Setup(hub, credential, service), running)
  })
}

fn files(
  directory: String,
  file: String,
  setup: Setup,
) -> List(#(String, String)) {
  [
    #(directory <> "/hub", setup.hub),
    #(directory <> "/credential", setup.credential),
    #(file, setup.service),
  ]
}

/// A policy that is there already stays.
pub fn write(
  directory: String,
  file: String,
  setup: Setup,
) -> Result(Nil, simplifile.FileError) {
  use Nil <- result.try(simplifile.create_directory_all(directory))
  use Nil <- result.try(simplifile.set_permissions_octal(directory, 0o700))
  use there <- result.try(simplifile.is_file(own_policy(directory)))
  use Nil <- result.try(case there {
    True -> Ok(Nil)
    False -> config.keep(own_policy(directory), machine_policy.first)
  })
  use entry <- list.try_each(files(directory, file, setup))
  config.keep(entry.0, entry.1)
}

/// Says what became of the previous setup. One failed step does not stop the
/// others: the refused credential must not stay.
pub fn restore(directory: String, file: String, previous: Previous) -> String {
  let stopped = systemctl(["stop", unit])
  use Nil <- brought_back(directory, file, previous)
  let back = "The previous setup is back"
  let reloaded = systemctl(["daemon-reload"])
  let done = case previous.running {
    False -> result.try(stopped, fn(_) { reloaded })
    True -> {
      let _ = deleted([connected(directory)])
      // Unlike `start`, it also replaces a service that did not stop.
      let restarted = systemctl(["restart", unit])
      result.try(reloaded, fn(_) { restarted })
    }
  }
  case done, previous.running {
    Error(#(_, why)), _ ->
      back
      <> ", but systemd did not take it. "
      <> string.trim(why)
      <> "\nRun: systemctl --user daemon-reload && systemctl --user restart "
      <> unit
    Ok(_), False -> back <> ". It was not running and is not started."
    Ok(_), True ->
      case answered(directory, machine_command.deadline(20_000)) {
        Ok(Nil) -> back <> " and reaches its hub."
        Error(_) -> back <> " and started, but does not reach its hub."
      }
  }
}

/// After a failed write, which the running service did not notice.
pub fn kept(
  directory: String,
  file: String,
  before: Option(Previous),
) -> String {
  case before {
    None -> ""
    Some(previous) ->
      "\n"
      <> brought_back(directory, file, previous, fn(_) {
        "The previous setup is kept."
      })
  }
}

/// A file that still has its text needs no write, which could fail again.
/// New and old files together could show a credential to the wrong hub.
fn brought_back(
  directory: String,
  file: String,
  previous: Previous,
  next: fn(Nil) -> String,
) -> String {
  let written =
    list.map(files(directory, file, previous.setup), fn(entry) {
      let #(path, text) = entry
      use <- bool.guard(simplifile.read(path) == Ok(text), Ok(Nil))
      config.keep(path, text)
    })
    |> result.all
  case written {
    Ok(_) -> next(Nil)
    Error(why) ->
      "The previous setup cannot be brought back: "
      <> simplifile.describe_error(why)
      <> " New and old files may be mixed in "
      <> directory
      <> ". "
      <> switch_off()
  }
}

pub fn switch_off() -> String {
  case systemctl(["disable", "--now", unit]) {
    Ok(_) -> "The service is switched off."
    Error(_) ->
      "The service may still be on: systemctl --user disable --now "
      <> unit
      <> "."
  }
}

/// Until the hub took the credential. The service ends at the first refusal.
pub fn answered(
  directory: String,
  deadline: machine_command.Deadline,
) -> Result(Nil, #(Int, String)) {
  case simplifile.is_file(connected(directory)) {
    Ok(True) -> Ok(Nil)
    Ok(False) | Error(_) -> {
      use <- bool.guard(
        machine_command.over(deadline),
        Error(#(1, "The hub does not answer.")),
      )
      use _ <- result.try(systemctl(["is-active", unit]))
      process.sleep(500)
      answered(directory, deadline)
    }
  }
}

pub fn deleted(paths: List(String)) -> Result(Nil, simplifile.FileError) {
  use path <- list.try_each(paths)
  case simplifile.delete(path) {
    Error(simplifile.Enoent) -> Ok(Nil)
    other -> other
  }
}

pub fn systemctl(arguments: List(String)) -> Result(String, #(Int, String)) {
  shellout.command("systemctl", ["--user", ..arguments], ".", [])
}
