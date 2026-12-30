import gleam/list
import memory
import memory/ports

fn personal() -> memory.Engine {
  memory.hindsight_personal(
    url: "http://127.0.0.1:1",
    key: "a-test-word-a-test-word-a-test-word-a",
    timeout_ms: 100,
  )
}

pub fn personal_adapter_rejects_recall_without_exactly_one_person_scope_test() -> Nil {
  let engine = personal()
  use scopes <- list.each([
    [],
    ["team/example"],
    ["person/"],
    ["person/ann", "team/example"],
    ["person/ann", "person/ben"],
  ])
  let assert Error(ports.EngineDefect(_)) =
    engine.search(ports.Query(text: "not sent", scopes:, limit: 5))
  Nil
}

pub fn personal_adapter_rejects_a_batch_containing_team_text_test() -> Nil {
  let engine = personal()
  let documents = [
    ports.Document("own", "person/ann", "personal text"),
    ports.Document("copy", "team/example", "team text"),
  ]
  let assert Error(ports.EngineDefect(_)) = engine.put(documents)
  Nil
}
