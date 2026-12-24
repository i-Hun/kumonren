//// The calls of the operations on the files of a conversation, the same for
//// both agents: success and each error.

import files
import gleam/http.{Delete, Get, Post}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/context.{type Context, Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import wisp.{type Request}
import wisp/simulate

/// Where the conversations of the local user with an agent are. `foreign` is
/// the address of one that they may not use.
pub type Place {
  Place(context: Context, root: String, foreign: String)
}

pub fn file_calls(of: Operation, place: Place) -> Nil {
  let one = string.ends_with(of.path, "/files/{id}")
  case of.method, one {
    Post, False -> upload(of, place)
    Get, False -> list_files(of, place)
    Get, True -> one_file(of, place, 200, "a,b\n")
    Delete, True -> one_file(of, place, 204, "")
    _, _ -> panic as { "no calls test for " <> of.path }
  }
}

fn try(
  context: Context,
  of: Operation,
  status: Int,
  request: Request,
) -> #(Int, String) {
  openapi_calls.expect(context, of, status, request)
}

fn sending(conversation: String, name: String, content: BitArray) -> Request {
  simulate.request(Post, conversation <> "/files?name=" <> name)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> simulate.bit_array_body(content)
}

fn upload(of: Operation, place: Place) -> Nil {
  let Place(context:, root:, foreign:) = place
  let conversation = root <> support.fresh("s")
  let request = sending(conversation, "a.csv", <<"a,b\n":utf8>>)
  let kept = try(context, of, 200, request)
  assert try(context, of, 200, request) == kept
  let without_key = api_session_support.without_form_key(context, request)
  let over = <<0:size({ { files.byte_limit + 1 } * 8 })>>
  let refused = [
    try(context, of, 401, openapi_calls.without_token(request)),
    try(context, of, 403, without_key),
    try(context, of, 404, sending(foreign, "a.csv", <<"a":utf8>>)),
    try(Context(..context, sandbox: None), of, 409, request),
    try(context, of, 413, sending(conversation, "a.csv", over)),
    try(context, of, 422, sending(root <> "a.b", "a.csv", <<"a":utf8>>)),
    try(context, of, 422, sending(conversation, "", <<"a":utf8>>)),
    try(context, of, 422, sending(conversation, "a.csv", <<>>)),
  ]
  openapi_calls.covered(of, [
    kept,
    ..list.append(refused, failures(context, of, request))
  ])
}

/// The files are in a database that is broken or away.
fn failures(
  context: Context,
  of: Operation,
  request: Request,
) -> List(#(Int, String)) {
  use defect <- broken.database_defect(context)
  use away <- broken.database_away(context)
  [try(defect, of, 500, request), try(away, of, 503, request)]
}

/// The address of a new conversation with one file, and the id of the file.
fn with_file(place: Place) -> #(String, String) {
  let conversation = place.root <> support.fresh("s")
  let assert #(200, kept) =
    support.send(
      place.context,
      sending(conversation, "a.csv", <<"a,b\n":utf8>>),
    )
  #(conversation, support.text_of(kept, "id"))
}

fn asking(of: Operation, path: String) -> Request {
  simulate.request(of.method, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn list_files(of: Operation, place: Place) -> Nil {
  let context = place.context
  let #(conversation, id) = with_file(place)
  let request = asking(of, conversation <> "/files")
  let shown = try(context, of, 200, request)
  assert string.contains(shown.1, id)
  openapi_calls.covered(of, [
    shown,
    try(context, of, 401, openapi_calls.without_token(request)),
    try(context, of, 404, asking(of, place.foreign <> "/files")),
    try(context, of, 422, asking(of, place.root <> "a.b/files")),
    ..failures(context, of, request)
  ])
}

fn one_file(of: Operation, place: Place, status: Int, body: String) -> Nil {
  let context = place.context
  let #(conversation, id) = with_file(place)
  let file = "/files/" <> id
  let request = asking(of, conversation <> file)
  // Reading needs no form key.
  let without_key = case of.method == Get {
    True -> []
    False -> {
      let request = api_session_support.without_form_key(context, request)
      [try(context, of, 403, request)]
    }
  }
  // The one call that a removal would change comes last.
  let refused = [
    try(context, of, 401, openapi_calls.without_token(request)),
    try(context, of, 404, asking(of, place.foreign <> file)),
    try(context, of, 404, asking(of, with_file(place).0 <> "/files/other")),
    try(context, of, 422, asking(of, place.root <> "a.b" <> file)),
    ..list.append(without_key, failures(context, of, request))
  ]
  let done = try(context, of, status, request)
  assert done.1 == body
  openapi_calls.covered(of, [done, ..refused])
}
