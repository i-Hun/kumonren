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
import cli/machine_setup
import gleam/bool
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile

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
  [machine_policy.shared, machine_setup.own_policy(directory)]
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
    let _ = simplifile.create_file(machine_setup.connected(directory))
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
      let file = services <> "/" <> machine_setup.unit
      let setup =
        machine_setup.Setup(
          url <> "\n",
          credential <> "\n",
          service(program, directory),
        )
      case machine_setup.working(directory, file) {
        Error(#(_, why)) ->
          machine.stop(
            "Cannot ask systemd about the service, so nothing is changed. "
              <> string.trim(why)
              <> "\nSign in as this user directly, not with su or sudo.",
            exit.Refused,
          )
        Ok(before) ->
          case machine_setup.write(directory, file, setup) {
            Error(why) ->
              machine.stop(
                "Cannot write the files of the service: "
                  <> simplifile.describe_error(why)
                  <> machine_setup.kept(directory, file, before),
                exit.Refused,
              )
            Ok(Nil) -> start(directory, file, before)
          }
      }
    }
  }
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

fn start(
  directory: String,
  file: String,
  before: Option(machine_setup.Previous),
) -> exit.Code {
  let started = {
    use _ <- result.try(machine_setup.systemctl(["daemon-reload"]))
    use _ <- result.try(machine_setup.systemctl(["enable", machine_setup.unit]))
    use _ <- result.try(machine_setup.systemctl(["stop", machine_setup.unit]))
    use Nil <- result.try(
      machine_setup.deleted([machine_setup.connected(directory)])
      |> result.replace_error(#(1, "Cannot write to " <> directory <> ".")),
    )
    use _ <- result.try(machine_setup.systemctl(["start", machine_setup.unit]))
    // The start of Erlang and one request, which may take 10 seconds.
    machine_setup.answered(directory, machine_command.deadline(20_000))
  }
  case started {
    Ok(_) -> {
      io.println("The connector runs in the background.
Policy of this machine: " <> machine_setup.own_policy(directory) <> "
Answer its questions:   kumonren-cli machine review
Its log:                journalctl --user -u " <> machine_setup.unit <> "
To keep it running while you are signed out: loginctl enable-linger")
      exit.Success
    }
    Error(#(_, why)) -> {
      let now = case before {
        Some(previous) -> machine_setup.restore(directory, file, previous)
        None -> {
          let off = machine_setup.switch_off()
          case machine_setup.deleted([directory <> "/credential"]) {
            Ok(Nil) -> off <> " Its credential is deleted."
            Error(_) -> off <> " Its files stay in " <> directory <> "."
          }
        }
      }
      machine.stop(
        "The service does not reach the hub. "
          <> string.trim(why)
          <> "\nSee journalctl --user -u "
          <> machine_setup.unit
          <> "\n"
          <> now
          <> "\nThen run `machine install` again.",
        exit.Refused,
      )
    }
  }
}

/// Leaves the policy, which the person wrote.
fn uninstall(directory: String) -> exit.Code {
  let stopped =
    machine_setup.systemctl(["disable", "--now", machine_setup.unit])
  let removed = {
    use services <- result.try(
      config.services_directory() |> result.replace_error(simplifile.Enoent),
    )
    [
      services <> "/" <> machine_setup.unit,
      directory <> "/credential",
      directory <> "/hub",
      machine_setup.connected(directory),
      questions(directory),
    ]
    |> machine_setup.deleted
  }
  let _ = machine_setup.systemctl(["daemon-reload"])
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
