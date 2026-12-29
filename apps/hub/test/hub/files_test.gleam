//// A file from the person to the agent and from the agent to the person,
//// through the router on PostgreSQL. What a sandbox does with a file is in the
//// tests of the engine.

import audit
import files
import gleam/bit_array
import gleam/dynamic/decode
import gleam/http.{Delete, Get, Post}
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/string
import gleam/uri
import hub/access
import hub/action_log_support
import hub/company_people
import hub/context.{type Context, Context}
import hub/file_api
import hub/kept_objects
import hub/operator
import hub/outside
import hub/router
import hub/support.{type Turn}
import objects
import people
import wisp.{type Request, type Response}
import wisp/simulate

/// Every byte value, so that nothing on the way reads the bytes as text.
fn bytes(number: Int) -> BitArray {
  list.repeat(Nil, 256)
  |> list.index_fold(<<number:32>>, fn(bytes, _, index) {
    <<bytes:bits, index>>
  })
}

fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  run(support.in_sandbox(context, support.fresh("box")))
}

fn root(session: String) -> String {
  "/api/v1/sessions/" <> session
}

fn request(method: http.Method, path: String) -> Request {
  simulate.request(method, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn upload(
  context: Context,
  session: String,
  name: String,
  content: BitArray,
) -> #(Int, String) {
  let path = root(session) <> "/files?name=" <> uri.percent_encode(name)
  support.send(context, request(Post, path) |> simulate.bit_array_body(content))
}

fn attached(
  context: Context,
  session: String,
  name: String,
  content: BitArray,
) -> String {
  let assert #(200, kept) = upload(context, session, name, content)
  support.text_of(kept, "id")
}

fn say(
  context: Context,
  session: String,
  key: String,
  text: String,
  ids: List(String),
) -> #(Int, String) {
  let body = [
    #("text", json.string(text)),
    #("files", json.array(ids, json.string)),
  ]
  let path = root(session) <> "/messages"
  support.send(context, support.post(path, support.access_token, key, body))
}

fn names(context: Context, session: String) -> List(String) {
  let assert #(200, body) =
    support.send(context, request(Get, root(session) <> "/files"))
  let assert Ok(names) =
    json.parse(
      body,
      decode.at(["files"], decode.list(decode.at(["name"], decode.string))),
    )
  names
}

fn download(context: Context, session: String, id: String) -> Response {
  router.handle(request(Get, root(session) <> "/files/" <> id), context)
}

/// What the engine asks for.
fn ask(
  context: Context,
  turn: Turn,
  action: String,
  fields: List(#(String, Json)),
) -> #(Int, String) {
  support.call(context, turn, turn.token, "files", "key", [
    #("action", json.string(action)),
    ..fields
  ])
}

fn read(context: Context, turn: Turn, id: String) -> #(Int, String) {
  ask(context, turn, "read", [#("file", json.string(id))])
}

fn give(
  context: Context,
  turn: Turn,
  name: String,
  content: BitArray,
) -> #(Int, String) {
  ask(context, turn, "send", [
    #("name", json.string(name)),
    #("content", json.string(bit_array.base64_encode(content, True))),
  ])
}

const unknown_file = #(404, "{\"error\":\"unknown_file\"}")

pub fn a_file_of_the_person_reaches_the_agent_byte_for_byte_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  // The file may come before the first message.
  let id = attached(context, session, "out/отчёт.csv", bytes(1))
  let question = support.fresh("What is in it?")
  let assert #(202, _) = say(context, session, "r-1", question, [id])

  let line = "[attached file " <> id <> ": отчёт.csv, 260 bytes]"
  let #(claim_key, claim) =
    support.claim_until(context, question <> "\n\n" <> line, 1000)
  let turn =
    support.Turn(
      id: support.text_of(claim, "turn_id"),
      token: support.text_of(claim, "token"),
      claim_key:,
    )
  assert ask(context, turn, "list", [])
    == #(
      200,
      "{\"content\":\"" <> id <> " отчёт.csv, 260 bytes, from the person\"}",
    )
  let assert #(200, file) = read(context, turn, id)
  assert support.text_of(file, "name") == "отчёт.csv"
  assert bit_array.base64_decode(support.text_of(file, "content"))
    == Ok(bytes(1))
}

