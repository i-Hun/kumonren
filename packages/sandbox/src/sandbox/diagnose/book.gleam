//// The last instance with an end of each sandbox that the launcher saw before
//// it removed it, so that a start does not lose how one before it ended. The
//// book is in memory and holds the newest ones only. A look from before the
//// sandbox was removed is not written after it: the writer takes a `mark`
//// before it looks. One count of all removals serves for that, because one per
//// name would grow for ever. So the removal of another sandbox in that moment
//// loses an end, which is better than showing one that was forgotten.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import sandbox/domain.{type Name}
import sandbox/words.{type Instance}

const answer_ms = 5000

/// How many sandboxes are remembered.
pub const limit = 500

pub opaque type Book {
  Book(name: process.Name(Message))
}

/// An instance and the uid that tells it from others.
pub type Kept {
  Kept(uid: String, instance: Instance)
}

pub type Message {
  Mark(reply: Subject(Int))
  Keep(Name, Kept, since: Int)
  Forget(Name)
  Ask(Name, reply: Subject(Option(Kept)))
}

/// Newest first in `order`. `removals` counts those of all sandboxes.
type State {
  State(kept: Dict(Name, Kept), order: List(Name), removals: Int)
}

/// Makes an atom, so call it once for a launcher and never in a loop.
pub fn new() -> Book {
  Book(process.new_name("sandbox_instances"))
}

/// Taken before a look whose instance may be kept.
pub fn mark(book: Book) -> Int {
  process.call(process.named_subject(book.name), answer_ms, Mark)
}

/// Not kept when a sandbox was removed since the `mark`.
pub fn keep(book: Book, name: Name, kept: Kept, since mark: Int) -> Nil {
  process.send(process.named_subject(book.name), Keep(name, kept, mark))
}

pub fn forget(book: Book, name: Name) -> Nil {
  process.send(process.named_subject(book.name), Forget(name))
}

pub fn last(book: Book, name: Name) -> Option(Kept) {
  process.call(process.named_subject(book.name), answer_ms, Ask(name, _))
}

pub fn supervised(book: Book) -> ChildSpecification(Nil) {
  supervision.worker(fn() {
    actor.new(State(dict.new(), [], 0))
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
    Mark(reply) -> {
      process.send(reply, state.removals)
      actor.continue(state)
    }
    Keep(name, instance, mark) ->
      case mark == state.removals {
        False -> actor.continue(state)
        True -> {
          let others = list.filter(state.order, fn(one) { one != name })
          let #(order, gone) = list.split([name, ..others], limit)
          let kept = dict.drop(dict.insert(state.kept, name, instance), gone)
          actor.continue(State(..state, kept:, order:))
        }
      }
    Forget(name) ->
      actor.continue(State(
        kept: dict.delete(state.kept, name),
        order: list.filter(state.order, fn(one) { one != name }),
        removals: state.removals + 1,
      ))
    Ask(name, reply) -> {
      process.send(reply, dict.get(state.kept, name) |> option.from_result)
      actor.continue(state)
    }
  }
}
