//// The document hub on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied; without it the test fails.

import audit
import gleam/bit_array
import gleam/dict
import gleam/list
import gleam/string
import mcp_hub
import mcp_hub/domain
import mcp_hub/sql
import mcp_hub/support
import storage

const pointer = "/rows/0/sessions"

fn add(
  store: mcp_hub.DocumentStore,
  name: String,
  body: String,
) -> Result(mcp_hub.Added, mcp_hub.Refusal) {
  mcp_hub.add_document(store, name:, body:)
}

fn citation(document: String, value: Int) -> mcp_hub.Citation {
  mcp_hub.citation(document, pointer, value)
}

fn reads(
  store: mcp_hub.DocumentStore,
  turn_id: String,
  document: String,
) -> Result(mcp_hub.Document, mcp_hub.Refusal) {
  mcp_hub.read_document(
    store,
    turn_id:,
    granted_tools: [mcp_hub.read_tool],
    tool: mcp_hub.read_tool,
    document:,
  )
}

pub fn hub_refuses_other_paths_and_tools_test() -> Nil {
  use store, database <- support.with_store
  let source = support.frozen("atlas-a.json")
  let document = support.fresh_name()
  let assert Ok(mcp_hub.Added(sha256: _)) = add(store, document, source)
  let turn = support.fresh_turn()
  let names = [
    "reference.enc",
    "../key.hex",
    "/pair/atlas-a.json",
    "atlas-c.json",
  ]
  list.each(names, fn(name) {
    assert reads(store, turn, name) == Error(mcp_hub.UnknownDocument)
  })
  list.each(["atlas.write", "atlas.read2"], fn(tool) {
    assert mcp_hub.read_document(
        store,
        turn_id: turn,
        granted_tools: [mcp_hub.read_tool],
        tool:,
        document:,
      )
      == Error(mcp_hub.ToolDenied)
  })
  assert mcp_hub.read_document(
      store,
      turn_id: turn,
      granted_tools: [],
      tool: mcp_hub.read_tool,
      document:,
    )
    == Error(mcp_hub.ToolDenied)

  assert audit.events(database, turn) == Ok([])
  let value = support.value_at(source, pointer)
  list.each(list.append([document], names), fn(name) {
    assert mcp_hub.verify_citations(store, turn_id: turn, citations: [
        citation(name, value),
      ])
      == Error(mcp_hub.InvalidCitation(0))
  })
}

pub fn fresh_agent_second_trial_test() -> Nil {
  use store, _ <- support.with_store
  let source = support.frozen("atlas-a.json")
  let document = support.fresh_name()
  let assert Ok(mcp_hub.Added(sha256: _)) = add(store, document, source)
  let value = support.value_at(source, pointer)
  let first = support.fresh_turn()
  let second = support.fresh_turn()
  assert reads(store, first, document) |> is_ok
  assert mcp_hub.verify_citations(store, turn_id: first, citations: [
      citation(document, value),
    ])
    == Ok(Nil)
  assert mcp_hub.verify_citations(store, turn_id: second, citations: [
      citation(document, value),
    ])
    == Error(mcp_hub.InvalidCitation(0))
  assert reads(store, second, document) |> is_ok
  assert mcp_hub.verify_citations(store, turn_id: second, citations: [
      citation(document, value),
    ])
    == Ok(Nil)
}

/// Every white-listed integer of both frozen reports reaches the reader and
/// may be cited, the rare `promo_redemptions` and `returns` too. Nothing else
/// of the source leaves through the public read.
pub fn only_white_listed_values_are_read_and_cited_test() -> Nil {
  use store, _ <- support.with_store
  let turn = support.fresh_turn()
  let pointers =
    list.flat_map(["atlas-a.json", "atlas-b.json"], fn(file) {
      let source = support.frozen(file)
      let document = support.fresh_name()
      let assert Ok(mcp_hub.Added(sha256: _)) = add(store, document, source)
      let assert Ok(read) = reads(store, turn, document)
      let expected = support.source_pointers(source)
      assert support.source_pointers(read.content) == expected
      let forbidden = support.forbidden_tokens(source)
      assert forbidden != []
      assert support.scan(read.content, forbidden) == []
      let citations =
        list.map(expected, fn(entry) {
          mcp_hub.citation(document, entry.0, entry.1)
        })
      assert mcp_hub.verify_citations(store, turn_id: turn, citations:)
        == Ok(Nil)
      list.map(expected, fn(entry) { entry.0 })
    })
  assert list.any(pointers, string.ends_with(_, "/promo_redemptions"))
  assert list.any(pointers, string.ends_with(_, "/returns"))
}

fn is_refusal(failure: storage.Failure) -> Bool {
  case failure {
    storage.Unavailable -> False
    storage.Constraint(_) | storage.Defect(_) -> True
  }
}

