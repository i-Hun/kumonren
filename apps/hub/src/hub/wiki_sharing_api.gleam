//// Only the owner can offer or withdraw facts. Access to the destination is
//// required for publication, never for withdrawing an earlier decision.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/gateway
import hub/reply
import hub/wiki_api
import hub/wiki_extract
import hub/wiki_reach
import hub/wiki_view
import people.{type Person}
import pog
import rights
import storage
import wiki
import wiki_sharing
import wisp.{type Request, type Response}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use context <- wiki_api.snapshot(context)
  let database = context.database
  let store = rights.in_transaction(database)
  let scopes = fn(action) {
    rights.scopes(store, person: person.id, action:)
    |> result.map_error(wiki_reach.RightsUnread)
  }
  use writable <- wiki_api.reached(scopes(rights.Write))
  let teams = list.filter(writable, string.starts_with(_, "team/"))
  use enabled <- wiki_api.reached(wiki_reach.on(context, teams))
  use managed <- wiki_api.reached(scopes(rights.Publish))
  let choices = {
    use scope <- list.try_map(enabled)
    use guidance <- result.map(wiki_sharing.guidance(database, scope))
    json.object([
      #("team", json.string(wiki_view.team_name(scope))),
      #("guidance", json.string(guidance)),
      #("may_change", json.bool(list.contains(managed, scope))),
    ])
  }
  use choices <- found(choices)
  use links <- found(wiki_sharing.links(database, person.id))
  reply.ok(
    [
      #("links", json.array(links, link_json)),
      #("teams", json.preprocessed_array(choices)),
    ],
    200,
  )
}

fn link_json(link: wiki_sharing.Link) -> json.Json {
  json.object([
    #("page", json.string(link.page)),
    #("team", json.string(wiki_view.team_name(link.team))),
    #("project", json.string(link.project)),
    #("review", json.bool(link.review)),
    #("facts", json.array(link.facts, fact_json)),
  ])
}

fn fact_json(fact: wiki_sharing.Fact) -> json.Json {
  json.object([
    #("id", json.string(fact.id)),
    #("field", json.string(fact.field)),
    #("value", json.string(fact.value)),
    #("published", json.bool(fact.published)),
  ])
}

type Change {
  Link(page: String, team: String, project: String, review: Bool)
  Unlink(page: String)
  Confirm(id: String)
  Revoke(id: String)
  Guide(team: String, guidance: String)
}

/// A misspelling of `review` must not silently opt the owner into publication.
fn change() -> decode.Decoder(Change) {
  use action <- decode.field("action", decode.string)
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let count = dict.size(fields)
  case action, count {
    "link", 4 | "link", 5 -> {
      use page <- decode.field("page", decode.string)
      use team <- decode.field("team", decode.string)
      use project <- decode.field("project", decode.string)
      case count {
        4 -> decode.success(Link(page, team, project, False))
        _ -> {
          use review <- decode.field("review", decode.bool)
          decode.success(Link(page, team, project, review))
        }
      }
    }
    "unlink", 2 -> {
      use page <- decode.field("page", decode.string)
      decode.success(Unlink(page))
    }
    "confirm", 2 -> {
      use id <- decode.field("id", decode.string)
      decode.success(Confirm(id))
    }
    "revoke", 2 -> {
      use id <- decode.field("id", decode.string)
      decode.success(Revoke(id))
    }
    "guide", 3 -> {
      use team <- decode.field("team", decode.string)
      use guidance <- decode.field("guidance", decode.string)
      decode.success(Guide(team, guidance))
    }
    _, _ -> decode.failure(Unlink(""), "Sharing action")
  }
}

pub fn write(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  let db = context.database
  let owner = person.id
  case decode.run(body, change()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(Link(page, team, project, review)) -> {
      let scope = "team/" <> team
      use <- allowed(context, owner, scope, rights.Write)
      wiki_sharing.link(
        db,
        owner,
        page,
        scope,
        project,
        review,
        authorize(owner, rights.Write),
      )
      |> done
    }
    Ok(Unlink(page)) -> wiki_sharing.unlink(db, owner, page) |> done
    Ok(Confirm(id)) -> {
      use scope <- found(wiki_sharing.destination(db, owner, id))
      use <- allowed(context, owner, scope, rights.Write)
      wiki_sharing.decide(db, owner, id, True, authorize(owner, rights.Write))
      |> done
    }
    Ok(Revoke(id)) ->
      wiki_sharing.decide(db, owner, id, False, authorize(owner, rights.Write))
      |> done
    Ok(Guide(team, guidance)) -> {
      let scope = "team/" <> team
      use <- allowed(context, owner, scope, rights.Publish)
      use <- bool.guard(
        guidance != ""
          && { !wiki_extract.safe(guidance) || gateway.hides(guidance) },
        wiki_api.refused(wiki.Invalid("guidance")),
      )
      wiki_sharing.guide(db, scope, guidance, authorize(owner, rights.Publish))
      |> done
    }
  }
}

/// Give the caller the same errors as the page API. A team lead can change
/// guidance for the team even when their personal wiki is off.
fn allowed(
  context: Context,
  person: String,
  scope: String,
  action: rights.Action,
  next: fn() -> Response,
) -> Response {
  let store = rights.postgres(context.database)
  case rights.check(store, person:, action:, scope:) {
    Error(rights.NotFound) | Error(rights.Invalid(_)) ->
      reply.problem("unknown_team", 404)
    Error(rights.Denied as refusal)
    | Error(rights.TryAgain as refusal)
    | Error(rights.Failed(_) as refusal)
    | Error(rights.TeamExists as refusal)
    | Error(rights.RoleChanged as refusal)
    | Error(rights.LastAdministrator as refusal)
    | Error(rights.AdministratorExists as refusal) -> wiki_api.denied(refusal)
    Ok(Nil) -> {
      let required = case action {
        rights.Publish -> [scope]
        rights.Write | rights.Use -> [scope, wiki_reach.personal(person)]
      }
      use on <- wiki_api.reached(wiki_reach.on(context, required))
      case list.all(required, list.contains(on, _)) {
        True -> next()
        False -> reply.problem("wiki_off", 404)
      }
    }
  }
}

/// The store rechecks the destination in the transaction that changes it.
fn authorize(
  person: String,
  action: rights.Action,
) -> fn(pog.Connection, String) -> Result(Bool, storage.Failure) {
  fn(transaction, scope) {
    wiki_reach.authorize(person, action, transaction, scope)
  }
}

fn found(result: Result(a, wiki.Refusal), next: fn(a) -> Response) -> Response {
  case result {
    Ok(value) -> next(value)
    Error(refusal) -> wiki_api.refused(refusal)
  }
}

fn done(result: Result(Nil, wiki.Refusal)) -> Response {
  use Nil <- found(result)
  wisp.response(204)
}
