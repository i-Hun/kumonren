//// A sandbox in memory behind the port of the launcher. A command may hang, and
//// then only a stop of the sandbox ends it, with an unknown outcome.

import agent_checkpoints
import agent_loop.{type SandboxFailure, type SandboxOutput}
import engine/launcher.{type Launcher, type State, Launcher}
import engine/plugins
import engine/project_context
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/string

pub type Outcome =
  Result(SandboxOutput, SandboxFailure)

pub type Answer {
  Now(Outcome)
  Hang
}

pub type Fake {
  Fake(
    launcher: Launcher,
    /// How many commands run now.
    hanging: fn() -> Int,
    pid: process.Pid,
  )
}

type Message {
  Start(Subject(Nil))
  Run(command: String, reply: Subject(Outcome))
  Stop(Subject(Nil))
  Look(Subject(State))
  Count(Subject(Int))
}

type Sandbox {
  Sandbox(state: State, hanging: List(Subject(Outcome)))
}

/// Every operation goes to `seen` before it has an effect: `start`, `stop`,
/// `state` and the text of a command. After a stop the sandbox is `Changing` for
/// one look.
pub fn start(
  in state: State,
  seen seen: Subject(String),
  answer answer: fn(String) -> Answer,
) -> Fake {
  let ready = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() {
      let inbox = process.new_subject()
      process.send(ready, inbox)
      loop(inbox, seen, answer, Sandbox(state, []))
    })
  let assert Ok(inbox) = process.receive(ready, within: 1000)
  Fake(
    launcher: Launcher(
      start: fn() { Ok(process.call(inbox, 1000, Start)) },
      run: fn(command, _) {
        let command = case is_checkpoint(command) {
          True -> ""
          False -> own_text(command)
        }
        process.call(inbox, 60_000, Run(command, _))
      },
      keyed: fn(_, _, _) { panic as "unexpected keyed command" },
      resume_keyed: fn(_) { panic as "unexpected keyed resume" },
      stop: fn() { Ok(process.call(inbox, 1000, Stop)) },
      state: fn() { Ok(process.call(inbox, 1000, Look)) },
    ),
    hanging: fn() { process.call(inbox, 1000, Count) },
    pid:,
  )
}

/// Whether the command takes a checkpoint before a change.
pub fn is_checkpoint(command: String) -> Bool {
  string.contains(command, agent_checkpoints.directory)
}

/// The command without the line that tells what a restart ended.
pub fn own_text(command: String) -> String {
  case
    string.starts_with(command, "[ ! -d .kumonren/jobs ]"),
    string.split_once(command, "\n")
  {
    True, Ok(#(_, rest)) -> rest
    _, _ -> command
  }
}

fn loop(
  inbox: Subject(Message),
  seen: Subject(String),
  answer: fn(String) -> Answer,
  sandbox: Sandbox,
) -> Nil {
  let guidance = project_context.guidance_command()
  let load = plugins.load_command()
  let next = case process.receive_forever(inbox) {
    // So does every checkpoint before a change. `checkpoint_test` is about it.
    Run(command:, reply:) if command == "" -> {
      let assert Now(outcome) = printed("")
      process.send(reply, outcome)
      sandbox
    }
    Start(reply) -> {
      process.send(seen, "start")
      process.send(reply, Nil)
      Sandbox(..sandbox, state: launcher.Running)
    }
    // Every new turn with a kept home looks for AGENTS.md. The tests that are
    // about that have a launcher of their own.
    Run(command:, reply:) if command == guidance || command == load -> {
      let assert Now(outcome) = printed("")
      process.send(reply, outcome)
      sandbox
    }
    Run(command:, reply:) if sandbox.state == launcher.Running -> {
      process.send(seen, command)
      case answer(command) {
        Now(outcome) -> {
          process.send(reply, outcome)
          sandbox
        }
        Hang -> Sandbox(..sandbox, hanging: [reply, ..sandbox.hanging])
      }
    }
    Run(command:, reply:) -> {
      process.send(seen, "not running: " <> command)
      process.send(reply, Error(agent_loop.sandbox_not_running))
      sandbox
    }
    Stop(reply) -> {
      process.send(seen, "stop")
      process.send(reply, Nil)
      list.each(sandbox.hanging, process.send(
        _,
        Error(agent_loop.sandbox_unavailable),
      ))
      Sandbox(state: launcher.Changing, hanging: [])
    }
    Look(reply) -> {
      process.send(seen, "state")
      process.send(reply, sandbox.state)
      case sandbox.state {
        launcher.Changing -> Sandbox(..sandbox, state: launcher.Stopped)
        launcher.Absent
        | launcher.Running
        | launcher.Stopped
        | launcher.Broken -> sandbox
      }
    }
    Count(reply) -> {
      process.send(reply, list.length(sandbox.hanging))
      sandbox
    }
  }
  loop(inbox, seen, answer, next)
}

pub fn printed(text: String) -> Answer {
  Now(
    Ok(agent_loop.sandbox_output(
      text:,
      exit_code: 0,
      ending: agent_loop.exited,
      extent: agent_loop.whole,
    )),
  )
}

pub fn received(seen: Subject(a)) -> List(a) {
  case process.receive(seen, within: 0) {
    Ok(item) -> [item, ..received(seen)]
    Error(Nil) -> []
  }
}