fn is_ok(result: Result(a, b)) -> Bool {
  case result {
    Ok(_) -> True
    Error(_) -> False
  }
}

pub fn audit_has_no_content_test() -> Nil {
  use store, database <- support.with_store
  let source = support.frozen("atlas-a.json")
  let document = support.fresh_name()
  let assert Ok(mcp_hub.Added(sha256: digest)) = add(store, document, source)
  let turn = support.fresh_turn()
  let assert Ok(mcp_hub.Document(name:, content:, ..)) =
    reads(store, turn, document)
  let assert Ok([event]) = audit.events(database, turn)
  assert event.event.turn_id == turn
  assert event.event.kind == "tool.read"
  let facts = event.event.facts
  assert dict.keys(facts) |> list.sort(string.compare)
    == [
      "content_bytes",
      "document",
      "sha256",
    ]
  let bytes = bit_array.byte_size(bit_array.from_string(content))
  assert dict.get(facts, "content_bytes") == Ok(audit.Number(bytes))
  assert dict.get(facts, "document") == Ok(audit.Code(name))
  assert dict.get(facts, "sha256") == Ok(audit.Code(digest))
  assert !list.any(dict.to_list(facts), fn(entry) {
    entry.1 == audit.Code(content)
  })
}

pub fn a_document_never_changes_test() -> Nil {
  use store, database <- support.with_store
  let source = support.frozen("atlas-a.json")
  let other = support.frozen("atlas-b.json")
  let digest = domain.digest(source)
  let other_digest = domain.digest(other)
  let name = support.fresh_name()
  assert add(store, name, source) == Ok(mcp_hub.Added(digest))
  assert add(store, name, source) == Ok(mcp_hub.AlreadyThere(digest))
  assert add(store, name, other) == Error(mcp_hub.NameTaken)

  let equal = support.fresh_name()
  let jobs = list.repeat(fn() { add(store, equal, source) }, 20)
  let results = support.at_once(jobs)
  assert list.count(results, fn(result) { result == Ok(mcp_hub.Added(digest)) })
    == 1
  assert list.count(results, fn(result) {
      result == Ok(mcp_hub.AlreadyThere(digest))
    })
    == 19

  let racing = support.fresh_name()
  let results =
    support.at_once([
      fn() { add(store, racing, source) },
      fn() { add(store, racing, other) },
    ])
  let winners =
    list.filter_map(results, fn(result) {
      case result {
        Ok(mcp_hub.Added(sha256: sha256)) -> Ok(sha256)
        Ok(mcp_hub.AlreadyThere(_)) | Error(_) -> Error(Nil)
      }
    })
  let assert [winner] = winners
  assert winner == digest || winner == other_digest
  let body = case winner == digest {
    True -> source
    False -> other
  }
  assert add(store, racing, body) == Ok(mcp_hub.AlreadyThere(winner))

  let turn = support.fresh_turn()
  assert reads(store, turn, name) |> is_ok
  let refused = storage.Defect("P0001 raise_exception")
  assert support.refused_change(database, fn(transaction) {
      sql.change_document(transaction, name)
    })
    == refused
  assert support.refused_change(database, fn(transaction) {
      sql.delete_document(transaction, name)
    })
    == refused
  // The foreign key refuses a truncate of the parent before its trigger runs.
  assert is_refusal(
    support.refused_change(database, fn(transaction) {
      sql.truncate_documents(transaction)
    }),
  )
  assert support.refused_change(database, fn(transaction) {
      sql.change_document_read(transaction, turn)
    })
    == refused
  assert support.refused_change(database, fn(transaction) {
      sql.delete_document_read(transaction, turn)
    })
    == refused
  assert support.refused_change(database, fn(transaction) {
      sql.truncate_document_reads(transaction)
    })
    == refused

  let wrong = support.fresh_name()
  assert support.refused_change(database, fn(transaction) {
      sql.insert_wrong_digest(transaction, wrong, source)
    })
    == storage.Constraint("document_digest_matches_body")
}

/// A repeated request has no second effect: one event per turn and document.
pub fn equal_reads_at_once_are_audited_once_test() -> Nil {
  use store, database <- support.with_store
  let source = support.frozen("atlas-a.json")
  let document = support.fresh_name()
  let assert Ok(mcp_hub.Added(sha256: digest)) = add(store, document, source)
  let turn = support.fresh_turn()
  let job = fn() { reads(store, turn, document) }
  let results = support.at_once(list.repeat(job, 20))
  assert list.all(results, fn(result) {
    case result {
      Ok(read) -> read.name == document && read.sha256 == digest
      Error(_) -> False
    }
  })
  let assert Ok(events) = audit.events(database, turn)
  assert list.map(events, fn(event) { event.event.kind }) == ["tool.read"]
  let value = support.value_at(source, pointer)
  assert mcp_hub.verify_citations(store, turn_id: turn, citations: [
      citation(document, value),
    ])
    == Ok(Nil)
}