pub fn an_attachment_counts_as_outside_for_skill_changes_once_posted_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let assert #(202, _) = say(context, session, "r-1", "Review a report.", [])
  let csv = <<"month,count\nMay,24\n":utf8>>
  let id = attached(context, session, "report.csv", csv)

  assert outside.for_skill(context.database, session) == Ok(False)
  let assert #(202, _) = say(context, session, "r-2", "What is in it?", [id])
  assert outside.for_skill(context.database, session) == Ok(True)
  assert outside.reached(context, session) == Ok(False)
}

pub fn a_conversation_opened_by_a_file_alone_is_listed_by_its_name_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let id = attached(context, session, "may.csv", bytes(1))
  let assert #(202, _) = say(context, session, "r-1", "", [id])

  let assert #(200, body) =
    support.send(context, request(Get, "/api/v1/sessions"))
  assert string.contains(body, "\"title\":\"may.csv\"")
}

pub fn a_file_of_the_agent_is_downloaded_as_it_was_sent_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let assert #(200, first) = give(context, turn, "/sandbox/a.html", bytes(1))
  // The same call again, and then the file in the sandbox has changed.
  assert give(context, turn, "/sandbox/a.html", bytes(1)) == #(200, first)
  let assert #(200, second) = give(context, turn, "/sandbox/a.html", bytes(2))
  assert names(context, session) == ["a.html", "a.html"]

  use #(kept, content) <- list.each([#(first, bytes(1)), #(second, bytes(2))])
  assert support.text_of(kept, "turn_id") == turn.id
  let answer = download(context, session, support.text_of(kept, "id"))
  assert answer.status == 200
  assert simulate.read_body_bits(answer) == content
}

/// Whatever a file claims to be, a browser saves it and runs nothing.
pub fn a_download_is_never_a_page_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let page = <<"<script>alert(1)</script>":utf8>>
  use #(name, encoded) <- list.each([
    #("page.html", "page.html"),
    #("отчёт \"май\".html", uri.percent_encode("отчёт \"май\".html")),
    #("it's; filename=x.html", "it%27s%3B%20filename%3Dx.html"),
    #("a (1)*.html", "a%20%281%29%2A.html"),
    #("a\r\nset-cookie: x=y.html", "aset-cookie%3A%20x%3Dy.html"),
  ])
  let answer =
    download(context, session, attached(context, session, name, page))
  use #(header, value) <- list.each([
    #("content-type", "application/octet-stream"),
    #("content-disposition", "attachment; filename*=UTF-8''" <> encoded),
    #("x-content-type-options", "nosniff"),
    #("content-security-policy", "sandbox"),
    #("cache-control", "no-store"),
  ])
  assert response.get_header(answer, header) == Ok(value)
}

/// A list fills the context of the model, so it has an end.
pub fn the_agent_sees_the_newest_files_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  list.repeat(Nil, 101)
  |> list.index_map(fn(_, index) { index })
  |> list.each(fn(index) {
    attached(context, session, int.to_string(index) <> ".csv", bytes(1))
  })
  let assert #(200, listed) = ask(context, turn, "list", [])
  assert string.contains(listed, "without 1\\n")
  assert string.contains(listed, " 100.csv, ")
  assert !string.contains(listed, " 0.csv, ")
}

