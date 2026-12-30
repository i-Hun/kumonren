import gleam/list
import gleam/string
import memory
import memory/ports

pub fn personal_index_identity_tracks_the_address_not_the_key_test() -> Nil {
  let url = "https://provider.example"
  let first = memory.hindsight_personal(url:, key: "original", timeout_ms: 100)
  let rotated =
    memory.hindsight_personal(url:, key: "replacement", timeout_ms: 100)
  let moved =
    memory.hindsight_personal(
      url: url <> ":8443",
      key: "original",
      timeout_ms: 100,
    )
  assert string.starts_with(first.name, "hindsight-personal")
  assert !string.contains(first.name, "provider.example")
  assert first.name == rotated.name
  assert first.name != moved.name
  assert memory.hindsight(url:, key: "original", timeout_ms: 100).name
    == "hindsight"
}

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
