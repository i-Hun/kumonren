//// The commands for MCP servers on a real database.

import audit
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/action_log_support
import hub/company_people
import hub/mcp/operator.{
  Change, ForgetKey, KeepKey, ListServers, PublishServer, ReadServer, ResealKeys,
  SwitchServer,
}
import hub/support
import mcp_hub
import mcp_hub/rotation
import mist
import simplifile

const body =
  "{\"url\":\"http://crm/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"Customers\",\"tools\":[{\"name\":\"find\",\"description\":\"d\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}]}"

fn vault() -> Result(mcp_hub.Vault, String) {
  mcp_hub.vault(string.repeat("s", 32)) |> result.replace_error("short")
}

pub fn a_server_is_published_keyed_and_switched_off_test() -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let run = operator.run(db, vault, _)
  let file = "/tmp/" <> support.fresh("server")
  let name = support.fresh("crm")
  let change = fn(change) { run(Change(admin, "company", name, change)) }
  let assert Error(_) = change(PublishServer(file))
  let assert Ok(Nil) = simplifile.write(body, to: file)
  assert change(PublishServer(file)) == Ok(name <> " has version 1.")
  assert change(PublishServer(file))
    == Ok(name <> " has this text already, as version 1.")
  let line = name <> "  http://crm/mcp"
  let assert Ok(servers) = run(ListServers)
  assert string.contains(servers, line)

  // `echo` ends the key with a line break, which no header may hold.
  let assert Ok(Nil) = simplifile.write("Bearer k\n", to: file)
  assert change(KeepKey("authorization", file))
    == Ok("The key of " <> name <> " is kept for http://crm/mcp")
  let assert Error(problem) =
    operator.run(
      db,
      fn() { Error("KUMOREN_MCP_SECRET is not set") },
      Change(admin, "company", name, KeepKey("authorization", file)),
    )
  assert problem == "KUMOREN_MCP_SECRET is not set"
  // Under a new secret the same key is sealed again, once.
  let changed = fn() {
    mcp_hub.vault(string.repeat("n", 32))
    |> result.try(rotation.accepting(_, string.repeat("s", 32)))
    |> result.replace_error("short")
  }
  let assert Ok(report) = operator.run(db, changed, ResealKeys)
  assert string.starts_with(report, "Sealed again: ")
  assert !string.contains(report, name)
  let assert Ok(report) = operator.run(db, changed, ResealKeys)
  assert string.starts_with(report, "Sealed again: 0. ")
  assert operator.parse(["reseal"]) == Ok(ResealKeys)
  assert change(ForgetKey) == Ok(name <> " gets no key any more.")
  assert change(ForgetKey) == Ok(name <> " had no key.")

  assert change(SwitchServer(on: False)) == Ok(name <> " is off.")
  let assert Ok(servers) = run(ListServers)
  assert !string.contains(servers, line)
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

/// Asks for a key and speaks 2025-11-25 without sessions.
fn serve() -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(received) = mist.read_body(received, 100_000)
      let assert Ok(body) = bit_array.to_string(received.body)
      let is = string.contains(body, _)
      let #(status, reply) = case request.get_header(received, "x-key") {
        Ok("k") ->
          case is("tools/list"), is("\"initialize\"") {
            True, _ -> #(
              200,
              "{\"result\":{\"tools\":[{\"name\":\"find\",\"description\":\"Finds\u{202E}\u{E0041}\",\"inputSchema\":{\"type\":\"object\"},\"annotations\":{\"readOnlyHint\":true}}]}}",
            )
            _, True -> #(
              200,
              "{\"result\":{\"protocolVersion\":\"2025-11-25\"}}",
            )
            _, _ -> #(202, "")
          }
        _ -> #(401, "")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://localhost:" <> int.to_string(number) <> "/mcp"
}

