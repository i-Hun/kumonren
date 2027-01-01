//// What a directory sends, in the JSON of SCIM 2.0 (RFC 7643 and 7644). Only
//// the parts that the copy keeps are read; directories send many more, and
//// those are left out. `hub/scim_reply` writes the answers. Pure.

import directory.{type Group, type NewGroup, type NewUser, type User}
import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string

/// The body or the filter is not what SCIM says, or asks more than the hub does.
/// The text is the `scimType` of the answer.
pub type Unread {
  Unread(scim_type: String)
}

/// One operation of a `PATCH`. `value` is `None` when there is none.
pub type Operation {
  Operation(op: Op, path: Option(String), value: Option(Dynamic))
}

pub type Op {
  Add
  Remove
  Replace
}

pub fn user(body: String) -> Result(NewUser, Unread) {
  use value <- result.try(parse(body))
  use user_name <- result.try(
    read(value, ["userName"], decode.string)
    |> option.to_result(Unread("invalidValue")),
  )
  let empty =
    directory.NewUser(user_name:, external_id: None, name: "", active: True)
  use fields <- result.try(object(value))
  use user <- result.map(list.try_fold(fields, empty, set_user))
  directory.NewUser(..user, name: shown_name(value))
}

pub fn group(body: String) -> Result(NewGroup, Unread) {
  use value <- result.try(parse(body))
  use name <- result.try(
    read(value, ["displayName"], decode.string)
    |> option.to_result(Unread("invalidValue")),
  )
  use members <- result.map(case read(value, ["members"], decode.dynamic) {
    Some(members) -> member_ids(members)
    None -> Ok([])
  })
  directory.NewGroup(
    name:,
    external_id: read(value, ["externalId"], decode.string),
    members:,
  )
}

