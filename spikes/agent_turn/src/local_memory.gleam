import gleam/dict
import gleam/list
import gleam/option
import hub

type Facts =
  List(#(#(String, String), String))

pub fn indexed(facts: Facts) -> hub.MemoryPort {
  let index = dict.from_list(facts)
  fn(project, topic) {
    dict.get(index, #(project, topic)) |> option.from_result
  }
}

pub fn linear(facts: Facts) -> hub.MemoryPort {
  fn(project, topic) {
    list.key_find(facts, #(project, topic)) |> option.from_result
  }
}
