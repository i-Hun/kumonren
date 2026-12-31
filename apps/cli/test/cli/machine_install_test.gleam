import cli/config
import cli/exit
import cli/machine_action
import cli/machine_policy
import cli/machine_service
import cli/machine_setup
import cli/workspace_test
import ffi
import gleam/bit_array
import gleam/list
import gleam/option
import gleam/string
import simplifile as fs

/// Runs in a VM of its own, whose environment and standard input are ours.
pub fn install() -> Int {
  machine_service.run(machine_action.Install("https://hub.example/"))
  |> exit.number
}

/// Installs under this home with a systemctl whose starts and `is-active` do
/// what these lines say. They find the files of the connector in $files. What
/// `show` answers is in $HOME/state. With $HOME/no-bus systemd cannot be asked.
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
if [ -e \"$HOME/no-bus\" ]; then echo 'No bus'; exit 1; fi
case $2 in
  start | restart) " <> start <> " ;;
  is-active) " <> is_active <> " ;;
  enable) printf '" <> on <> "' > \"$HOME/state\" ;;
  disable) rm -f \"$HOME/state\" ;;
  show) cat \"$HOME/state\" 2> /dev/null || printf 'ActiveState=inactive\\nUnitFileState=\\n' ;;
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
          <> "; exec erl +S 1:1 -pa build/dev/erlang/*/ebin -noshell -eval 'halt(cli@machine_install_test:install()).' < \"$1/secret\" 2>&1",
        "install",
        root,
      ],
      <<>>,
      bit_array.append,
    )
  let assert Ok(said) = bit_array.to_string(said)
  #(status, said)
}

const on = "ActiveState=active\\nUnitFileState=enabled\\n"

const asked =
  "--user show kumonren-machine.service --property=ActiveState,UnitFileState\n"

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
      asked
      <> "--user daemon-reload\n--user enable kumonren-machine.service\n--user stop kumonren-machine.service\n--user start kumonren-machine.service\n",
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
  // The hub refused this credential.
  assert fs.is_file(root <> "/.config/kumonren/machine/credential") == Ok(False)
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
  assert string.contains(said, "is back and started, but does not reach")
  assert !string.contains(said, "switched off")
  assert fs.read(own <> "/credential") == Ok(old)
  assert fs.read(own <> "/hub") == Ok("https://old.example\n")
  assert fs.read(unit) == Ok(service)
  assert fs.read(root <> "/started") == Ok(secret <> "\n" <> old)
  let assert Ok(calls) = fs.read(root <> "/calls")
  assert !string.contains(calls, "disable")
  assert string.ends_with(
    calls,
    "\n--user stop kumonren-machine.service\n--user daemon-reload\n--user restart kumonren-machine.service\n--user is-active kumonren-machine.service\n",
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

/// A home with a working service of an older credential.
fn worked(next: fn(String, String) -> Nil) -> Nil {
  use root <- workspace_test.project
  let own = root <> "/.config/kumonren/machine"
  assert installs(root, ": > \"$files/connected\"", ":", "").0 == 0
  let assert Ok(Nil) = fs.write(own <> "/credential", "old\n")
  let assert Ok(Nil) = fs.delete(root <> "/calls")
  next(root, own)
}

pub fn nothing_changes_while_systemd_cannot_be_asked_test() -> Nil {
  use root, own <- worked
  // As after `su`, which gives no user bus.
  let assert Ok(Nil) = fs.write(root <> "/no-bus", "")
  let #(status, said) = installs(root, ":", ":", "")
  assert status == 1
  assert string.contains(said, "nothing is changed")
  assert fs.read(own <> "/credential") == Ok("old\n")
  assert fs.read(root <> "/calls") == Ok(asked)
}

pub fn a_previous_service_that_reaches_its_hub_is_named_so_test() -> Nil {
  use root, own <- worked
  // The hub takes only the old credential.
  let start =
    "if grep -q old \"$files/credential\"; then : > \"$files/connected\"; fi"
  let #(status, said) = installs(root, start, "[ -e \"$files/connected\" ]", "")
  assert status == 1
  assert string.contains(said, "is back and reaches its hub")
  assert fs.read(own <> "/credential") == Ok("old\n")
}

pub fn a_failed_stop_does_not_keep_the_refused_credential_test() -> Nil {
  use root, own <- worked
  let #(status, said) = installs(root, ":", "false ;;\n  stop) false", "")
  assert status == 1
  assert string.contains(said, "is back")
  assert fs.read(own <> "/credential") == Ok("old\n")
}

pub fn a_stopped_service_is_not_started_by_a_failed_install_test() -> Nil {
  use root, own <- worked
  let assert Ok(Nil) =
    fs.write(root <> "/state", "ActiveState=inactive\nUnitFileState=enabled\n")
  let #(status, said) = installs(root, ":", "false", "")
  assert status == 1
  assert string.contains(said, "is not started")
  assert fs.read(own <> "/credential") == Ok("old\n")
  let assert Ok(calls) = fs.read(root <> "/calls")
  assert !string.contains(calls, "restart")
}

pub fn a_failed_restore_says_so_and_switches_off_test() -> Nil {
  use root, _ <- worked
  // Nothing can write a file where a directory is.
  let start = "rm \"$files/hub\"; mkdir \"$files/hub\""
  let #(status, said) = installs(root, start, "false", "")
  assert status == 1
  assert string.contains(said, "cannot be brought back")
  assert string.contains(said, "switched off")
  let assert Ok(calls) = fs.read(root <> "/calls")
  assert string.ends_with(calls, "disable --now kumonren-machine.service\n")
}

pub fn a_failed_write_puts_the_previous_files_back_test() -> Nil {
  use root <- workspace_test.project
  let file = root <> "/unit"
  let setup = machine_setup.Setup("hub\n", "old\n", "unit\n")
  let before = option.Some(machine_setup.Previous(setup, True))
  assert machine_setup.write(root, file, setup) == Ok(Nil)
  let assert Ok(Nil) = fs.write(root <> "/credential", "new\n")
  assert machine_setup.kept(root, file, before)
    == "\nThe previous setup is kept."
  assert fs.read(root <> "/credential") == Ok("old\n")
}

pub fn a_file_is_replaced_whole_or_not_at_all_test() -> Nil {
  use root <- workspace_test.project
  let assert Ok(Nil) = fs.write(root <> "/file", "old")
  // It still names the first file, which is never cut.
  let assert Ok(Nil) = fs.create_link(root <> "/file", root <> "/same")
  assert config.keep(root <> "/file", "new") == Ok(Nil)
  assert fs.read(root <> "/file") == Ok("new")
  assert fs.read(root <> "/same") == Ok("old")
  let assert Ok(Nil) = fs.create_directory(root <> "/directory")
  let assert Error(_) = config.keep(root <> "/directory", "secret")
  let assert Ok(left) = fs.read_directory(root)
  assert list.sort(left, string.compare) == ["directory", "file", "same"]
}

pub fn a_service_that_was_off_stays_off_test() -> Nil {
  use root, own <- worked
  let assert Ok(Nil) =
    fs.write(root <> "/state", "ActiveState=inactive\nUnitFileState=disabled\n")
  let #(status, said) = installs(root, ":", "false", "")
  assert status == 1
  assert string.contains(said, "switched off")
  assert fs.is_file(own <> "/credential") == Ok(False)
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
