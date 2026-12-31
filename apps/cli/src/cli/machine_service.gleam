//// The connector as a background service of the person, under systemd.

import cli/config
import cli/exit
import cli/machine
import cli/machine_action.{
  type Action, Install, Review, Serve, Terminal, Uninstall,
}
import cli/machine_policy
import cli/machine_review
import gleam/bool
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{None, Some}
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
      machine.serve(
        url,
        credential,
        machine.Desk(
          ask: fn(prompt, deadline) {
            io.println("A command waits: run `machine review`.")
            machine_review.ask(questions(directory), prompt, deadline)
          },
          show: fn(text) { Ok(io.println(text)) },
          open: fn(milliseconds) {
            process.sleep(milliseconds)
            True
          },
          policies: policies(directory),
        ),
      )
    }
    _, _, _ ->
      machine.stop(
        "Cannot use " <> directory <> ": run `machine install` again.",
        exit.Usage,
      )
  }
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
      let text = service(program, directory)
      case write(directory, url, credential, services, text) {
        Error(why) ->
          machine.stop(
            "Cannot write the files of the service: "
              <> simplifile.describe_error(why),
            exit.Refused,
          )
        Ok(Nil) -> start(directory)
      }
    }
  }
}

/// A policy that is there already stays.
fn write(
  directory: String,
  url: String,
  credential: String,
  services: String,
  text: String,
) -> Result(Nil, simplifile.FileError) {
  use Nil <- result.try(config.keep(directory <> "/hub", url <> "\n"))
  use Nil <- result.try(simplifile.set_permissions_octal(directory, 0o700))
  use Nil <- result.try(config.keep(
    directory <> "/credential",
    credential <> "\n",
  ))
  use there <- result.try(simplifile.is_file(own_policy(directory)))
  use Nil <- result.try(case there {
    True -> Ok(Nil)
    False -> config.keep(own_policy(directory), machine_policy.first)
  })
  config.keep(services <> "/" <> unit, text)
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

fn start(directory: String) -> exit.Code {
  let started = {
    use _ <- result.try(systemctl(["daemon-reload"]))
    use _ <- result.try(systemctl(["enable", unit]))
    use _ <- result.try(systemctl(["restart", unit]))
    // The first request tells whether the hub takes the credential.
    process.sleep(2000)
    systemctl(["is-active", unit])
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
    Error(#(_, why)) ->
      machine.stop(
        "The service does not run. "
          <> string.trim(why)
          <> "\nSee journalctl --user -u "
          <> unit,
        exit.Refused,
      )
  }
}

/// Leaves the policy, which the person wrote.
fn uninstall(directory: String) -> exit.Code {
  let stopped = systemctl(["disable", "--now", unit])
  let deleted = {
    use services <- result.try(
      config.services_directory() |> result.replace_error(Nil),
    )
    [
      services <> "/" <> unit,
      directory <> "/credential",
      directory <> "/hub",
      questions(directory),
    ]
    |> list.try_each(fn(path) {
      case simplifile.delete(path) {
        Ok(Nil) | Error(simplifile.Enoent) -> Ok(Nil)
        Error(_) -> Error(Nil)
      }
    })
  }
  let _ = systemctl(["daemon-reload"])
  case stopped, deleted {
    Ok(_), Ok(Nil) -> {
      io.println("Removed. Revoke the machine in the hub too, under Machines.")
      exit.Success
    }
    Error(#(_, why)), _ ->
      machine.stop(
        "Cannot stop the service. " <> string.trim(why),
        exit.Refused,
      )
    Ok(_), Error(Nil) ->
      machine.stop("Cannot delete every file in " <> directory, exit.Refused)
  }
}

fn systemctl(arguments: List(String)) -> Result(String, #(Int, String)) {
  shellout.command("systemctl", ["--user", ..arguments], ".", [])
}
