//// The address at which a company directory keeps the hub up to date: SCIM 2.0
//// under `/scim/v2`, with its own key. Without the key in the
//// settings there is no such address.

import directory.{type Group, type User}
import gleam/http.{Delete, Get, Patch, Post, Put}
import gleam/http/response
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Scim}
import hub/context.{type Context}
import hub/directory_sync
import hub/record
import hub/scim_reply
import hub/scim_setting
import hub/scim_wire
import pog
import storage
import wisp.{type Request, type Response}

/// The most that one page of a list holds.
const page_limit = 1000

/// Why there is no answer. Nothing was written.
type Stop {
  Unread(scim_wire.Unread)
  Sync(directory_sync.Stop)
  Database(storage.Failure)
}

/// An answer, and who was shut out on the way to it.
type Done {
  Done(status: Int, body: Option(Json), shut: List(String))
}

pub fn handle(
  request: Request,
  context: Context,
  path: List(String),
) -> Response {
  case context.scim {
    None -> wisp.not_found()
    Some(scim) -> {
      let token = scim_setting.token_for(scim, request)
      use <- record.require_token(context, request, token, "scim")
      case request.method, path {
        Get, ["ServiceProviderConfig"] ->
          answer(200, scim_reply.config_json(page_limit))
        Get, ["Users"] | Get, ["Users", _] | Delete, ["Users", _] ->
          users(request, context, scim, path, "")
        Post, ["Users"] | Put, ["Users", _] | Patch, ["Users", _] -> {
          use body <- wisp.require_string_body(request)
          users(request, context, scim, path, body)
        }
        Get, ["Groups"] | Get, ["Groups", _] | Delete, ["Groups", _] ->
          groups(request, context, scim, path, "")
        Post, ["Groups"] | Put, ["Groups", _] | Patch, ["Groups", _] -> {
          use body <- wisp.require_string_body(request)
          groups(request, context, scim, path, body)
        }
        _, _ -> problem(404, None, "there is no such resource")
      }
    }
  }
}

fn users(
  request: Request,
  context: Context,
  scim: Scim,
  path: List(String),
  body: String,
) -> Response {
  use transaction, copy <- change(context)
  case request.method, path {
    Get, ["Users"] -> {
      use search <- result.try(search(request, "username"))
      use found <- result.map(directory.users(copy, search) |> copied)
      listed(request, list.map(found, scim_reply.user_json))
    }
    Get, ["Users", id] -> {
      use found <- result.map(directory.user(copy, id) |> copied)
      shown(200, scim_reply.user_json(found), [])
    }
    Post, ["Users"] -> {
      use new <- result.try(scim_wire.user(body) |> result.map_error(Unread))
      use user <- result.try(
        directory.create_user(copy, new, subject: subject(scim, new))
        |> copied,
      )
      use shut <- result.map(follow(transaction, scim, user))
      shown(201, scim_reply.user_json(user), shut)
    }
    Put, ["Users", id] -> {
      use old <- result.try(directory.user(copy, id) |> copied)
      use new <- result.try(
        scim_wire.replaced_user(old, body) |> result.map_error(Unread),
      )
      replace(transaction, copy, scim, old, new)
    }
    Patch, ["Users", id] -> {
      use old <- result.try(directory.user(copy, id) |> copied)
      use new <- result.try(
        scim_wire.operations(body)
        |> result.try(scim_wire.patched_user(old, _))
        |> result.map_error(Unread),
      )
      replace(transaction, copy, scim, old, new)
    }
    _, ["Users", id] -> {
      use user <- result.try(directory.remove_user(copy, id) |> copied)
      use shut <- result.map(follow(transaction, scim, user))
      Done(204, None, shut)
    }
    _, _ -> Error(Sync(directory_sync.Copy(directory.NotFound)))
  }
}

fn replace(
  transaction: pog.Connection,
  copy: directory.Store,
  scim: Scim,
  old: User,
  new: directory.NewUser,
) -> Result(Done, Stop) {
  use user <- result.try(
    directory.replace_user(copy, old.id, new, subject: subject(scim, new))
    |> copied,
  )
  use Nil <- result.try(case old.subject {
    Some(before) if old.subject != user.subject ->
      directory_sync.release(transaction, scim, before)
      |> result.map_error(Sync)
    _ -> Ok(Nil)
  })
  use shut <- result.map(follow(transaction, scim, user))
  shown(200, scim_reply.user_json(user), shut)
}

