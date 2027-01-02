//// Counts the commands of one turn that may still run in its sandbox, and
//// closes the door for new ones. It is a process, because a stop kills the work
//// first and the calls of its tools die a moment later: without the door one of
//// them could still send a command. It also remembers when the turn last asked for
//// a checkpoint, so that most calls need not ask the sandbox.

import engine/renewal
import gleam/erlang/process.{type Pid, type Subject}
import gleam/option.{type Option, None, Some}

/// The door and the count of one turn. Every process of the turn may use it.
pub opaque type Commands {
  Commands(inbox: Subject(Message), counting: Pid)
}

type Message {
  Enter(Subject(Door))
  Leave(Subject(Nil))
  Close(Subject(Int))
  Saved(Int)
  LastSaved(Subject(Option(Int)))
}

type Door {
  Opened
  Shut
}

/// The process is linked, so it dies with the engine. `end` stops it.
pub fn start(open open: Int) -> Commands {
  let ready = process.new_subject()
  let counting =
    process.spawn(fn() {
      let inbox = process.new_subject()
      process.send(ready, inbox)
      count(inbox, open, Opened, None)
    })
  Commands(inbox: process.receive_forever(ready), counting:)
}

/// Whether a command may be sent. Ask right before it.
pub fn enter(commands: Commands) -> Bool {
  process.call_forever(commands.inbox, Enter) == Opened
}

/// The command has ended or never ran. Without a known outcome it stays open.
pub fn leave(commands: Commands) -> Nil {
  process.call_forever(commands.inbox, Leave)
}

/// Lets no new command in and tells how many may still run.
pub fn close(commands: Commands) -> Int {
  process.call_forever(commands.inbox, Close)
}

/// A checkpoint was asked for and has ended at `ms` of the monotonic clock.
pub fn saved(commands: Commands, at ms: Int) -> Nil {
  process.send(commands.inbox, Saved(ms))
}

pub fn last_saved(commands: Commands) -> Option(Int) {
  process.call_forever(commands.inbox, LastSaved)
}

/// Kills the counting process. Ask nothing of `commands` after it.
pub fn end(commands: Commands) -> Nil {
  renewal.stop(commands.counting)
}

fn count(
  inbox: Subject(Message),
  open: Int,
  door: Door,
  saved: Option(Int),
) -> Nil {
  case process.receive_forever(inbox) {
    Enter(reply) -> {
      process.send(reply, door)
      case door {
        Shut -> count(inbox, open, door, saved)
        Opened -> count(inbox, open + 1, door, saved)
      }
    }
    Leave(reply) -> {
      process.send(reply, Nil)
      count(inbox, open - 1, door, saved)
    }
    Close(reply) -> {
      process.send(reply, open)
      count(inbox, open, Shut, saved)
    }
    Saved(ms) -> count(inbox, open, door, Some(ms))
    LastSaved(reply) -> {
      process.send(reply, saved)
      count(inbox, open, door, saved)
    }
  }
}