pub fn operations(body: String) -> Result(List(Operation), Unread) {
  use value <- result.try(parse(body))
  let operation = {
    use op <- decode.field("op", decode.string)
    use path <- decode.optional_field(
      "path",
      None,
      decode.optional(decode.string),
    )
    use value <- decode.optional_field(
      "value",
      None,
      decode.map(decode.dynamic, Some),
    )
    decode.success(#(op, path, value))
  }
  use found <- result.try(
    decode.run(value, decode.at(["Operations"], decode.list(operation)))
    |> result.replace_error(Unread("invalidSyntax")),
  )
  use #(op, path, value) <- list.try_map(found)
  use op <- result.map(case string.lowercase(op) {
    "add" -> Ok(Add)
    "remove" -> Ok(Remove)
    "replace" -> Ok(Replace)
    _ -> Error(Unread("invalidSyntax"))
  })
  Operation(op:, path:, value:)
}

/// The user after a `PUT`. An attribute that it leaves out stays as it was: a
/// missing `active` must not let in again, nor a missing `externalId` turn the
/// entry into another person.
pub fn replaced_user(user: User, body: String) -> Result(NewUser, Unread) {
  use value <- result.try(parse(body))
  patched_user(user, [Operation(Replace, None, Some(value))])
}

/// The user after the operations.
pub fn patched_user(
  user: User,
  operations: List(Operation),
) -> Result(NewUser, Unread) {
  let start =
    directory.NewUser(
      user_name: user.user_name,
      external_id: user.external_id,
      name: user.name,
      active: user.active,
    )
  use user, Operation(op:, path:, value:) <- list.try_fold(operations, start)
  case op {
    Remove ->
      case path {
        Some("externalId") -> Ok(directory.NewUser(..user, external_id: None))
        _ -> Ok(user)
      }
    Add | Replace -> set_attributes(user, path, value)
  }
}

fn set_attributes(
  user: NewUser,
  path: Option(String),
  value: Option(Dynamic),
) -> Result(NewUser, Unread) {
  use value <- result.try(option.to_result(value, Unread("invalidValue")))
  case path {
    Some(path) -> set_user(user, #(path, value))
    None -> {
      use fields <- result.try(object(value))
      use user <- result.map(list.try_fold(fields, user, set_user))
      case shown_name(value) {
        "" -> user
        name -> directory.NewUser(..user, name:)
      }
    }
  }
}

/// The group after the operations.
pub fn patched_group(
  group: Group,
  operations: List(Operation),
) -> Result(NewGroup, Unread) {
  let start =
    directory.NewGroup(
      name: group.name,
      external_id: group.external_id,
      members: group.members,
    )
  use group, Operation(op:, path:, value:) <- list.try_fold(operations, start)
  case path {
    Some("members") -> change_members(group, op, value)
    Some("members[" <> filter) -> {
      use Nil <- result.try(case op {
        Remove -> Ok(Nil)
        Add | Replace -> Error(Unread("invalidPath"))
      })
      use id <- result.map(one_member(filter))
      without(group, [id])
    }
    Some("externalId") ->
      case op {
        Remove -> Ok(directory.NewGroup(..group, external_id: None))
        Add | Replace -> {
          use id <- result.map(given(value))
          directory.NewGroup(..group, external_id: Some(id))
        }
      }
    Some("displayName") -> {
      use name <- result.map(given(value))
      directory.NewGroup(..group, name:)
    }
    None -> set_group(group, op, value)
    Some(_) -> Error(Unread("invalidPath"))
  }
}

fn given(value: Option(Dynamic)) -> Result(String, Unread) {
  option.to_result(value, Unread("invalidValue")) |> result.try(text)
}

/// An operation without a path: the value names the attributes.
fn set_group(
  group: NewGroup,
  op: Op,
  value: Option(Dynamic),
) -> Result(NewGroup, Unread) {
  use value <- result.try(option.to_result(value, Unread("invalidValue")))
  let name = read(value, ["displayName"], decode.string)
  let external_id = read(value, ["externalId"], decode.string)
  let group =
    directory.NewGroup(
      ..group,
      name: option.unwrap(name, group.name),
      external_id: option.or(external_id, group.external_id),
    )
  case read(value, ["members"], decode.dynamic) {
    Some(members) -> change_members(group, op, Some(members))
    None -> Ok(group)
  }
}

/// `add` joins, `replace` puts in place of all, `remove` takes the ones named
/// away, or all of them.
fn change_members(
  group: NewGroup,
  op: Op,
  value: Option(Dynamic),
) -> Result(NewGroup, Unread) {
  use named <- result.map(case value {
    Some(value) -> member_ids(value) |> result.map(Some)
    None -> Ok(None)
  })
  case op {
    Add ->
      directory.NewGroup(
        ..group,
        members: list.append(group.members, option.unwrap(named, [])),
      )
    Replace ->
      directory.NewGroup(..group, members: option.unwrap(named, group.members))
    Remove ->
      case named {
        Some(ids) -> without(group, ids)
        None -> directory.NewGroup(..group, members: [])
      }
  }
}

fn without(group: NewGroup, ids: List(String)) -> NewGroup {
  let ids = set.from_list(ids)
  directory.NewGroup(
    ..group,
    members: list.filter(group.members, fn(id) { !set.contains(ids, id) }),
  )
}

/// `value eq "<id>"]`
fn one_member(filter: String) -> Result(String, Unread) {
  case comparison(string.drop_end(filter, 1)), string.ends_with(filter, "]") {
    Ok(#("value", id)), True -> Ok(id)
    _, _ -> Error(Unread("invalidPath"))
  }
}

fn member_ids(value: Dynamic) -> Result(List(String), Unread) {
  decode.run(value, decode.list(decode.at(["value"], decode.string)))
  |> result.replace_error(Unread("invalidValue"))
}

/// An attribute that the copy does not keep, or a value of the wrong kind,
/// changes nothing. An `active` that says neither yes nor no is refused: taken
/// for nothing, it could leave somebody in who has left.
fn set_user(
  user: NewUser,
  field: #(String, Dynamic),
) -> Result(NewUser, Unread) {
  let #(path, value) = field
  let kept = fn(change: fn(String) -> NewUser) {
    Ok(text(value) |> result.map(change) |> result.unwrap(user))
  }
  case string.lowercase(path) {
    "username" -> kept(fn(user_name) { directory.NewUser(..user, user_name:) })
    "externalid" ->
      kept(fn(id) { directory.NewUser(..user, external_id: Some(id)) })
    "displayname" | "name.formatted" ->
      kept(fn(name) { directory.NewUser(..user, name:) })
    "active" ->
      case flag(value) {
        Some(active) -> Ok(directory.NewUser(..user, active:))
        None -> Error(Unread("invalidValue"))
      }
    _ -> Ok(user)
  }
}

fn flag(value: Dynamic) -> Option(Bool) {
  case decode.run(value, decode.bool) {
    Ok(flag) -> Some(flag)
    Error(_) ->
      case decode.run(value, decode.string) |> result.map(string.lowercase) {
        Ok("true") -> Some(True)
        Ok("false") -> Some(False)
        _ -> None
      }
  }
}

/// `displayName`, or else the parts of `name`. Empty when there is none.
fn shown_name(value: Dynamic) -> String {
  let at = fn(path) { read(value, path, decode.string) }
  let parts =
    [at(["name", "givenName"]), at(["name", "familyName"])]
    |> option.values
    |> string.join(" ")
  at(["displayName"])
  |> option.or(at(["name", "formatted"]))
  |> option.unwrap(parts)
}

/// `attribute eq "value"`, the only filter that directories need. The name of
/// the attribute comes back in lower case.
pub fn comparison(filter: String) -> Result(#(String, String), Unread) {
  let found = {
    use #(attribute, rest) <- result.try(string.split_once(
      string.trim(filter),
      " ",
    ))
    use #(operator, value) <- result.try(string.split_once(rest, " "))
    use value <- result.try(
      json.parse(value, decode.string) |> result.replace_error(Nil),
    )
    case string.lowercase(operator) {
      "eq" -> Ok(#(string.lowercase(attribute), value))
      _ -> Error(Nil)
    }
  }
  result.replace_error(found, Unread("invalidFilter"))
}

fn parse(body: String) -> Result(Dynamic, Unread) {
  json.parse(body, decode.dynamic)
  |> result.replace_error(Unread("invalidSyntax"))
}

fn object(value: Dynamic) -> Result(List(#(String, Dynamic)), Unread) {
  decode.run(value, decode.dict(decode.string, decode.dynamic))
  |> result.map(dict.to_list)
  |> result.replace_error(Unread("invalidSyntax"))
}

fn text(value: Dynamic) -> Result(String, Unread) {
  decode.run(value, decode.string)
  |> result.replace_error(Unread("invalidValue"))
}

fn read(
  value: Dynamic,
  path: List(String),
  decoder: Decoder(found),
) -> Option(found) {
  decode.run(value, decode.at(path, decoder)) |> option.from_result
}