/// Nobody writes the tools of a server by hand.
pub fn what_was_read_from_a_server_can_be_published_test() -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let run = operator.run(db, vault, _)
  let url = serve()
  let file = "/tmp/" <> support.fresh("server")
  let assert Error(problem) = run(ReadServer(url, None))
  assert string.contains(problem, "wants a key")
  let assert Error(_) = run(ReadServer(url, Some(#("x-key", file))))
  let assert Ok(Nil) = simplifile.write("k\n", to: file)
  let assert Ok(text) = run(ReadServer(url, Some(#("x-key", file))))
  assert string.contains(text, "\"protocol\":\"2025-11-25\"")
  // What the server hides shows.
  assert string.contains(
    text,
    "\"mode\":\"allow\",\"description\":\"Finds\\u202E\\uDB40\\uDC41\"",
  )

  let assert Ok(Nil) = simplifile.write(text, to: file)
  let name = support.fresh("crm")
  assert run(Change(admin, "company", name, PublishServer(file)))
    == Ok(name <> " has version 1.")
  let hidden = string.replace(text, "\\u202E", "\u{202E}")
  let assert Ok(Nil) = simplifile.write(hidden, to: file)
  let assert Error(problem) =
    run(Change(admin, "company", name, PublishServer(file)))
  assert string.contains(problem, "invisible")
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

pub fn only_who_may_publish_changes_a_server_test() -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let member = company_people.someone(db, "Bo").id
  let team = "team/" <> company_people.team_of(db, admin, member)
  let file = "/tmp/" <> support.fresh("server")
  let assert Ok(Nil) = simplifile.write(body, to: file)
  let name = support.fresh("crm")
  let run = fn(person, scope, change) {
    operator.run(db, vault, Change(person, scope, name, change))
  }
  let before = action_log_support.mark(db)
  let refused = Error(member <> " may not publish in " <> team)
  assert run(member, team, PublishServer(file)) == refused
  assert run(member, team, SwitchServer(on: False)) == refused
  assert run(member, team, KeepKey("x-key", file)) == refused
  assert run(member, team, ForgetKey) == refused
  let entries =
    action_log_support.after(db, before)
    |> action_log_support.named("mcp.server_changed")
  assert action_log_support.who(entries)
    == list.repeat(
      #("mcp.server_changed", audit.Person(member), None, audit.Denied),
      4,
    )
  let assert Error(_) = run("nobody", "company", PublishServer(file))
  let assert Ok(routes) = mcp_hub.routes(mcp_hub.catalog(db), fn(_) { Nil })
  assert !has(routes, name)
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

fn has(routes: List(#(String, String)), name: String) -> Bool {
  case routes {
    [] -> False
    [#(found, _), ..] if found == name -> True
    [_, ..rest] -> has(rest, name)
  }
}

pub fn a_command_is_read_whole_test() -> Nil {
  assert operator.parse(["list"]) == Ok(ListServers)
  assert operator.parse(["read", "http://crm/mcp"])
    == Ok(ReadServer("http://crm/mcp", None))
  assert operator.parse(["read", "http://crm/mcp", "x-key", "f"])
    == Ok(ReadServer("http://crm/mcp", Some(#("x-key", "f"))))
  assert operator.parse(["publish", "ada", "company", "crm", "f"])
    == Ok(Change("ada", "company", "crm", PublishServer("f")))
  assert operator.parse(["off", "ada", "company", "crm"])
    == Ok(Change("ada", "company", "crm", SwitchServer(on: False)))
  assert operator.parse(["key", "ada", "company", "crm", "x-key", "f"])
    == Ok(Change("ada", "company", "crm", KeepKey("x-key", "f")))
  // A key as an argument is no way to give it.
  assert operator.parse(["key", "ada", "company", "crm", "x-key", "f", "k"])
    == Error(Nil)
  assert operator.parse(["on", "ada", "company"]) == Error(Nil)
  assert operator.parse([]) == Error(Nil)
}
