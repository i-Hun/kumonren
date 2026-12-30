//// A bucket in the memory of a process, for tests of what uses objects.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import objects/domain
import objects/ports.{type Bucket, type Failure, type Page, Bucket}

const timeout_ms = 5000

type Message {
  Put(name: String, content: BitArray, reply: Subject(Nil))
  Get(name: String, reply: Subject(Option(BitArray)))
  Delete(name: String, reply: Subject(Nil))
  List(after: String, reply: Subject(Page))
}

/// The process is linked to the one that made the bucket, so it ends with a test.
pub fn bucket() -> Bucket {
  let started = process.new_subject()
  process.spawn(fn() {
    let inbox = process.new_subject()
    process.send(started, inbox)
    serve(inbox, dict.new())
  })
  let inbox = process.receive(started, timeout_ms) |> option.from_result
  Bucket(
    put: fn(name, content) { ask(inbox, Put(name, content, _)) },
    get: fn(name) { ask(inbox, Get(name, _)) },
    delete: fn(name) { ask(inbox, Delete(name, _)) },
    list: fn(after) { ask(inbox, List(after, _)) },
    check: fn() { Ok(Nil) },
    earlier: None,
  )
}

fn ask(
  inbox: Option(Subject(Message)),
  message: fn(Subject(answer)) -> Message,
) -> Result(answer, Failure) {
  case inbox {
    None -> Error(ports.Unavailable)
    Some(inbox) -> {
      let reply = process.new_subject()
      process.send(inbox, message(reply))
      process.receive(reply, timeout_ms)
      |> result.replace_error(ports.Unavailable)
    }
  }
}

fn serve(inbox: Subject(Message), kept: Dict(String, BitArray)) -> Nil {
  case process.receive_forever(inbox) {
    Put(name:, content:, reply:) -> {
      process.send(reply, Nil)
      serve(inbox, dict.insert(kept, name, content))
    }
    Get(name:, reply:) -> {
      process.send(reply, dict.get(kept, name) |> option.from_result)
      serve(inbox, kept)
    }
    Delete(name:, reply:) -> {
      process.send(reply, Nil)
      serve(inbox, dict.delete(kept, name))
    }
    List(after:, reply:) -> {
      let #(names, rest) =
        dict.keys(kept)
        |> list.filter(fn(name) { string.compare(name, after) == order.Gt })
        |> list.sort(string.compare)
        |> list.split(1000)
      let next = case rest {
        [] -> None
        [_, ..] -> list.last(names) |> option.from_result
      }
      process.send(reply, ports.Page(list.filter(names, domain.is_name), next))
      serve(inbox, kept)
    }
  }
}
