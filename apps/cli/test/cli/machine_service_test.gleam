import cli/config
import cli/exit
import cli/machine
import cli/machine_action
import cli/machine_command as local
import cli/machine_policy
import cli/machine_review
import cli/machine_service
import cli/workspace_test
import envoy
import ffi
import gleam/bit_array
import gleam/erlang/process
import gleam/list
import gleam/option
import gleam/string
import simplifile as fs

/// A desk whose person answers yes, and what it showed or asked.
fn desk(policy: String, told: process.Subject(String)) -> machine.Desk {
  machine.Desk(
    ask: fn(prompt, _) {
      process.send(told, "asked")
      case string.split_once(prompt, "\nType ") {
        Ok(#(_, tail)) -> local.Answer(<<string.slice(tail, 0, 8):utf8, 10>>)
        Error(Nil) -> local.Answer(<<"yes\n":utf8>>)
      }
    },
    show: fn(_) { Ok(process.send(told, "shown")) },
    open: fn(_) { True },
    policies: [policy],
  )
}

pub fn the_policy_adds_questions_and_never_takes_one_of_the_hub_away_test() -> Nil {
  use root <- workspace_test.project
  let policy = root <> "/policy"
  let assert Ok(Nil) = fs.write(policy, "printf a\n")
  let told = process.new_subject()
  let decide = fn(command, confirm) {
    let outcome =
      machine.decide(desk(policy, told), command, confirm, local.deadline(5000))
    let assert local.Known("Exit status: 0\n" <> _, True) = outcome
    let assert Ok(first) = process.receive(told, 0)
    let _ = process.receive(told, 0)
    first
  }
  assert decide("printf a", False) == "shown"
  assert decide("printf b", False) == "asked"
  assert decide("printf a", True) == "asked"
}

pub fn an_answer_reaches_the_service_through_the_directory_test() -> Nil {
  use root <- workspace_test.project
  let directory = root <> "/review"
  assert machine_review.empty(directory) == Ok(Nil)
  let marker = root <> "/marker"
  let answers = process.new_subject()
  let person = process.spawn_unlinked(fn() { machine_person(directory) })
  process.spawn(fn() {
    let deadline = local.deadline(5000)
    process.send(
      answers,
      local.respond("printf ran > '" <> marker <> "'", deadline, fn(prompt) {
        machine_review.ask(directory, prompt, deadline)
      }),
    )
  })
  assert process.receive(answers, 6000)
    == Ok(local.Known("Exit status: 0\n", True))
  process.kill(person)
  assert fs.read(marker) == Ok("ran")
  assert fs.read_directory(directory) == Ok([])
}

fn machine_person(directory: String) -> Nil {
  let assert Ok(files) = fs.read_directory(directory)
  list.filter(files, string.ends_with(_, ".question"))
  |> list.each(fn(file) {
    let path = directory <> "/" <> file
    let assert Ok(prompt) = fs.read(path)
    let line = case string.split_once(prompt, "\nType ") {
      Ok(#(_, tail)) -> string.slice(tail, 0, 8) <> "\n"
      Error(Nil) -> "yes\n"
    }
    let answer = string.replace(path, ".question", ".answer")
    let assert Ok(Nil) = fs.write(answer <> ".new", line)
    let assert Ok(Nil) = fs.rename(answer <> ".new", answer)
  })
  process.sleep(20)
  machine_person(directory)
}

pub fn review_ends_with_its_terminal_test() -> Nil {
  use root <- workspace_test.project
  let answers = process.new_subject()
  process.send(answers, local.NoAnswer)
  let assert exit.Refused = machine_review.review(root <> "/none", answers)
  Nil
}

pub fn nobody_at_review_means_no_test() -> Nil {
  use root <- workspace_test.project
  let directory = root <> "/review"
  assert machine_review.empty(directory) == Ok(Nil)
  assert machine_review.ask(directory, "?", local.deadline(300))
    == local.NoAnswer
  assert fs.read_directory(directory) == Ok([])
}

/// Runs in a VM of its own, whose environment and standard input are ours.
pub fn install() -> Nil {
  let code = machine_service.run(machine_action.Install("https://hub.example/"))
  let assert exit.Success = code
  Nil
}

pub fn one_command_installs_a_service_that_keeps_the_secret_private_test() -> Nil {
  use root <- workspace_test.project
  let secret = "machine_" <> string.repeat("a", 64)
  let assert Ok(Nil) = fs.create_directory_all(root <> "/bin")
  let stub = root <> "/bin/systemctl"
  let assert Ok(Nil) =
    fs.write(stub, "#!/bin/sh\necho \"$@\" >> \"$HOME/calls\"\n")
  let assert Ok(Nil) = fs.set_permissions_octal(stub, 0o700)
  let assert Ok(Nil) = fs.write(root <> "/secret", secret <> "\n")
  let run = fn() {
    ffi.run_executable(
      "/bin/sh",
      [
        "-c",
        "unset XDG_CONFIG_HOME KUMONREN_CONFIG; export HOME=\"$1\" PATH=\"$1/bin:$PATH\" KUMONREN_PROGRAM=/opt/k/kumonren-cli; exec erl +S 1:1 -pa build/dev/erlang/*/ebin -noshell -eval 'cli@machine_service_test:install(), halt().' < \"$1/secret\"",
        "install",
        root,
      ],
      <<>>,
      bit_array.append,
    )
  }
  let assert Ok(#(0, said)) = run()
  let assert Ok(said) = bit_array.to_string(said)
  assert !string.contains(said, secret)
  let own = root <> "/.config/kumonren/machine"
  let private = fn(path, mode) {
    let assert Ok(info) = fs.file_info(path)
    assert fs.file_info_permissions_octal(info) == mode
  }
  private(own, 0o700)
  private(own <> "/credential", 0o600)
  assert fs.read(own <> "/credential") == Ok(secret <> "\n")
  assert fs.read(own <> "/hub") == Ok("https://hub.example\n")
  assert fs.read(own <> "/policy") == Ok(machine_policy.first)
  let assert Ok(unit) =
    fs.read(root <> "/.config/systemd/user/kumonren-machine.service")
  assert string.contains(
    unit,
    "\nExecStart=\"/opt/k/kumonren-cli\" machine serve \"" <> own <> "\"\n",
  )
  // A refused credential ends the service for good.
  let refused = string.inspect(exit.number(exit.NotSignedIn))
  assert string.contains(unit, "\nRestartPreventExitStatus=2 " <> refused)
  assert !string.contains(unit, secret)
  assert fs.read(root <> "/calls")
    == Ok(
      "--user daemon-reload\n--user enable kumonren-machine.service\n--user restart kumonren-machine.service\n--user is-active kumonren-machine.service\n",
    )
  // Again, as after a new registration: the policy of the person stays.
  let assert Ok(Nil) = fs.write(own <> "/policy", "ls\n")
  let assert Ok(#(0, _)) = run()
  assert fs.read(own <> "/policy") == Ok("ls\n")
}

pub fn only_the_package_installs_a_service_test() -> Nil {
  envoy.unset("KUMONREN_PROGRAM")
  let assert exit.Usage =
    machine_service.run(machine_action.Install("https://hub.example"))
  let assert exit.Usage =
    machine_service.run(machine_action.Install("http://hub.example"))
  assert config.program() == option.None
}
