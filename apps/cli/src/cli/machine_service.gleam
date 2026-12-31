//// The connector as a background service of the person, under systemd.

import cli/config
import cli/exit
import cli/machine
import cli/machine_action.{
  type Action, Install, Review, Serve, Terminal, Uninstall,
}
import cli/machine_command
import cli/machine_policy
import cli/machine_review
import gleam/bool
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import shellout
import simplifile

const unit = "kumonren-machine.service"

pub fn run(action: Action) -> exit.Code {
  case action {
    Serve(directory) -> serve(directory)
    Terminal(url) -> {
      use directory <- with_directory
      machine.run(url, policies(directory))
    }
    Install(url) -> {
      use directory <- with_directory
      install(url, directory)
    }
    Uninstall -> {
      use directory <- with_directory
      uninstall(directory)
    }
    Review -> {
      use directory <- with_directory
      machine_review.run(questions(directory))
    }
  }
}

fn with_directory(next: fn(String) -> exit.Code) -> exit.Code {
  case config.client_directory() {
    Ok(directory) -> next(directory <> "/machine")
    Error(_) -> homeless()
  }
}

fn homeless() -> exit.Code {
  machine.stop("No place for the files of the connector: set HOME.", exit.Usage)
}

fn policies(directory: String) -> List(String) {
  [machine_policy.shared, own_policy(directory)]
}

fn own_policy(directory: String) -> String {
  directory <> "/policy"
}

fn questions(directory: String) -> String {
  directory <> "/review"
}

fn serve(directory: String) -> exit.Code {
  let read = fn(name) {
    simplifile.read(directory <> "/" <> name) |> result.map(string.trim)
  }
  case
    read("hub"),
    read("credential"),
    machine_review.empty(questions(directory))
  {
    Ok(url), Ok(credential), Ok(Nil) -> {
      use url <- machine.origin(url)
      io.println("Polling " <> url)
      machine.serve(url, credential, desk(directory))
    }
    _, _, _ ->
      machine.stop(
        "Cannot use " <> directory <> ": run `machine install` again.",
        exit.Usage,
      )
  }
}

/// The hub took the credential before any of these is called. `install` waits
/// for the mark of that.
pub fn desk(directory: String) -> machine.Desk {
  let mark = fn() {
    let _ = simplifile.create_file(connected(directory))
    Nil
  }
  machine.Desk(
    ask: fn(prompt, deadline) {
      mark()
      io.println("A command waits: run `machine review`.")
      machine_review.ask(questions(directory), prompt, deadline)
    },
    show: fn(text) {
      mark()
      Ok(io.println(text))
    },
    open: fn(milliseconds) {
      mark()
      process.sleep(milliseconds)
      True
    },
    policies: policies(directory),
  )
}

pub fn connected(directory: String) -> String {
  directory <> "/connected"
}

fn install(url: String, directory: String) -> exit.Code {
  use url <- machine.origin(url)
  case config.program(), config.services_directory() {
    None, _ ->
      machine.stop(
        "Only an installed kumonren-cli can run in the background. See docs/guide/machines.md.",
        exit.Usage,
      )
    Some(_), Error(_) -> homeless()
    Some(program), Ok(services) -> {
      let safe = quotable(program) && quotable(directory)
      let refused = fn() {
        machine.stop(
          "systemd cannot name this path: " <> program <> " or " <> directory,
          exit.Usage,
        )
      }
      use <- bool.lazy_guard(!safe, refused)
      use credential <- machine.redirected
      let file = services <> "/" <> unit
      let before = working(directory, file)
      let setup =
        Setup(url <> "\n", credential <> "\n", service(program, directory))
      case write(directory, file, setup) {
        Error(why) -> {
          let _ = option.map(before, write(directory, file, _))
          machine.stop(
            "Cannot write the files of the service: "
              <> simplifile.describe_error(why),
            exit.Refused,
          )
        }
        Ok(Nil) -> start(directory, file, before)
      }
    }
  }
}

/// What an install writes, file by file.
type Setup {
  Setup(hub: String, credential: String, service: String)
}

/// The setup that a failed install brings back. A failed or removed one is not
/// enabled.
fn working(directory: String, file: String) -> Option(Setup) {
  let read = fn(path) { simplifile.read(path) |> option.from_result }
  use hub <- option.then(read(directory <> "/hub"))
  use credential <- option.then(read(directory <> "/credential"))
  use service <- option.then(read(file))
  systemctl(["is-enabled", unit])
  |> option.from_result
  |> option.map(fn(_) { Setup(hub, credential, service) })
}

