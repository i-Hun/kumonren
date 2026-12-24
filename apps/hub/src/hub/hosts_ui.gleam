//// The hosts that sandboxes may reach, on the pages of teams (ADR-0070). Only an
//// administrator changes them; whoever sees a team sees its list. The list and
//// its entry in the action log are stored together.

import audit
import egress
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/pages
import hub/record
import hub/reply
import hub/sandbox_record
import hub/teams_pages
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import people.{type Visit}
import rights
import storage
import wisp.{type Response}

const changed = "sandbox.hosts.changed"

/// The fields of the form, when they are about hosts.
pub fn asked(fields: List(#(String, String))) -> Result(Option(String), Nil) {
  case list.key_find(fields, "reset_hosts"), list.key_find(fields, "hosts") {
    Ok(_), _ -> Ok(None)
    Error(Nil), Ok(text) -> Ok(Some(text))
    Error(Nil), Error(Nil) -> Error(Nil)
  }
}

/// The section of a team, or of the company with `egress.company`.
pub fn section(ctx: Context, visit: Visit, scope: String) -> Element(Nil) {
  let administrator =
    rights.management(rights.postgres(ctx.db), person: visit.person.id)
    |> result.map(fn(managed) { managed.creates_teams })
    |> result.unwrap(False)
  let path = case scope {
    "team/" <> name -> "/teams/" <> name
    _ -> "/teams"
  }
  let #(title, without) = case scope {
    "team/" <> _ -> #("Hosts of its sandboxes", "As for the company.")
    _ -> #(
      "Hosts of sandboxes without a list of their team",
      "All that the operator allows.",
    )
  }
  let found = egress.find(ctx.db, scope)
  let now = case found {
    Ok(None) -> without
    Ok(Some([])) -> "None."
    Ok(Some(hosts)) -> string.join(hosts, ", ")
    Error(_) -> "No answer."
  }
  let change = case administrator, found {
    True, Ok(found) -> [
      form(visit, path, [
        h.label([], [
          h.text("Hosts, with commas between them "),
          h.input([
            a.name("hosts"),
            a.value(option.unwrap(found, []) |> string.join(", ")),
          ]),
        ]),
        h.button([], [h.text("Save hosts")]),
      ]),
      form(visit, path, [
        pages.hidden("reset_hosts", "yes"),
        h.button([], [h.text("Remove this list")]),
      ]),
    ]
    _, _ -> []
  }
  element.fragment([
    h.h2([], [h.text(title)]),
    h.p([], [h.text(now)]),
    h.p([], [
      h.text("A sandbox reaches no host that the operator does not allow."),
    ]),
    ..change
  ])
}

pub fn save(
  ctx: Context,
  visit: Visit,
  scope: String,
  text: Option(String),
  next: String,
) -> Response {
  let hosts = case text {
    None -> Ok(None)
    Some(text) -> egress.names(text) |> result.map(Some)
  }
  case hosts {
    Error(Nil) -> teams_pages.invalid("hosts")
    Ok(hosts) ->
      case store(ctx, visit.person.id, scope, hosts) {
        Ok(Nil) -> wisp.redirect(next)
        Error(NotAllowed) -> {
          // The name in the path is the text of the caller and is not kept.
          let target = case scope {
            "company" -> "company"
            _ -> "team"
          }
          record.keep(
            ctx,
            record.action(
              audit.Person(visit.person.id),
              None,
              changed,
              target,
              audit.Denied,
            ),
          )
          teams_pages.not_found()
        }
        Error(Database(storage.Unavailable)) -> teams_pages.no_answer()
        Error(Database(storage.Constraint(detail)))
        | Error(Database(storage.Defect(detail))) ->
          reply.defect("hosts: " <> detail)
        Error(Unknown(detail)) -> reply.defect("hosts: " <> detail)
      }
  }
}

type Unchanged {
  NotAllowed
  Database(storage.Failure)
  Unknown(String)
}

fn store(
  ctx: Context,
  person: String,
  scope: String,
  hosts: Option(List(String)),
) -> Result(Nil, Unchanged) {
  use tx <- storage.transaction(ctx.db, on_failure: Database)
  let people_and_teams = rights.in_transaction(tx)
  use managed <- result.try(
    rights.management(people_and_teams, person:)
    |> result.map_error(fn(refusal) { Unknown(string.inspect(refusal)) }),
  )
  use <- bool.guard(!managed.creates_teams, Error(NotAllowed))
  use exists <- result.try(
    rights.scope_exists(people_and_teams, scope:)
    |> result.map_error(fn(refusal) { Unknown(string.inspect(refusal)) }),
  )
  use <- bool.guard(!exists, Error(NotAllowed))
  use _ <- result.try(
    egress.set(tx, scope, hosts) |> result.map_error(Database),
  )
  audit.record_action(tx, entry(person, scope, hosts))
  |> result.map_error(Database)
}

fn entry(
  person: String,
  scope: String,
  hosts: Option(List(String)),
) -> audit.Action {
  let named =
    option.unwrap(hosts, [])
    |> list.index_map(fn(host, index) {
      #("host." <> int.to_string(index), sandbox_record.host_fact(host))
    })
  let kind = case hosts {
    None -> "removed"
    Some(_) -> "set"
  }
  let facts = [
    #("list", audit.Code(kind)),
    #("hosts", audit.Number(list.length(named))),
    ..named
  ]
  audit.Action(
    ..record.action(audit.Person(person), None, changed, scope, audit.Done),
    facts: dict.from_list(facts),
  )
}

fn form(visit: Visit, path: String, body: List(Element(Nil))) -> Element(Nil) {
  h.form([a.method("post"), a.action(path)], [
    pages.hidden("csrf", visit.form_key),
    ..body
  ])
}