/// Another conversation of the same person counts as well: a file is where it
/// was sent and nowhere else.
pub fn a_file_exists_only_in_its_conversation_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let id = attached(context, session, "a.csv", bytes(1))
  let other = support.fresh("s")
  let turn = support.claimed(context, other)

  let answer = download(context, other, id)
  assert #(answer.status, simulate.read_body(answer)) == unknown_file
  assert support.send(context, request(Delete, root(other) <> "/files/" <> id))
    == unknown_file
  assert say(context, other, "r-2", "Read it", [id])
    == #(422, "{\"error\":\"unknown_file\"}")
  assert read(context, turn, id) == unknown_file
  assert ask(context, turn, "list", [])
    == #(200, "{\"content\":\"no files in this conversation\"}")
  assert names(context, session) == ["a.csv"]
}

/// To anybody else the conversation itself does not exist, whether or not the
/// file does.
pub fn the_files_of_a_colleague_do_not_exist_test() -> Nil {
  use context <- with_hub
  let colleague = company_people.someone(context.database, "Colleague")
  let name = support.fresh("work")
  let assert Ok(session) =
    context.conversations.open(colleague.id, name, support.fresh("s"))
  let assert Ok(file) =
    files.attach(
      context.database,
      context.bucket,
      session_id: session,
      person_id: colleague.id,
      name: "salaries.csv",
      content: bytes(1),
    )
  let unknown = #(404, "{\"error\":\"unknown_session\"}")
  assert upload(context, session, "a.csv", bytes(2)) == unknown
  let paths = ["/files", "/files/" <> file.id, "/files/other"]
  list.each(paths, fn(path) {
    assert support.send(context, request(Get, root(session) <> path)) == unknown
  })
  assert support.send(
      context,
      request(Delete, root(session) <> "/files/" <> file.id),
    )
    == unknown
  // The colleague knows the same conversation by its name.
  let own =
    access.require_conversation(context, colleague, name, fn(session_id) {
      file_api.index(context, colleague, session_id, [])
    })
  assert string.contains(simulate.read_body(own), "salaries.csv")
}

pub fn a_repeated_message_has_the_same_files_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let a = attached(context, session, "a.csv", bytes(1))
  assert attached(context, session, "a.csv", bytes(1)) == a
  let b = attached(context, session, "b.csv", bytes(1))
  // A message may be nothing but files. One that is named twice counts once.
  let assert #(202, _) = say(context, session, "r-1", " ", [a, a])
  let assert #(202, again) = say(context, session, "r-1", "", [a])
  assert string.contains(again, "\"replayed\":true")
  use ids <- list.each([[b], [a, b], []])
  let #(status, _) = say(context, session, "r-1", "", ids)
  assert status == 409 || { ids == [] && status == 422 }
}

pub fn a_message_has_a_limited_number_of_files_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let ids =
    list.repeat(Nil, files.message_limit + 1)
    |> list.index_map(fn(_, index) {
      attached(context, session, int.to_string(index), bytes(index))
    })
  assert say(context, session, "r-1", "Read", ids)
    == #(422, "{\"error\":\"too_many_files\"}")
  let assert #(202, _) = say(context, session, "r-1", "Read", list.drop(ids, 1))
  Nil
}

pub fn a_file_that_is_refused_leaves_nothing_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let largest = <<1:size({ files.byte_limit * 8 })>>
  assert upload(context, session, "a", <<largest:bits, 1>>).0 == 413
  let turn = support.claimed(context, session)
  assert give(context, turn, "a", <<largest:bits, 1>>)
    == #(422, "{\"error\":\"file_too_large\"}")
  assert names(context, session) == []
  // The largest file fits both ways.
  let id = attached(context, session, "a", largest)
  let assert #(200, _) = give(context, turn, "a", largest)
  let answer = download(context, session, id)
  assert simulate.read_body_bits(answer) == largest
}

/// A person tries again, and nothing says that the file is there.
pub fn a_bucket_that_is_away_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let id = attached(context, session, "a.csv", bytes(1))
  let turn = support.claimed(context, session)
  let config = support.configuration()
  let away = Context(..context, bucket: config.bucket)
  let try_again = #(503, "{\"error\":\"try_again\"}")
  assert upload(away, session, "b.csv", bytes(2)) == try_again
  assert give(away, turn, "b.csv", bytes(2)) == try_again
  assert read(away, turn, id) == try_again
  assert download(away, session, id).status == 503
  assert names(away, session) == ["a.csv"]
}