/// With the claim `sub` the directory itself names the subject.
fn subject(scim: Scim, user: directory.NewUser) -> Option(String) {
  case scim.claim {
    "sub" -> Some(directory.lookup(user))
    _ -> None
  }
}

fn groups(
  request: Request,
  context: Context,
  scim: Scim,
  path: List(String),
  body: String,
) -> Response {
  let members =
    list.key_find(wisp.get_query(request), "excludedAttributes")
    != Ok("members")
  let json = scim_reply.group_json(_, members:)
  use transaction, copy <- change(context)
  case request.method, path {
    Get, ["Groups"] -> {
      use search <- result.try(search(request, "displayname"))
      use found <- result.map(directory.groups(copy, search) |> copied)
      listed(request, list.map(found, json))
    }
    Get, ["Groups", id] -> {
      use found <- result.map(directory.group(copy, id) |> copied)
      shown(200, json(found), [])
    }
    Post, ["Groups"] -> {
      use new <- result.try(scim_wire.group(body) |> result.map_error(Unread))
      use group <- result.try(directory.create_group(copy, new) |> copied)
      use shut <- result.map(members_follow(
        transaction,
        copy,
        scim,
        None,
        Some(group),
      ))
      shown(201, json(group), shut)
    }
    Put, ["Groups", id] -> {
      use new <- result.try(scim_wire.group(body) |> result.map_error(Unread))
      use old <- result.try(directory.group(copy, id) |> copied)
      use group <- result.try(directory.replace_group(copy, id, new) |> copied)
      use shut <- result.map(members_follow(
        transaction,
        copy,
        scim,
        Some(old),
        Some(group),
      ))
      shown(200, json(group), shut)
    }
    Patch, ["Groups", id] -> {
      use old <- result.try(directory.group(copy, id) |> copied)
      use new <- result.try(
        scim_wire.operations(body)
        |> result.try(scim_wire.patched_group(old, _))
        |> result.map_error(Unread),
      )
      use group <- result.try(directory.replace_group(copy, id, new) |> copied)
      use shut <- result.map(members_follow(
        transaction,
        copy,
        scim,
        Some(old),
        Some(group),
      ))
      shown(200, json(group), shut)
    }
    _, ["Groups", id] -> {
      use group <- result.try(directory.remove_group(copy, id) |> copied)
      use shut <- result.map(members_follow(
        transaction,
        copy,
        scim,
        Some(group),
        None,
      ))
      Done(204, None, shut)
    }
    _, _ -> Error(Sync(directory_sync.Copy(directory.NotFound)))
  }
}

/// Those whose place in a group that gives a role or admits has changed: who
/// joined or left, and everybody after a change of the name.
fn members_follow(
  transaction: pog.Connection,
  copy: directory.Store,
  scim: Scim,
  before: Option(Group),
  after: Option(Group),
) -> Result(List(String), Stop) {
  let counts = fn(group: Option(Group)) {
    case group {
      Some(group) -> {
        let name = string.lowercase(group.name)
        list.contains(scim.allowed, name)
        || result.is_ok(list.key_find(scim.groups, name))
      }
      None -> False
    }
  }
  let members = fn(group: Option(Group)) {
    case group {
      Some(group) -> group.members
      None -> []
    }
  }
  let name = fn(group: Option(Group)) {
    option.map(group, fn(group) { string.lowercase(group.name) })
  }
  let #(old, new) = #(members(before), members(after))
  let changed = case counts(before) || counts(after) {
    False -> []
    True ->
      case name(before) == name(after) {
        False -> list.unique(list.append(old, new))
        True ->
          list.append(
            list.filter(old, fn(id) { !list.contains(new, id) }),
            list.filter(new, fn(id) { !list.contains(old, id) }),
          )
      }
  }
  use shut <- result.map(
    // Whoever was removed has left every group, so each member is there.
    list.try_map(changed, fn(id) {
      directory.user(copy, id)
      |> copied
      |> result.try(follow(transaction, scim, _))
    }),
  )
  list.flatten(shut)
}

