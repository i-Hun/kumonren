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
  let show = fn(_) { Ok(Nil) }
  let assert exit.Refused =
    machine_review.review(root <> "/none", answers, show)
  Nil
}

pub fn an_expired_question_makes_room_for_the_next_one_test() -> Nil {
  use root <- workspace_test.project
  let answers = process.new_subject()
  let shown = process.new_subject()
  let ask = fn(name) {
    fs.write(root <> "/" <> name <> ".question", name <> "?")
  }
  assert ask("first") == Ok(Nil)
  let person =
    process.spawn_unlinked(fn() {
      let own = process.new_subject()
      process.send(answers, own)
      machine_review.review(root, own, fn(text) {
        Ok(process.send(shown, text))
      })
    })
  let assert Ok(_) = process.receive(answers, 1000)
  assert process.receive(shown, 1000) == Ok("first?")
  // The service gave up on it. Nobody typed anything.
  let assert Ok(Nil) = fs.delete(root <> "/first.question")
  assert ask("second") == Ok(Nil)
  assert process.receive(shown, 3000) == Ok("second?")
  process.kill(person)
}

pub fn the_service_tells_when_the_hub_took_its_credential_test() -> Nil {
  use root <- workspace_test.project
  let desk = machine_service.desk(root)
  let there = fn() { fs.is_file(machine_service.connected(root)) }
  assert there() == Ok(False)
  assert desk.open(0)
  assert there() == Ok(True)
  assert desk.open(0)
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
pub fn install() -> Int {
  machine_service.run(machine_action.Install("https://hub.example/"))
  |> exit.number
}

/// Installs under this home with a systemctl whose `start` and `is-active` do
/// what these lines say. They find the files of the connector in $files.
fn installs(
  root: String,
  start: String,
  is_active: String,
  settings: String,
) -> #(Int, String) {
  let assert Ok(Nil) = fs.create_directory_all(root <> "/bin")
  let stub = root <> "/bin/systemctl"
  let assert Ok(Nil) = fs.write(stub, "#!/bin/sh
echo \"$@\" >> \"$HOME/calls\"
files=$(sed -n 's/^ExecStart=.* machine serve \"\\(.*\\)\"$/\\1/p' \"$HOME/.config/systemd/user/kumonren-machine.service\")
case $2 in
  start) " <> start <> " ;;
  is-active) " <> is_active <> " ;;
esac
")
  let assert Ok(Nil) = fs.set_permissions_octal(stub, 0o700)
  let assert Ok(Nil) = fs.write(root <> "/secret", secret <> "\n")
  let assert Ok(#(status, said)) =
    ffi.run_executable(
      "/bin/sh",
      [
        "-c",
        "unset XDG_CONFIG_HOME KUMONREN_CONFIG; export HOME=\"$1\" PATH=\"$1/bin:$PATH\" KUMONREN_PROGRAM=/opt/k/kumonren-cli "
          <> settings
          <> "; exec erl +S 1:1 -pa build/dev/erlang/*/ebin -noshell -eval 'halt(cli@machine_service_test:install()).' < \"$1/secret\" 2>&1",
        "install",
        root,
      ],
      <<>>,
      bit_array.append,
    )
  let assert Ok(said) = bit_array.to_string(said)
  #(status, said)
}

const secret =
  "machine_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

pub fn one_command_installs_a_service_that_keeps_the_secret_private_test() -> Nil {
  use root <- workspace_test.project
  let run = fn() { installs(root, ": > \"$files/connected\"", ":", "") }
  let #(status, said) = run()
  assert status == 0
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
      "--user daemon-reload\n--user enable kumonren-machine.service\n--user stop kumonren-machine.service\n--user start kumonren-machine.service\n",
    )
  // Again, as after a new registration: the policy of the person stays.
  let assert Ok(Nil) = fs.write(own <> "/policy", "ls\n")
  assert run().0 == 0
  assert fs.read(own <> "/policy") == Ok("ls\n")
}

