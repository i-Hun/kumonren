//// Where a company directory keeps the hub up to date: SCIM 2.0 under `/scim/v2`.

import directory.{type Group, type User}
import gleam/http.{Delete, Get, Patch, Post, Put}
import gleam/http/response
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Scim}
import hub/context.{type Context, Context}
import hub/directory_settle.{type Left, Shut}
import hub/directory_sync
import hub/record
import hub/scim_reply
import hub/scim_setting
import hub/scim_wire
import hub/sign_in_ways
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

/// An answer, and what it leaves to do after the commit.
type Done {
  Done(status: Int, body: Option(Json), left: Left)
}

pub fn handle(
  request: Request,
  context: Context,
  path: List(String),
) -> Response {
  case sign_in_ways.directory(context) {
    Error(failure) -> refuse(Database(failure))
    Ok(None) -> wisp.not_found()
    Ok(Some(scim)) -> {
      let opens = scim_setting.is_directory(scim, request)
      use <- record.require(context, opens, "scim")
      case request.method, path {
        Get, ["ServiceProviderConfig"] ->
          answer(200, scim_reply.config_json(page_limit))
        Get, ["Users"]
        | Get, ["Users", _]
        | Get, ["Groups"]
        | Get, ["Groups", _]
        -> read(request, context, path)
        Delete, ["Users", _] -> users(request, context, path, "")
        Post, ["Users"] | Put, ["Users", _] | Patch, ["Users", _] -> {
          use body <- wisp.require_string_body(request)
          users(request, context, path, body)
        }
        Delete, ["Groups", _] -> groups(request, context, path, "")
        Post, ["Groups"] | Put, ["Groups", _] | Patch, ["Groups", _] -> {
          use body <- wisp.require_string_body(request)
          groups(request, context, path, body)
        }
        _, _ -> problem(404, None, "there is no such resource")
      }
    }
  }
}

/// Reading waits for no change of the copy and holds up none.
fn read(request: Request, context: Context, path: List(String)) -> Response {
  let copy = directory.postgres(context.database)
  let members = shows_members(request)
  let group_json = scim_reply.group_json(_, members:)
  let page = scim_reply.page_asked(wisp.get_query(request), limit: page_limit)
  let listed = fn(found: #(List(a), Int), json) {
    scim_reply.page_json(list.map(found.0, json), page.skip, total: found.1)
  }
  let found = case path {
    ["Users"] -> {
      use search <- result.try(search(request, "username"))
      directory.list_users(copy, search, page)
      |> result.map(listed(_, scim_reply.user_json))
      |> copied
    }
    ["Groups"] -> {
      use search <- result.try(search(request, "displayname"))
      directory.list_groups(copy, search, page, members:)
      |> result.map(listed(_, group_json))
      |> copied
    }
    ["Users", id] ->
      directory.user(copy, id) |> result.map(scim_reply.user_json) |> copied
    ["Groups", id] ->
      directory.group(copy, id) |> result.map(group_json) |> copied
    _ -> Error(Sync(directory_sync.Copy(directory.NotFound)))
  }
  case found {
    Ok(body) -> answer(200, body)
    Error(stop) -> refuse(stop)
  }
}

fn shows_members(request: Request) -> Bool {
  list.key_find(wisp.get_query(request), "excludedAttributes") != Ok("members")
}

fn users(
  request: Request,
  context: Context,
  path: List(String),
  body: String,
) -> Response {
  use transaction, copy, scim <- change(context)
  case request.method, path {
    Post, ["Users"] -> {
      use new <- result.try(scim_wire.user(body) |> result.map_error(Unread))
      use user <- result.try(
        directory.create_user(copy, new, subject: subject(scim, new))
        |> copied,
      )
      use left <- result.map(follow(transaction, scim, [user], None))
      shown(201, scim_reply.user_json(user), left)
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
      use left <- result.map(follow(transaction, scim, [user], None))
      Done(204, None, left)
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
  let released = case old.subject == user.subject {
    True -> None
    False -> old.subject
  }
  use left <- result.map(follow(transaction, scim, [user], released))
  shown(200, scim_reply.user_json(user), left)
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
  path: List(String),
  body: String,
) -> Response {
  let json = scim_reply.group_json(_, members: shows_members(request))
  use transaction, copy, scim <- change(context)
  case request.method, path {
    Post, ["Groups"] -> {
      use new <- result.try(scim_wire.group(body) |> result.map_error(Unread))
      use group <- result.try(directory.create_group(copy, new) |> copied)
      use left <- result.map(members_follow(
        transaction,
        scim,
        None,
        Some(group),
      ))
      shown(201, json(group), left)
    }
    Put, ["Groups", id] -> {
      use new <- result.try(scim_wire.group(body) |> result.map_error(Unread))
      use old <- result.try(directory.group(copy, id) |> copied)
      use group <- result.try(directory.replace_group(copy, id, new) |> copied)
      use left <- result.map(members_follow(
        transaction,
        scim,
        Some(old),
        Some(group),
      ))
      shown(200, json(group), left)
    }
    Patch, ["Groups", id] -> {
      use old <- result.try(directory.group(copy, id) |> copied)
      use new <- result.try(
        scim_wire.operations(body)
        |> result.try(scim_wire.patched_group(old, _))
        |> result.map_error(Unread),
      )
      use group <- result.try(directory.replace_group(copy, id, new) |> copied)
      use left <- result.map(members_follow(
        transaction,
        scim,
        Some(old),
        Some(group),
      ))
      shown(200, json(group), left)
    }
    _, ["Groups", id] -> {
      use group <- result.try(directory.remove_group(copy, id) |> copied)
      use left <- result.map(members_follow(
        transaction,
        scim,
        Some(group),
        None,
      ))
      Done(204, None, left)
    }
    _, _ -> Error(Sync(directory_sync.Copy(directory.NotFound)))
  }
}

fn members_follow(
  transaction: pog.Connection,
  scim: Scim,
  before: Option(Group),
  after: Option(Group),
) -> Result(Left, Stop) {
  directory_settle.group_changed(transaction, scim, before, after)
  |> result.map_error(Sync)
}

fn follow(
  transaction: pog.Connection,
  scim: Scim,
  users: List(User),
  released: Option(String),
) -> Result(Left, Stop) {
  directory_sync.follow(transaction, scim, users, released:)
  |> result.map(Shut)
  |> result.map_error(Sync)
}

fn copied(result: Result(value, directory.Refusal)) -> Result(value, Stop) {
  result.map_error(result, fn(refusal) { Sync(directory_sync.Copy(refusal)) })
}

/// The change to the copy and what follows from it are one transaction, one at
/// a time, unless it concerns many people.
fn change(
  context: Context,
  work: fn(pog.Connection, directory.Store, Scim) -> Result(Done, Stop),
) -> Response {
  let done = {
    use transaction <- storage.long_transaction(
      context.database,
      on_failure: Database,
    )
    let copy = directory.postgres(transaction)
    use Nil <- result.try(directory.lock(copy) |> copied)
    // Whoever had the lock may have changed the settings.
    use scim <- result.try(
      sign_in_ways.directory(Context(..context, database: transaction))
      |> result.map_error(Database),
    )
    use scim <- result.try(option.to_result(
      scim,
      Sync(directory_sync.Copy(directory.NotFound)),
    ))
    work(transaction, copy, scim)
  }
  case done {
    Ok(Done(status:, body:, left:)) -> {
      directory_settle.after_commit(context, left)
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

fn shown(status: Int, body: Json, left: Left) -> Done {
  Done(status, Some(body), left)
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
    | Sync(directory_sync.StillBehind)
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
