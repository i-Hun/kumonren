import engine
import gleam/io
import gleam/string
import hub
import local_memory

pub fn main() {
  let member = hub.Member("blue")
  let question = hub.Question("blue", "release")
  let index = local_memory.indexed([#(#("blue", "release"), "Friday")])
  let rows = local_memory.linear([#(#("blue", "release"), "Monday")])
  io.println(string.inspect(hub.ask(member, question, index, engine.run)))
  io.println(string.inspect(hub.ask(member, question, rows, engine.run)))
  io.println(
    string.inspect(hub.ask(hub.Member("red"), question, index, engine.run)),
  )
  io.println(
    string.inspect(hub.ask(
      member,
      hub.Question("blue", "owner"),
      index,
      engine.run,
    )),
  )
  Nil
}
