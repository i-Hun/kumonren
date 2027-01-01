//// What the hub answers to a company directory, in the JSON of SCIM 2.0. Pure.

import directory.{type Group, type User}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

const user_schema = "urn:ietf:params:scim:schemas:core:2.0:User"

const group_schema = "urn:ietf:params:scim:schemas:core:2.0:Group"

const list_schema = "urn:ietf:params:scim:api:messages:2.0:ListResponse"

const error_schema = "urn:ietf:params:scim:api:messages:2.0:Error"

const config_schema =
  "urn:ietf:params:scim:schemas:core:2.0:ServiceProviderConfig"

pub fn user_json(user: User) -> Json {
  let fields = [
    #("schemas", json.array([user_schema], json.string)),
    #("id", json.string(user.id)),
    #("userName", json.string(user.user_name)),
    #("displayName", json.string(user.name)),
    #("active", json.bool(user.active)),
    #("meta", json.object([#("resourceType", json.string("User"))])),
  ]
  json.object(with_external_id(fields, user.external_id))
}

/// `members` is left out when the directory asks for that.
pub fn group_json(group: Group, members members: Bool) -> Json {
  let fields = [
    #("schemas", json.array([group_schema], json.string)),
    #("id", json.string(group.id)),
    #("displayName", json.string(group.name)),
    #("meta", json.object([#("resourceType", json.string("Group"))])),
  ]
  let fields = case members {
    True -> [
      #(
        "members",
        json.array(group.members, fn(id) {
          json.object([#("value", json.string(id))])
        }),
      ),
      ..fields
    ]
    False -> fields
  }
  json.object(with_external_id(fields, group.external_id))
}

fn with_external_id(
  fields: List(#(String, Json)),
  external_id: Option(String),
) -> List(#(String, Json)) {
  case external_id {
    Some(id) -> [#("externalId", json.string(id)), ..fields]
    None -> fields
  }
}

/// One page of a list after the `skipped` ones. SCIM counts from 1.
pub fn page_json(
  resources: List(Json),
  skipped: Int,
  total total: Int,
) -> Json {
  json.object([
    #("schemas", json.array([list_schema], json.string)),
    #("totalResults", json.int(total)),
    #("startIndex", json.int(skipped + 1)),
    #("itemsPerPage", json.int(list.length(resources))),
    #("Resources", json.preprocessed_array(resources)),
  ])
}

pub fn error_json(
  status: Int,
  scim_type: Option(String),
  detail: String,
) -> Json {
  let fields = [
    #("schemas", json.array([error_schema], json.string)),
    #("status", json.string(int.to_string(status))),
    #("detail", json.string(detail)),
  ]
  json.object(case scim_type {
    Some(scim_type) -> [#("scimType", json.string(scim_type)), ..fields]
    None -> fields
  })
}

/// What the hub does of the protocol.
pub fn config_json(page_limit: Int) -> Json {
  let supported = fn(yes) { json.object([#("supported", json.bool(yes))]) }
  json.object([
    #("schemas", json.array([config_schema], json.string)),
    #("patch", supported(True)),
    #(
      "bulk",
      json.object([
        #("supported", json.bool(False)),
        #("maxOperations", json.int(0)),
        #("maxPayloadSize", json.int(0)),
      ]),
    ),
    #(
      "filter",
      json.object([
        #("supported", json.bool(True)),
        #("maxResults", json.int(page_limit)),
      ]),
    ),
    #("changePassword", supported(False)),
    #("sort", supported(False)),
    #("etag", supported(False)),
    #(
      "authenticationSchemes",
      json.preprocessed_array([
        json.object([
          #("type", json.string("oauthbearertoken")),
          #("name", json.string("Bearer token")),
          #("description", json.string("The key of the directory")),
        ]),
      ]),
    ),
  ])
}

/// The part of a list that the query of a directory asks for.
pub fn page_asked(
  query: List(#(String, String)),
  limit limit: Int,
) -> directory.Page {
  let number = fn(name, or) {
    list.key_find(query, name)
    |> result.try(int.parse)
    |> result.unwrap(or)
  }
  directory.Page(
    // PostgreSQL takes no larger number.
    skip: int.clamp(number("startIndex", 1) - 1, 0, 2_147_483_647),
    take: int.clamp(number("count", 100), 0, limit),
  )
}
