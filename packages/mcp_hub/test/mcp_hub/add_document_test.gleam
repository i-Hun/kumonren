//// Validation before storing a document, and typed PostgreSQL failures.

import gleam/list
import gleam/string
import mcp_hub
import mcp_hub/domain
import mcp_hub/support
import storage

const body =
  "{\"report_id\":\"R-1\",\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},\"unit\":\"store\",\"rows\":[]}"

pub fn the_digest_is_lower_case_hex_test() -> Nil {
  // Known answers of sha256 over UTF-8.
  assert domain.digest("")
    == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  assert domain.digest("abc")
    == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
}

pub fn invalid_names_are_refused_without_a_database_test() -> Nil {
  let database = support.no_database()
  let names = ["", ".hidden", ".", "a b", "a/b", "ж", string.repeat("a", 129)]
  list.each(names, fn(name) {
    assert mcp_hub.add_document(database, name:, body:)
      == Error(mcp_hub.InvalidName)
  })
}

pub fn a_name_of_128_characters_passes_test() -> Nil {
  use database <- support.with_database
  let prefix = support.fresh_name()
  let name = prefix <> string.repeat("a", 128 - string.length(prefix))
  assert mcp_hub.add_document(database, name:, body:)
    == Ok(mcp_hub.Added(domain.digest(body)))
}

pub fn invalid_reports_are_refused_without_a_database_test() -> Nil {
  let database = support.no_database()
  let name = support.fresh_name()
  let malformed = [
    "",
    "{",
    "{}",
    "[]",
    "{\"report_id\":\"R-1\",\"period\":{\"from\":\"x\",\"to\":\"y\"},\"unit\":\"store\",\"rows\":[{\"store\":\"S-1\",\"sessions\":\"7\"}]}",
  ]
  list.each(malformed, fn(body) {
    assert mcp_hub.add_document(database, name:, body:)
      == Error(mcp_hub.InvalidReport)
  })
}

fn padded(size: Int) -> String {
  // Valid JSON, so only the size can refuse it.
  body <> string.repeat(" ", size - string.code_unit_size(body))
}

pub fn a_body_at_the_limit_is_stored_test() -> Nil {
  use database <- support.with_database
  let body = padded(262_144)
  assert mcp_hub.add_document(database, name: support.fresh_name(), body:)
    == Ok(mcp_hub.Added(domain.digest(body)))
}

pub fn a_body_over_the_limit_is_refused_without_a_database_test() -> Nil {
  let database = support.no_database()
  let name = support.fresh_name()
  assert mcp_hub.add_document(database, name:, body: padded(262_145))
    == Error(mcp_hub.InvalidReport)
}

pub fn an_unavailable_database_can_be_retried_test() -> Nil {
  use database <- support.with_unavailable_database
  assert mcp_hub.add_document(database, name: support.fresh_name(), body:)
    == Error(mcp_hub.TryAgain)
}

pub fn a_database_defect_cannot_be_retried_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh_name()
  let assert Ok(outcome) =
    storage.snapshot(database, fn(read_only) {
      mcp_hub.add_document(read_only, name:, body:)
    })
  assert outcome == Error(mcp_hub.Failed("25006 read_only_sql_transaction"))
}
