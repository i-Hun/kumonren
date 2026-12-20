import engine
import gleam/option.{None, Some}
import gleeunit
import hub
import local_memory

const member = hub.Member("blue")

const question = hub.Question("blue", "release")

pub fn allowed_test() {
  let memory = fn(project, topic) {
    case project, topic {
      "blue", "release" -> Some("Friday")
      _, _ -> None
    }
  }
  let assert Ok(hub.Answer("release: Friday")) =
    hub.ask(member, question, memory, engine.run)
}

pub fn swap_test() {
  let first = local_memory.indexed([#(#("blue", "release"), "Friday")])
  let second =
    local_memory.linear([
      #(#("red", "release"), "private"),
      #(#("blue", "release"), "Monday"),
    ])
  let assert Ok(hub.Answer("release: Friday")) =
    hub.ask(member, question, first, engine.run)
  let assert Ok(hub.Answer("release: Monday")) =
    hub.ask(member, question, second, engine.run)
}

pub fn missing_in_own_project_test() {
  let facts = [
    #(#("red", "release"), "private"),
    #(#("blue", "other"), "unrelated"),
  ]
  let assert Error(hub.Missing) =
    hub.ask(member, question, local_memory.indexed(facts), engine.run)
  let assert Error(hub.Missing) =
    hub.ask(member, question, local_memory.linear(facts), engine.run)
}

pub fn main() {
  gleeunit.main()
}

pub fn denied_never_calls_engine_test() {
  let assert Error(hub.Forbidden) =
    hub.ask(
      hub.Member("blue"),
      hub.Question("red", "release"),
      fn(_, _) { panic as "memory called" },
      fn(_) { panic as "engine called" },
    )
}
