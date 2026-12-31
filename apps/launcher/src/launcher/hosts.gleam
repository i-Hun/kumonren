//// The hosts that each sandbox may reach now. Operations of one sandbox can
//// run at the same time with different lists, as conversations of one person do,
//// so a sandbox gets only what all of them allow. A list is given to a sandbox
//// by one operation at a time: a late answer must not widen it again.
////
//// The book is in memory. After a restart a sandbox has no list until its next
//// operation. It monitors whoever runs an operation, so one that is killed
//// leaves the line and takes its list along.
////
//// A launcher that stops goes on with its commands while the next one is already
//// the proxy, so it hands over their lists. The next one counts each as one more
//// operation, for as long as such a command may still run.

import exception
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Monitor, type Pid, type Subject}
import gleam/list
import gleam/option.{type Option, None}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import sandbox

/// `None` is all that the operator allows.
pub type Allowed =
  Option(List(String))

/// No operation has named this sandbox since the start of the launcher.
pub type NoList {
  NoOperation
}

pub opaque type Book {
  Book(name: process.Name(Message), turn_ms: Int)
}

pub opaque type Message {
  Enter(sandbox: String, allowed: Allowed, turn: Turn, caller: Pid)
  Given(sandbox: String, turn: Turn)
  Leave(sandbox: String, turn: Turn)
  Gone(process.Down)
  Current(sandbox: String, reply: Subject(Result(Allowed, NoList)))
  Running(reply: Subject(List(#(String, Allowed))))
}

/// An operation is known by the subject on which it waits.
type Turn =
  Subject(Allowed)

type Entry {
  Entry(
    running: Dict(Turn, Allowed),
    /// The first one gives its list to the sandbox now.
    waiting: List(Turn),
    current: Allowed,
  )
}

type State {
  State(entries: Dict(String, Entry), callers: Dict(Monitor, #(String, Turn)))
}

/// Every wait ends with the look at the driver before it, which has its own
/// limit.
const turn_ms = 600_000

const answer_ms = 5000

pub fn new() -> Book {
  new_waiting(turn_ms)
}

/// A book in which an operation waits this long for its turn.
pub fn new_waiting(turn_ms: Int) -> Book {
  Book(process.new_name("sandbox_hosts"), turn_ms)
}

/// `handed` holds what `running` told in the launcher before this one, and
/// `keep_ms` how long its commands may still run.
pub fn supervised(
  book: Book,
  handed: List(#(String, Allowed)),
  keep_ms: Int,
) -> ChildSpecification(Nil) {
  supervision.worker(fn() { start_after(book, handed, keep_ms) })
  |> supervision.map_data(fn(_) { Nil })
}

pub fn start(book: Book) -> actor.StartResult(Nil) {
  start_after(book, [], 0)
}

pub fn start_after(
  book: Book,
  handed: List(#(String, Allowed)),
  keep_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(subject) {
    let selector =
      process.new_selector()
      |> process.select(subject)
      |> process.select_monitors(Gone)
    let entries =
      list.map(handed, fn(one) {
        let #(sandbox, allowed) = one
        let turn = process.new_subject()
        process.send_after(subject, keep_ms, Leave(sandbox, turn))
        let running = dict.from_list([#(turn, allowed)])
        #(sandbox, Entry(running:, waiting: [], current: allowed))
      })
    actor.initialised(State(dict.from_list(entries), dict.new()))
    |> actor.selecting(selector)
    |> actor.returning(Nil)
    |> Ok
  })
  |> actor.named(book.name)
  |> actor.on_message(fn(state, message) {
    actor.continue(answer(state, message))
  })
  |> actor.start
}

/// Runs `work` for the sandbox after `give` has given it the list that is in
/// force: what this operation allows and every other one that runs. Whoever gets
/// no turn in time runs neither and gets `busy`.
pub fn with(
  book: Book,
  name: String,
  allowed: Allowed,
  busy busy: error,
  give give: fn(Allowed) -> Result(Nil, error),
  work work: fn() -> Result(value, error),
) -> Result(value, error) {
  let turn = process.new_subject()
  use <- exception.defer(fn() { process.send(inbox(book), Leave(name, turn)) })
  process.send(inbox(book), Enter(name, allowed, turn, process.self()))
  case process.receive(turn, book.turn_ms) {
    Error(Nil) -> Error(busy)
    Ok(in_force) -> {
      let given = {
        use <- exception.defer(fn() {
          process.send(inbox(book), Given(name, turn))
        })
        give(in_force)
      }
      use _ <- result.try(given)
      work()
    }
  }
}

/// Starts the sandbox with the list that is in force. It holds the turn until
/// the sandbox runs, so no list is written over a later one.
pub fn start_with(
  book: Book,
  name: String,
  allowed: Allowed,
  busy busy: error,
  start start: fn(Allowed) -> Result(Nil, error),
) -> Result(Nil, error) {
  with(book, name, allowed, busy:, give: start, work: fn() { Ok(Nil) })
}

/// `with` for a sandbox that must fit what the operation asks for. `fits` is
/// asked before the operation enters the book, so a refused one changes no
/// hosts, and again in its turn, for a sandbox that was made meanwhile.
pub fn with_fitting(
  book: Book,
  name: String,
  allowed: Allowed,
  busy busy: error,
  fits fits: fn() -> Result(Nil, error),
  give give: fn(Allowed) -> Result(Nil, error),
  work work: fn() -> Result(value, error),
) -> Result(value, error) {
  use _ <- result.try(fits())
  let give = fn(in_force) {
    use _ <- result.try(fits())
    give(in_force)
  }
  with(book, name, allowed, busy:, give:, work:)
}

/// `start_with` with the same look before it. A sandbox that the start replaces
/// need not fit; `start` itself checks one that appears meanwhile.
pub fn start_fitting(
  book: Book,
  name: String,
  allowed: Allowed,
  busy busy: error,
  fits fits: fn() -> Result(Nil, error),
  replaced replaced: fn() -> Bool,
  start start: fn(Allowed) -> Result(Nil, error),
) -> Result(Nil, error) {
  use _ <- result.try(case fits() {
    Ok(Nil) -> Ok(Nil)
    Error(refusal) ->
      case replaced() {
        True -> Ok(Nil)
        False -> Error(refusal)
      }
  })
  start_with(book, name, allowed, busy:, start:)
}

/// What a sandbox may reach now. An error for one that no operation has named.
pub fn current(book: Book, name: String) -> Result(Allowed, NoList) {
  process.call(inbox(book), answer_ms, Current(name, _))
}

/// The sandboxes with an operation now, and what all of its operations allow.
pub fn running(book: Book) -> List(#(String, Allowed)) {
  case process.named(book.name) {
    Ok(_) -> process.call(inbox(book), answer_ms, Running)
    // The launcher stops before it has begun.
    Error(Nil) -> []
  }
}

fn answer(state: State, message: Message) -> State {
  case message {
    Enter(sandbox:, allowed:, turn:, caller:) -> {
      let callers =
        dict.insert(state.callers, process.monitor(caller), #(sandbox, turn))
      let entry = entry(state, sandbox)
      let running = dict.insert(entry.running, turn, allowed)
      let waiting = list.append(entry.waiting, [turn])
      let entered = Entry(..entry, running:, waiting:)
      let entered = case entry.waiting {
        [] -> grant(entered)
        _ -> entered
      }
      State(dict.insert(state.entries, sandbox, entered), callers)
    }
    Given(sandbox:, turn:) -> {
      let entry = entry(state, sandbox)
      let entry = case entry.waiting {
        [first, ..rest] if first == turn -> grant(Entry(..entry, waiting: rest))
        _ -> entry
      }
      State(..state, entries: dict.insert(state.entries, sandbox, entry))
    }
    Leave(sandbox:, turn:) -> {
      let callers =
        dict.filter(state.callers, fn(monitor, held) {
          case held.1 == turn {
            True -> {
              process.demonitor_process(monitor)
              False
            }
            False -> True
          }
        })
      leave(State(..state, callers:), sandbox, turn)
    }
    Gone(process.ProcessDown(monitor:, ..)) ->
      case dict.get(state.callers, monitor) {
        Ok(#(sandbox, turn)) -> {
          let callers = dict.delete(state.callers, monitor)
          leave(State(..state, callers:), sandbox, turn)
        }
        Error(Nil) -> state
      }
    Gone(process.PortDown(..)) -> state
    Current(sandbox:, reply:) -> {
      let found =
        dict.get(state.entries, sandbox)
        |> result.map(fn(entry) { entry.current })
        |> result.replace_error(NoOperation)
      process.send(reply, found)
      state
    }
    Running(reply:) -> {
      dict.filter(state.entries, fn(_, entry) { !dict.is_empty(entry.running) })
      |> dict.map_values(fn(_, entry) { in_force(entry) })
      |> dict.to_list
      |> process.send(reply, _)
      state
    }
  }
}

fn leave(state: State, sandbox: String, turn: Turn) -> State {
  let entry = entry(state, sandbox)
  let running = dict.delete(entry.running, turn)
  let waiting = list.filter(entry.waiting, fn(other) { other != turn })
  let left = Entry(..entry, running:, waiting:)
  // The next one in the line must not wait for one that is gone.
  let left = case list.first(entry.waiting) == Ok(turn) {
    True -> grant(left)
    False -> left
  }
  State(..state, entries: dict.insert(state.entries, sandbox, left))
}

/// Hands the first one in the line what all who run allow.
fn grant(entry: Entry) -> Entry {
  case entry.waiting {
    [] -> entry
    [turn, ..] -> {
      let in_force = in_force(entry)
      process.send(turn, in_force)
      Entry(..entry, current: in_force)
    }
  }
}

fn in_force(entry: Entry) -> Allowed {
  list.fold(dict.values(entry.running), None, sandbox.both)
}

fn entry(state: State, name: String) -> Entry {
  dict.get(state.entries, name)
  |> result.unwrap(Entry(dict.new(), [], None))
}

fn inbox(book: Book) -> Subject(Message) {
  process.named_subject(book.name)
}