fn follow(
  transaction: pog.Connection,
  scim: Scim,
  user: User,
) -> Result(List(String), Stop) {
  directory_sync.follow(transaction, scim, user) |> result.map_error(Sync)
}

fn copied(result: Result(value, directory.Refusal)) -> Result(value, Stop) {
  result.map_error(result, fn(refusal) { Sync(directory_sync.Copy(refusal)) })
}

/// The change to the copy and what follows from it are one transaction, one at
/// a time. A large group takes longer than an ordinary transaction may.
fn change(
  context: Context,
  work: fn(pog.Connection, directory.Store) -> Result(Done, Stop),
) -> Response {
  let done = {
    use transaction <- storage.long_transaction(
      context.database,
      on_failure: Database,
    )
    let copy = directory.postgres(transaction)
    use Nil <- result.try(directory.lock(copy) |> copied)
    work(transaction, copy)
  }
  case done {
    Ok(Done(status:, body:, shut:)) -> {
      list.each(shut, directory_sync.forget_keys(context.database, _))
      case body {
        Some(body) -> answer(status, body)
        None -> wisp.response(status)
      }
    }
    Error(stop) -> refuse(stop)
  }
}

fn search(
  request: Request,
  name_attribute: String,
) -> Result(directory.Search, Stop) {
  case list.key_find(wisp.get_query(request), "filter") {
    Error(Nil) -> Ok(directory.everything)
    Ok(filter) -> {
      use #(attribute, value) <- result.try(
        scim_wire.comparison(filter) |> result.map_error(Unread),
      )
      let search = case attribute {
        "id" -> Ok(directory.Search(..directory.everything, id: value))
        "externalid" ->
          Ok(directory.Search(..directory.everything, external_id: value))
        _ if attribute == name_attribute ->
          Ok(directory.Search(..directory.everything, name: value))
        _ -> Error(Unread(scim_wire.Unread("invalidFilter")))
      }
      // An empty value asks for nothing in the copy, and here it matches
      // nobody.
      case value {
        "" -> Error(Unread(scim_wire.Unread("invalidFilter")))
        _ -> search
      }
    }
  }
}

fn listed(request: Request, all: List(Json)) -> Done {
  let query = wisp.get_query(request)
  shown(200, scim_reply.page(query, all, limit: page_limit), [])
}

fn shown(status: Int, body: Json, shut: List(String)) -> Done {
  Done(status, Some(body), shut)
}

fn answer(status: Int, body: Json) -> Response {
  wisp.response(status)
  |> wisp.string_body(json.to_string(body))
  |> response.set_header("content-type", "application/scim+json")
}

fn problem(status: Int, scim_type: Option(String), detail: String) -> Response {
  answer(status, scim_reply.error_json(status, scim_type, detail))
}

fn refuse(stop: Stop) -> Response {
  case stop {
    Unread(scim_wire.Unread(scim_type:)) ->
      problem(400, Some(scim_type), "the request was not understood")
    Sync(directory_sync.Copy(refusal)) ->
      case refusal {
        directory.Invalid(field:) ->
          problem(400, Some("invalidValue"), "invalid " <> field)
        directory.Taken(field:) ->
          problem(409, Some("uniqueness"), field <> " is taken")
        directory.NotFound -> problem(404, None, "there is no such resource")
        directory.TryAgain -> again()
        directory.Failed(detail:) -> defect(detail)
      }
    Database(storage.Unavailable) -> again()
    Sync(directory_sync.People(_))
    | Sync(directory_sync.Rights(_))
    | Sync(directory_sync.Keys(_))
    | Sync(directory_sync.Database(_))
    | Database(storage.Constraint(_))
    | Database(storage.Defect(_)) -> defect(string.inspect(stop))
  }
}

fn again() -> Response {
  problem(503, None, "try again")
}

/// The details go to the log. A directory sends the change again.
fn defect(detail: String) -> Response {
  wisp.log_error("scim: " <> detail)
  problem(500, None, "the change was not made")
}
