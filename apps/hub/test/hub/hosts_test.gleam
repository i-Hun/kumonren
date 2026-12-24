//// Which hosts an operation of a sandbox may reach, from the page of a team to
//// the answer that the launcher gets (ADR-0066).

import audit
import egress
import exception
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/agent_support
import hub/company_people
import hub/config
import hub/context.{type Context, Context, Conversations}
import hub/launcher_settings
import hub/skills
import hub/support.{type Turn}
import hub/teams_ui_test
import identity
import registry
import rights
import skill_hub
import wisp/simulate

const launcher = "launcher-0123456789abcdef0123456789abcdef"

fn personal(run: fn(Context, String) -> Nil) -> Nil {
  use db <- support.with_database
  let config =
    config.Config(
      ..support.configuration(),
      launcher: Some(config.Launcher(
        "http://launcher",
        launcher,
        launcher_settings.nothing(),
      )),
    )
  let ctx = context.build(db, config, None)
  support.drain(ctx)
  let name = support.fresh("sandbox")
  // The list of the company is shared by every test.
  use <- exception.defer(fn() {
    assert egress.set(db, egress.company, None) == Ok(Nil)
  })
  run(support.in_sandbox(ctx, name), name)
}

fn send(
  ctx: Context,
  bearer: String,
  path: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let fields = list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
  simulate.request(http.Post, "/internal/v1/sandbox-operations/" <> path)
  |> simulate.header("authorization", "Bearer " <> bearer)
  |> simulate.json_body(json.object(fields))
  |> support.send(ctx, _)
}

/// The answer to one command of the turn. It is finished at once.
fn command(ctx: Context, turn: Turn, name: String) -> #(Int, String) {
  let id = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  let answer =
    send(ctx, launcher, "admit", [
      #("operation_id", id),
      #("turn_id", turn.id),
      #("token", turn.token),
      #("sandbox", name),
      #("action", "command"),
    ])
  let assert #(204, _) = send(ctx, launcher, "finish", [#("operation_id", id)])
  answer
}

fn hosts(names: List(String)) -> #(Int, String) {
  #(
    200,
    json.to_string(
      json.object([
        #("hosts", json.array(names, json.string)),
      ]),
    ),
  )
}

pub fn a_change_holds_for_the_next_command_of_the_same_turn_test() -> Nil {
  use ctx, name <- personal
  let turn = support.claimed(ctx, support.fresh("session"))
  assert command(ctx, turn, name) == #(204, "")
  assert egress.set(ctx.db, egress.company, Some(["pypi.org"])) == Ok(Nil)
  assert command(ctx, turn, name) == hosts(["pypi.org"])
  assert egress.set(ctx.db, egress.company, Some([])) == Ok(Nil)
  assert command(ctx, turn, name) == hosts([])
}

pub fn a_team_reaches_its_mirror_and_another_one_does_not_test() -> Nil {
  use ctx, name <- personal
  let turn = support.claimed(ctx, support.fresh("session"))
  let team = "team/" <> support.fresh("t")
  let other = "team/" <> support.fresh("t")
  assert egress.set(ctx.db, team, Some(["mirror.example.com"])) == Ok(Nil)
  assert egress.set(ctx.db, egress.company, Some([])) == Ok(Nil)
  // The conversation is one of the team, whose member asked.
  let of = fn(scope) {
    Context(
      ..ctx,
      conversations: Conversations(
        ..ctx.conversations,
        team: fn(_) { Ok(Some(scope)) },
        may_use: fn(_, _) { Ok(Nil) },
      ),
    )
  }
  assert command(of(team), turn, name) == hosts(["mirror.example.com"])
  assert command(of(other), turn, name) == hosts([])
}

/// The file of an agent is written by people who may not change the lists.
pub fn an_agent_file_cannot_widen_the_list_test() -> Nil {
  use ctx, name <- personal
  let turn = support.claimed(ctx, support.fresh("session"))
  let assert Ok(grant) =
    identity.verify_turn_token(ctx.turn_key, ctx.clock, turn.token, turn.id)
  let agent = support.fresh("a")
  let named = "tools: [sandbox]\nhosts: [pypi.org, evil.example.com]\n"
  agent_support.publish(ctx.db, "company", agent, 1, named, "Do it.")
  let written_agent = Some("company/" <> agent <> ":1")
  let assert Ok(token) =
    identity.issue_turn_token(
      ctx.turn_key,
      ctx.clock,
      identity.Grant(..grant, tools: ["sandbox"], written_agent:),
      60,
    )
  let turn = support.Turn(..turn, token:)
  // Even without a list the agent narrows the ceiling of the operator only.
  assert command(ctx, turn, name) == hosts(["pypi.org", "evil.example.com"])
  let list = Some(["pypi.org", "mirror.example.com"])
  assert egress.set(ctx.db, egress.company, list) == Ok(Nil)
  assert command(ctx, turn, name) == hosts(["pypi.org"])
}