/// A policy that is there already stays.
fn write(
  directory: String,
  file: String,
  setup: Setup,
) -> Result(Nil, simplifile.FileError) {
  use Nil <- result.try(config.keep(directory <> "/hub", setup.hub))
  use Nil <- result.try(simplifile.set_permissions_octal(directory, 0o700))
  use Nil <- result.try(config.keep(
    directory <> "/credential",
    setup.credential,
  ))
  use there <- result.try(simplifile.is_file(own_policy(directory)))
  use Nil <- result.try(case there {
    True -> Ok(Nil)
    False -> config.keep(own_policy(directory), machine_policy.first)
  })
  config.keep(file, setup.service)
}

/// Inside double quotes these characters mean something to systemd.
fn quotable(path: String) -> Bool {
  !list.any(["\"", "\\", "%", "$", "\n"], string.contains(path, _))
}

/// A refused credential (6) or broken files (2) end the service. After any other
/// end systemd first stops what a command left running and then starts it again.
fn service(program: String, directory: String) -> String {
  "[Unit]
Description=Kumonren machine connector
StartLimitIntervalSec=0

[Service]
ExecStart=\"" <> program <> "\" machine serve \"" <> directory <> "\"
WorkingDirectory=%h
UMask=0077
Restart=always
RestartSec=5
RestartPreventExitStatus=2 6

[Install]
WantedBy=default.target
"
}

fn start(directory: String, file: String, before: Option(Setup)) -> exit.Code {
  let started = {
    use _ <- result.try(systemctl(["daemon-reload"]))
    use _ <- result.try(systemctl(["enable", unit]))
    use _ <- result.try(systemctl(["stop", unit]))
    use Nil <- result.try(
      deleted([connected(directory)])
      |> result.replace_error(#(1, "Cannot write to " <> directory <> ".")),
    )
    use _ <- result.try(systemctl(["start", unit]))
    // The start of Erlang and one request, which may take 10 seconds.
    answered(directory, machine_command.deadline(20_000))
  }
  case started {
    Ok(_) -> {
      io.println("The connector runs in the background.
Policy of this machine: " <> own_policy(directory) <> "
Answer its questions:   kumonren-cli machine review
Its log:                journalctl --user -u " <> unit <> "
To keep it running while you are signed out: loginctl enable-linger")
      exit.Success
    }
    Error(#(_, why)) -> {
      let now = case option.map(before, restore(directory, file, _)) {
        Some(Ok(_)) -> "The previous setup is back and started again."
        Some(Error(_)) | None -> switch_off(directory)
      }
      machine.stop(
        "The service does not reach the hub. "
          <> string.trim(why)
          <> "\nSee journalctl --user -u "
          <> unit
          <> "\n"
          <> now
          <> "\nThen run `machine install` again.",
        exit.Refused,
      )
    }
  }
}

fn restore(
  directory: String,
  file: String,
  setup: Setup,
) -> Result(String, #(Int, String)) {
  use _ <- result.try(systemctl(["stop", unit]))
  use Nil <- result.try(
    write(directory, file, setup)
    |> result.map_error(fn(why) { #(1, simplifile.describe_error(why)) }),
  )
  use _ <- result.try(systemctl(["daemon-reload"]))
  systemctl(["start", unit])
}

fn switch_off(directory: String) -> String {
  case systemctl(["disable", "--now", unit]) {
    Ok(_) -> "It is switched off. Its files stay in " <> directory <> "."
    Error(_) -> "It may still be on: systemctl --user disable --now " <> unit
  }
}

/// Until the hub took the credential. The service ends at the first refusal.
fn answered(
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

/// Leaves the policy, which the person wrote.
fn uninstall(directory: String) -> exit.Code {
  let stopped = systemctl(["disable", "--now", unit])
  let removed = {
    use services <- result.try(
      config.services_directory() |> result.replace_error(simplifile.Enoent),
    )
    [
      services <> "/" <> unit,
      directory <> "/credential",
      directory <> "/hub",
      connected(directory),
      questions(directory),
    ]
    |> deleted
  }
  let _ = systemctl(["daemon-reload"])
  case stopped, removed {
    Ok(_), Ok(Nil) -> {
      io.println("Removed. Revoke the machine in the hub too, under Machines.")
      exit.Success
    }
    Error(#(_, why)), _ ->
      machine.stop(
        "Cannot stop the service. " <> string.trim(why),
        exit.Refused,
      )
    Ok(_), Error(_) ->
      machine.stop("Cannot delete every file in " <> directory, exit.Refused)
  }
}

fn deleted(paths: List(String)) -> Result(Nil, simplifile.FileError) {
  use path <- list.try_each(paths)
  case simplifile.delete(path) {
    Error(simplifile.Enoent) -> Ok(Nil)
    other -> other
  }
}

fn systemctl(arguments: List(String)) -> Result(String, #(Int, String)) {
  shellout.command("systemctl", ["--user", ..arguments], ".", [])
}