pub fn a_service_that_fails_late_is_switched_off_test() -> Nil {
  use root <- workspace_test.project
  // A slow hub refuses the credential three seconds after the start.
  let start = "(sleep 3; : > \"$HOME/dead\") > /dev/null 2>&1 &"
  let #(status, said) = installs(root, start, "[ ! -e \"$HOME/dead\" ]", "")
  assert status == 1
  assert string.contains(said, "switched off")
  let assert Ok(calls) = fs.read(root <> "/calls")
  assert string.ends_with(
    calls,
    "\n--user disable --now kumonren-machine.service\n",
  )
}

pub fn a_failed_install_brings_the_working_service_back_test() -> Nil {
  use root <- workspace_test.project
  let own = root <> "/.config/kumonren/machine"
  let unit = root <> "/.config/systemd/user/kumonren-machine.service"
  assert installs(root, ": > \"$files/connected\"", ":", "").0 == 0
  // What an older client left. The new credential is the refused one.
  let old = "machine_" <> string.repeat("b", 64) <> "\n"
  let assert Ok(Nil) = fs.write(own <> "/credential", old)
  let assert Ok(Nil) = fs.write(own <> "/hub", "https://old.example\n")
  let assert Ok(Nil) = fs.append(unit, "# old\n")
  let assert Ok(service) = fs.read(unit)
  let assert Ok(Nil) = fs.delete(root <> "/calls")
  let start = "cat \"$files/credential\" >> \"$HOME/started\""
  let #(status, said) = installs(root, start, "false", "")
  assert status == 1
  assert string.contains(said, "previous")
  assert !string.contains(said, "switched off")
  assert fs.read(own <> "/credential") == Ok(old)
  assert fs.read(own <> "/hub") == Ok("https://old.example\n")
  assert fs.read(unit) == Ok(service)
  assert fs.read(root <> "/started") == Ok(secret <> "\n" <> old)
  let assert Ok(calls) = fs.read(root <> "/calls")
  assert !string.contains(calls, "disable")
  assert string.ends_with(
    calls,
    "\n--user stop kumonren-machine.service\n--user daemon-reload\n--user start kumonren-machine.service\n",
  )
}

pub fn files_that_cannot_be_written_leave_the_working_ones_test() -> Nil {
  use root <- workspace_test.project
  let own = root <> "/.config/kumonren/machine"
  let run = fn() { installs(root, ": > \"$files/connected\"", ":", "").0 }
  assert run() == 0
  let assert Ok(Nil) = fs.write(own <> "/credential", "old\n")
  // Nothing can write a file where a directory is.
  let assert Ok(Nil) = fs.delete(own <> "/policy")
  let assert Ok(Nil) = fs.create_directory(own <> "/policy")
  assert run() == 1
  assert fs.read(own <> "/credential") == Ok("old\n")
}

pub fn a_service_that_was_off_stays_off_test() -> Nil {
  use root <- workspace_test.project
  // The first try leaves its files, which never worked.
  let run = fn() { installs(root, ":", "false ;;\n  is-enabled) false", "") }
  assert run().0 == 1
  let #(status, said) = run()
  assert status == 1
  assert string.contains(said, "switched off")
}

pub fn a_relative_setting_gives_the_service_a_whole_path_test() -> Nil {
  use root <- workspace_test.project
  let assert Ok(here) = fs.current_directory()
  let assert Ok(#("", relative)) = string.split_once(root, here <> "/")
  let settings = "KUMONREN_CONFIG=" <> relative <> "/own/client.json"
  let #(status, _) = installs(root, ": > \"$files/connected\"", ":", settings)
  assert status == 0
  let assert Ok(unit) =
    fs.read(root <> "/.config/systemd/user/kumonren-machine.service")
  assert string.contains(unit, "serve \"" <> root <> "/own/machine\"\n")
}

pub fn only_the_package_installs_a_service_test() -> Nil {
  envoy.unset("KUMONREN_PROGRAM")
  let assert exit.Usage =
    machine_service.run(machine_action.Install("https://hub.example"))
  let assert exit.Usage =
    machine_service.run(machine_action.Install("http://hub.example"))
  assert config.program() == option.None
}
