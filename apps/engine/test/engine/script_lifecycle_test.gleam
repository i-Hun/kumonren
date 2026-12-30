//// The parked process must not outlive the supervisor that owns its mailbox.

import agent_loop
import engine/hub_client.{Turn}
import engine/launcher
import engine/personal_script
import engine/script_calls_fixture as fixture
import engine/turn
import gleam/list
import gleam/string

pub type Slow {
  Timeout(seconds: Int, test_of: fn() -> Nil)
}

const parked =
  "import os
with open('worker.info', 'w', encoding='utf-8') as marker:
    marker.write(f'{os.getpid()} {os.getppid()}')
call_tool('catalog/read', {'id': 'parked'})
with open('advanced', 'w', encoding='utf-8') as marker:
    marker.write('unexpected')
"

pub fn the_parked_worker_dies_when_its_supervisor_dies_test_() -> Slow {
  use <- Timeout(20)
  use fake, home <- fixture.home_with_directory
  let hub = fixture.hub(parked, fn(_) { fixture.waiting })
  assert fixture.run(hub, fake) == turn.Waiting

  // Signal only the two exact processes created by this fixture, using Linux
  // pidfds. On RED the worker gets reaped even though the assertion fails.
  let outcome =
    fixture.shell(
      home,
      "python3 - <<'PY'
import os, select, signal
from pathlib import Path
worker, supervisor = map(int, Path('worker.info').read_text().split())
assert os.getsid(worker) == supervisor == os.getsid(supervisor)
assert os.path.samefile(f'/proc/{worker}/cwd', '.')
assert os.path.samefile(f'/proc/{supervisor}/cwd', next(Path('.kumonren/scripts').iterdir()))
worker_fd, supervisor_fd = os.pidfd_open(worker), os.pidfd_open(supervisor)
signal.pidfd_send_signal(supervisor_fd, signal.SIGKILL)
watcher = select.poll()
watcher.register(worker_fd, select.POLLIN)
if not watcher.poll(2500):
    signal.pidfd_send_signal(worker_fd, signal.SIGKILL)
    assert watcher.poll(2500)
    raise AssertionError('parked Python survived its supervisor')
PY",
    )
  assert outcome == Ok("")
  assert fixture.run_claim(hub.send, fake.launcher, "new-claim")
    == turn.Answered
  assert list.map(fixture.sent(hub), fn(call) { call.0 }) == ["call/1"]
  assert fixture.shell(
      home,
      "test ! -e advanced && test -z \"$(ls -A .kumonren/scripts)\"",
    )
    == Ok("")
}

pub fn terminal_cleanup_reaps_only_that_turn_on_a_reused_home_test_() -> Slow {
  use <- Timeout(20)
  use fake, home <- fixture.home_with_directory
  let first = fixture.hub(parked, fn(_) { fixture.waiting })
  let next =
    fixture.hub(
      "with open('reused', 'w', encoding='utf-8') as marker:\n    marker.write('new turn')\ncall_tool('catalog/read', {'id': 'new'})",
      fn(_) { fixture.waiting },
    )
  let claim = personal_script.claimed
  let next_claim = Turn(..claim, id: "next-turn")
  let old_box = agent_loop.script_mailbox_path(claim.id, "call")
  let next_box = agent_loop.script_mailbox_path(next_claim.id, "call")
  assert fixture.run(first, fake) == turn.Waiting
  let assert Ok(_) = fixture.shell(home, "cp worker.info old-worker.info")
  assert fixture.run_turn(next.send, fake.launcher, next_claim) == turn.Waiting

  let clear =
    agent_loop.script_mailbox_path(claim.id, "call")
    |> agent_loop.script_mailbox_clear
  assert fixture.shell(home, clear) == Ok("")
  assert fixture.shell(home, clear)
    == Error(#(agent_loop.script_mailbox.missing, ""))
  let still_running =
    fixture.shell(
      home,
      "test ! -e "
        <> old_box
        <> " && flock -n -E 75 "
        <> next_box
        <> "/live true",
    )
  assert still_running == Error(#(75, ""))
  assert fixture.shell(home, "cat reused; test ! -e advanced") == Ok("new turn")
  assert fixture.shell(
      home,
      "python3 - <<'PY'
from pathlib import Path
for pid in Path('old-worker.info').read_text().split():
    stat = Path('/proc') / pid / 'stat'
    try:
        state = stat.read_text().rsplit(') ', 1)[1].split()[0]
    except FileNotFoundError:
        continue
    assert state == 'Z'
PY",
    )
    == Ok("")
  assert list.map(fixture.sent(first), fn(call) { call.0 }) == ["call/1"]
  assert list.map(fixture.sent(next), fn(call) { call.0 }) == ["call/1"]
}

pub fn cancellation_before_the_supervisor_starts_never_runs_python_test_() -> Slow {
  use <- Timeout(20)
  use fake, home <- fixture.home_with_directory
  let hub = fixture.hub(parked, fn(_) { fixture.waiting })
  let port =
    launcher.Launcher(..fake.launcher, run: fn(command, seconds) {
      case string.contains(command, "setsid bash -c") {
        False -> fake.launcher.run(command, seconds)
        True ->
          fake.launcher.run(
            "bash -c 'setsid() { : > cancel; command setsid \"$@\"; }; export -f setsid; exec bash -c \"$1\"' inject "
              <> "'"
              <> string.replace(command, "'", "'\"'\"'")
              <> "'",
            seconds,
          )
      }
    })
  assert fixture.run_with(hub.send, port) == turn.Answered
  assert fixture.sent(hub) == []
  assert fixture.shell(home, "test ! -e worker.info && test ! -e advanced")
    == Ok("")
}
