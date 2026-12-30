//// The last instance with an end of each sandbox that the launcher saw before
//// it removed it, so that a start does not lose how one before it ended. The
//// book is in memory and holds the newest ones only.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import sandbox/domain.{type Instance, type Name}

const answer_ms = 5000

/// How many sandboxes are remembered.
pub const limit = 500

pub opaque type Book {
  Book(name: process.Name(Message))
}

pub type Message {
  Keep(Name, Instance)
  Forget(Name)
  Ask(Name, reply: Subject(Option(Instance)))
}

/// Newest first in `order`.
type State {
  State(kept: Dict(Name, Instance), order: List(Name))
}

/// Makes an atom, so call it once for a launcher and never in a loop.
pub fn new() -> Book {
  Book(process.new_name("sandbox_instances"))
}

pub fn keep(book: Book, name: Name, instance: Instance) -> Nil {
  process.send(process.named_subject(book.name), Keep(name, instance))
}

pub fn forget(book: Book, name: Name) -> Nil {
  process.send(process.named_subject(book.name), Forget(name))
}

pub fn last(book: Book, name: Name) -> Option(Instance) {
  process.call(process.named_subject(book.name), answer_ms, Ask(name, _))
}

pub fn supervised(book: Book) -> ChildSpecification(Nil) {
  supervision.worker(fn() {
    actor.new(State(dict.new(), []))
    |> actor.on_message(handle)
    |> actor.named(book.name)
    |> actor.start
    |> fn(started) {
      case started {
        Ok(actor.Started(pid:, ..)) -> Ok(actor.Started(pid:, data: Nil))
        Error(error) -> Error(error)
      }
    }
  })
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  case message {
    Keep(name, instance) -> {
      let order = [name, ..list.filter(state.order, fn(one) { one != name })]
      let #(order, gone) = list.split(order, limit)
      let kept = dict.drop(dict.insert(state.kept, name, instance), gone)
      actor.continue(State(kept:, order:))
    }
    Forget(name) ->
      actor.continue(State(
        kept: dict.delete(state.kept, name),
        order: list.filter(state.order, fn(one) { one != name }),
      ))
    Ask(name, reply) -> {
      process.send(reply, dict.get(state.kept, name) |> option.from_result)
      actor.continue(state)
    }
  }
}