pub fn the_launcher_gets_the_image_and_size_that_the_agent_names_test() -> Nil {
  use ctx, name <- personal
  let turn = support.claimed(ctx, support.fresh("session"))
  let assert Ok(grant) =
    identity.verify_turn_token(ctx.turn_key, ctx.clock, turn.token, turn.id)
  let agent = support.fresh("a")
  let store =
    skill_hub.postgres(ctx.db)
    |> skill_hub.offering(images: ["data"], sizes: ["large"])
  let named = "tools: [sandbox]\nimage: data\nsize: large\n"
  agent_support.publish_in(store, ctx.db, "company", agent, 1, named, "Do it.")
  let written_agent = Some("company/" <> agent <> ":1")
  let assert Ok(token) =
    identity.issue_turn_token(
      ctx.turn_key,
      ctx.clock,
      identity.Grant(..grant, tools: ["sandbox"], written_agent:),
      60,
    )
  let turn = support.Turn(..turn, token:)
  let body =
    json.object([
      #("image", json.string("data")),
      #("size", json.string("large")),
    ])
  assert command(ctx, turn, name) == #(200, json.to_string(body))
}

/// The check of the hub knows only what the installation offers.
pub fn an_unknown_name_stops_the_check_of_the_agent_file_test() -> Nil {
  use ctx, _ <- personal
  let offered = launcher_settings.Offered(["data"], ["large"])
  let sandbox = launcher_settings.sandbox("http://launcher", launcher, offered)
  let ctx = Context(..ctx, sandbox: Some(sandbox))
  let agent = support.fresh("a")
  let text =
    "---\nname: "
    <> agent
    <> "\ndescription: a\nimage: ops\nsize: large\n---\nDo it.\n"
  let assert Ok(_) =
    skill_hub.save_draft(
      skills.store(ctx),
      scopes: ["company"],
      scope: "company",
      name: agent,
      version: 1,
      files: [skill_hub.File("AGENT.md", text)],
      seen: None,
      person: "other",
    )
  let assert Ok(found) =
    skill_hub.inspect(
      skills.store(ctx),
      scopes: ["company"],
      scope: "company",
      name: agent,
      version: 1,
    )
  assert found.findings
    == [skill_hub.Finding("AGENT.md", "image_unknown", "ops")]
  let assert Error(_) =
    skill_hub.change_state(
      skills.store(ctx),
      scopes: ["company"],
      scope: "company",
      name: agent,
      version: 1,
      sha256: found.sha256,
      step: registry.Submit,
      person: "other",
    )
  Nil
}

pub fn a_refused_connection_is_in_the_action_log_test() -> Nil {
  use ctx, name <- personal
  let start = action_log_support.mark(ctx.db)
  let fields = [#("sandbox", name), #("host", "evil.example.com")]
  assert send(ctx, support.engine_token, "denied", fields).0 == 401
  assert send(ctx, launcher, "denied", fields) == #(204, "")
  let odd = [#("sandbox", name), #("host", "a b/c")]
  assert send(ctx, launcher, "denied", odd) == #(204, "")
  let entries =
    action_log_support.after(ctx.db, start)
    |> action_log_support.targeting("sandbox/" <> name)
  let assert [first, second] = entries
  assert #(first.action.name, first.action.outcome)
    == #("sandbox.network", audit.Denied)
  assert dict.get(first.action.facts, "host")
    == Ok(audit.Code("evil.example.com"))
  let assert Ok(audit.Code("sha256:" <> _)) =
    dict.get(second.action.facts, "host")
  assert send(ctx, launcher, "denied", [#("sandbox", name), #("x", "y")]).0
    == 422
}

pub fn only_an_administrator_changes_the_list_of_a_team_test() -> Nil {
  use ctx, db <- teams_ui_test.with_hub
  use first <- company_people.with_administrator(db)
  let lead = teams_ui_test.sign_in(db, "Lena Lead")
  let team = company_people.team_of(db, first, lead.person.id)
  let path = "/teams/" <> team
  let scope = "team/" <> team
  let admin = teams_ui_test.sign_in(db, "Ada Admin")
  let store = rights.postgres(db)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope:,
      member: lead.person.id,
      role: Some(rights.Lead),
      seen: 1,
      person: first,
    )
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: admin.person.id,
      role: Some(rights.Lead),
      seen: 0,
      person: first,
    )
  use <- exception.defer(fn() {
    assert rights.remove_person(
        store,
        member: admin.person.id,
        by: "installation",
      )
      == Ok(Nil)
  })
  let start = action_log_support.mark(db)
  let save = [#("hosts", "mirror.example.com, pypi.org")]
  assert teams_ui_test.post(ctx, lead, path, save).0 == 404
  assert egress.find(db, scope) == Ok(None)
  assert teams_ui_test.post(ctx, admin, path, save).0 == 303
  assert egress.find(db, scope) == Ok(Some(["mirror.example.com", "pypi.org"]))
  let assert #(200, page) = teams_ui_test.get(ctx, lead, path)
  assert string.contains(page, "mirror.example.com, pypi.org")
  assert !string.contains(page, "Save hosts")
  assert teams_ui_test.post(ctx, admin, path, [#("hosts", "*.org")]).0 == 422
  let reset = [#("reset_hosts", "yes")]
  assert teams_ui_test.post(ctx, admin, path, reset).0 == 303
  assert egress.find(db, scope) == Ok(None)
  let entries =
    action_log_support.after(db, start)
    |> action_log_support.named("sandbox.hosts.changed")
  assert list.map(entries, fn(entry) {
      #(entry.action.target, entry.action.outcome)
    })
    == [#("team", audit.Denied), #(scope, audit.Done), #(scope, audit.Done)]
  let assert [_, saved, _] = entries
  assert dict.get(saved.action.facts, "host.0")
    == Ok(audit.Code("mirror.example.com"))
}