/// The operator hears of an object that only an earlier bucket has, and the
/// hourly task fails until it is here.
pub fn a_file_that_the_bucket_lacks_is_told_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let _ = attached(context, session, "a.csv", bytes(1))
  let other = objects.in_memory()
  let assert Error(lacks) = kept_objects.report(context.database, other)
  assert string.starts_with(
    kept_objects.failure_to_string(lacks),
    "The bucket lacks ",
  )
  assert kept_objects.copy(context.database, other) == Error(lacks)
}

/// The names for a copy of the bucket: a database from before the removal still
/// needs the object of the file.
pub fn the_operator_sees_every_object_test() -> Nil {
  use context <- with_hub
  let assert Ok(command) = operator.parse(["objects"])
  let named = fn() {
    let assert Ok(names) = operator.run(context.database, command)
    string.split(names, "\n")
  }
  let before = named()
  let session = support.fresh("s")
  let id = attached(context, session, "a.csv", bytes(1))
  let assert [name] =
    list.filter(named(), fn(name) { !list.contains(before, name) })
  let removal = request(Delete, root(session) <> "/files/" <> id)
  assert support.send(context, removal).0 == 204
  assert list.contains(named(), name)
  assert objects.read(context.bucket, name) == Ok(bytes(1))
  let assert Ok(_) =
    objects.sweep(context.database, context.bucket, older_than_seconds: -60)
  assert !list.contains(named(), name)
}

pub fn only_the_owner_of_a_running_turn_sends_files_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "fail", [
      #("code", json.string("test")),
    ])
  let finished = #(409, "{\"error\":\"turn_finished\"}")
  assert give(context, turn, "a", bytes(1)) == finished
  assert ask(context, turn, "list", []) == finished
  let next = support.claimed(context, support.fresh("s"))
  assert give(context, support.Turn(..turn, token: next.token), "a", bytes(1))
    == #(403, "{\"error\":\"other_turn\"}")
  assert names(context, session) == []
}

pub fn a_wrong_request_of_the_engine_is_refused_test() -> Nil {
  use context <- with_hub
  let turn = support.claimed(context, support.fresh("s"))
  let invalid = #(422, "{\"error\":\"invalid_body\"}")
  assert ask(context, turn, "remove", []) == invalid
  assert ask(context, turn, "read", []) == invalid
  assert ask(context, turn, "send", [
      #("name", json.string("a")),
      #("content", json.string("not base64!")),
    ])
    == invalid
  assert give(context, turn, "a/..", bytes(1))
    == #(422, "{\"error\":\"invalid_name\"}")
}

pub fn a_removed_file_is_gone_for_both_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let id = attached(context, session, "a.csv", bytes(1))
  let turn = support.claimed(context, session)
  let mark = action_log_support.mark(context.database)
  let remove = fn() {
    support.send(context, request(Delete, root(session) <> "/files/" <> id))
  }
  assert remove() == #(204, "")
  assert remove() == unknown_file
  assert read(context, turn, id) == unknown_file
  assert names(context, session) == []
  let logged =
    action_log_support.after(context.database, mark)
    |> action_log_support.named("file.removed")
  let who = audit.Person(people.local_user.id)
  assert action_log_support.who(logged)
    == [#("file.removed", who, None, audit.Done)]
  assert !string.contains(string.inspect(logged), session)
}

pub fn without_a_sandbox_no_file_is_taken_test() -> Nil {
  use context <- with_hub
  let session = support.fresh("s")
  let without = context.Context(..context, sandbox: None)
  assert upload(without, session, "a.csv", bytes(1))
    == #(409, "{\"error\":\"no_sandbox\"}")
  assert names(context, session) == []
}
