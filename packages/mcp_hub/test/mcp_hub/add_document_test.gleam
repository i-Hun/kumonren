//// Behaviour of the add slice with a fake store. No database needed.

import gleam/string
import mcp_hub/add_document/handler
import mcp_hub/domain
import mcp_hub/ports

const body =
  "{\"report_id\":\"R-1\",\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},\"unit\":\"store\",\"rows\":[]}"

fn store_with(
  add: fn(String, String, String) -> Result(domain.Stored, ports.StoreError),
) -> ports.DocumentStore {
  ports.DocumentStore(
    add: add,
    read: fn(_, _) { panic as "the add slice must not read" },
    documents_read_by: fn(_) { panic as "the add slice must not list documents" },
  )
}

/// A store that fails the test as soon as it is called.
fn unreachable() -> ports.DocumentStore {
  store_with(fn(_, _, _) { panic as "the store must not be called" })
}

fn answering(stored: domain.Stored) -> ports.DocumentStore {
  store_with(fn(_, _, _) { Ok(stored) })
}

fn fails(error: ports.StoreError) -> ports.DocumentStore {
  store_with(fn(_, _, _) { Error(error) })
}

fn command(name: String, body: String) -> handler.Command {
  handler.Command(name:, body:)
}

pub fn a_new_body_is_added_test() -> Nil {
  let digest = domain.digest(body)
  assert handler.handle(answering(domain.Inserted), command("atlas-a", body))
    == Ok(domain.Added(digest))
}

pub fn the_same_body_is_a_replay_test() -> Nil {
  let digest = domain.digest(body)
  assert handler.handle(
      answering(domain.Present(digest)),
      command("atlas-a", body),
    )
    == Ok(domain.AlreadyThere(digest))
}

pub fn another_body_under_a_name_is_refused_test() -> Nil {
  assert handler.handle(
      answering(domain.Present("one")),
      command("atlas-a", body),
    )
    == Error(handler.NameTaken)
}

pub fn the_digest_is_lower_case_hex_test() -> Nil {
  // Known answers of sha256 over UTF-8.
  assert domain.digest("")
    == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  assert domain.digest("abc")
    == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
}

pub fn invalid_names_never_reach_the_store_test() -> Nil {
  let refused = fn(name: String) {
    let assert Error(handler.InvalidName) =
      handler.handle(unreachable(), command(name, body))
    Nil
  }
  refused("")
  refused(".hidden")
  refused(".")
  refused("a b")
  refused("a/b")
  refused("ж")
  refused(string.repeat("a", 129))
}

pub fn a_name_of_128_characters_passes_test() -> Nil {
  let name = string.repeat("a", 128)
  let digest = domain.digest(body)
  assert handler.handle(answering(domain.Inserted), command(name, body))
    == Ok(domain.Added(digest))
}

pub fn invalid_reports_never_reach_the_store_test() -> Nil {
  let refused = fn(body: String) {
    let assert Error(handler.InvalidReport) =
      handler.handle(unreachable(), command("atlas-a", body))
    Nil
  }
  refused("")
  refused("{")
  refused("{}")
  refused("[]")
  refused(
    "{\"report_id\":\"R-1\",\"period\":{\"from\":\"x\",\"to\":\"y\"},\"unit\":\"store\",\"rows\":[{\"store\":\"S-1\",\"sessions\":\"7\"}]}",
  )
}

pub fn a_body_over_the_limit_never_reaches_the_store_test() -> Nil {
  // Valid JSON, so only the size can refuse it.
  let padded = fn(size: Int) {
    body <> string.repeat(" ", size - string.code_unit_size(body))
  }
  let assert Ok(_) =
    handler.handle(
      answering(domain.Inserted),
      command("atlas-a", padded(262_144)),
    )
  assert handler.handle(unreachable(), command("atlas-a", padded(262_145)))
    == Error(handler.InvalidReport)
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.handle(fails(ports.StoreUnavailable), command("atlas-a", body))
    == Error(handler.TryAgain)
  assert handler.handle(fails(ports.StoreDefect("x")), command("atlas-a", body))
    == Error(handler.Failed("x"))
}
