//// The commands for MCP servers on a real database.

import audit
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/action_log_support
import hub/company_people
import hub/mcp/operator.{
  Change, ForgetKey, KeepKey, ListServers, PublishServer, SwitchServer,
}
import hub/support
import mcp_hub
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
  assert change(ForgetKey) == Ok(name <> " gets no key any more.")
  assert change(ForgetKey) == Ok(name <> " had no key.")

  assert change(SwitchServer(on: False)) == Ok(name <> " is off.")
  let assert Ok(servers) = run(ListServers)
  assert !string.contains(servers, line)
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
