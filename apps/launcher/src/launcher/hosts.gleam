//// The hosts that each sandbox may reach now. Operations of one sandbox can
//// run at the same time with different lists, as conversations of one person do,
//// so a sandbox gets only what all of them allow. A list is given to a sandbox
//// by one operation at a time: a late answer must not widen it again.
////
//// The book is in memory. After a restart a sandbox has no list until its next
//// operation.

import exception
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import sandbox

/// `None` is all that the operator allows.
pub type Allowed =
  Option(List(String))

pub opaque type Book {
  Book(name: process.Name(Message))
}

pub opaque type Message {
  Enter(sandbox: String, allowed: Allowed, turn: Subject(Allowed))
  Given(sandbox: String)
  Leave(sandbox: String, turn: Subject(Allowed))
  Current(sandbox: String, reply: Subject(Result(Allowed, Nil)))
}

type Entry {
  Entry(
    /// An operation is known by the subject on which it waits.
    running: Dict(Subject(Allowed), Allowed),
    /// The first one gives its list to the sandbox now.
    waiting: List(Subject(Allowed)),
    current: Allowed,
  )
}

type State {
  State(entries: Dict(String, Entry))
}

/// Every wait ends with the look at the driver before it, which has its own
/// limit.
const turn_ms = 600_000

const answer_ms = 5000

pub fn new() -> Book {
  Book(process.new_name("sandbox_hosts"))
}

pub fn supervised(book: Book) -> ChildSpecification(Nil) {
  supervision.worker(fn() { start(book) })
  |> supervision.map_data(fn(_) { Nil })
}

pub fn start(book: Book) -> actor.StartResult(Subject(Message)) {
  actor.new(State(dict.new()))
  |> actor.named(book.name)
  |> actor.on_message(fn(state, message) {
    actor.continue(answer(state, message))
  })
  |> actor.start
}

/// Runs `work` for the sandbox after `give` has given it the list that is in
/// force: what this operation allows and every other one that runs.
pub fn with(
  book: Book,
  name: String,
  allowed: Allowed,
  give give: fn(Allowed) -> Result(Nil, error),
  work work: fn() -> Result(value, error),
) -> Result(value, error) {
  let turn = process.new_subject()
  use <- exception.defer(fn() { process.send(inbox(book), Leave(name, turn)) })
  process.send(inbox(book), Enter(name, allowed, turn))
  let in_force = process.receive(turn, turn_ms) |> result.unwrap(None)
  let given = {
    use <- exception.defer(fn() { process.send(inbox(book), Given(name)) })
    give(in_force)
  }
  use _ <- result.try(given)
  work()
}

/// What a sandbox may reach now. An error for one that no operation has named.
pub fn current(book: Book, name: String) -> Result(Allowed, Nil) {
  process.call(inbox(book), answer_ms, Current(name, _))
}

fn answer(state: State, message: Message) -> State {
  case message {
    Enter(sandbox:, allowed:, turn:) -> {
      let entry = entry(state, sandbox)
      let running = dict.insert(entry.running, turn, allowed)
      let entry = Entry(..entry, running:)
      let waiting = list.append(entry.waiting, [turn])
      let entry = case entry.waiting {
        [] -> grant(Entry(..entry, waiting:))
        _ -> Entry(..entry, waiting:)
      }
      State(dict.insert(state.entries, sandbox, entry))
    }
    Given(sandbox:) -> {
      let entry = entry(state, sandbox)
      let entry = grant(Entry(..entry, waiting: list.drop(entry.waiting, 1)))
      State(dict.insert(state.entries, sandbox, entry))
    }
    Leave(sandbox:, turn:) -> {
      let entry = entry(state, sandbox)
      let entry = Entry(..entry, running: dict.delete(entry.running, turn))
      State(dict.insert(state.entries, sandbox, entry))
    }
    Current(sandbox:, reply:) -> {
      let found =
        dict.get(state.entries, sandbox)
        |> result.map(fn(entry) { entry.current })
      process.send(reply, found)
      state
    }
  }
}

/// Hands the first one in the line what all who run allow.
fn grant(entry: Entry) -> Entry {
  case entry.waiting {
    [] -> entry
    [turn, ..] -> {
      let in_force = list.fold(dict.values(entry.running), None, sandbox.both)
      process.send(turn, in_force)
      Entry(..entry, current: in_force)
    }
  }
}

fn entry(state: State, name: String) -> Entry {
  dict.get(state.entries, name)
  |> result.unwrap(Entry(dict.new(), [], None))
}

fn inbox(book: Book) -> Subject(Message) {
  process.named_subject(book.name)
}
