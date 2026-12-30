//// The client of S3 against a server that answers as it is told. A real one
//// is in the smoke tests of Compose and Kubernetes.

import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http.{Delete, Get, Put}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mist
import objects
import objects/ports

const missing = "<Error><Code>NoSuchKey</Code><Message>words</Message></Error>"

const no_bucket = "<Error><Code>NoSuchBucket</Code></Error>"

/// What the server got: the method, the path with its query, the host and the
/// content.
type Got =
  #(http.Method, String, String, BitArray)

/// Runs a server that gives every request this answer.
fn answering(
  status: Int,
  body: String,
  run: fn(objects.Bucket, Subject(Got)) -> Nil,
) -> Nil {
  let got = process.new_subject()
  let opened = process.new_subject()
  let assert Ok(server) =
    fn(request) {
      let assert Ok(whole) = mist.read_body(request, 1000)
      let assert Ok(host) = request.get_header(whole, "host")
      let path = case whole.query {
        Some(query) -> whole.path <> "?" <> query
        None -> whole.path
      }
      process.send(got, #(whole.method, path, host, whole.body))
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    }
    |> mist.new
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(opened, port) })
    |> mist.start
  let assert Ok(port) = process.receive(opened, 1000)
  run(bucket("http://localhost:" <> int.to_string(port)), got)
  process.send_exit(server.pid)
}

fn bucket(url: String) -> objects.Bucket {
  let assert Ok(settings) =
    objects.settings(
      url:,
      region: "garage",
      bucket: "kumonren",
      access_key: "GK1",
      secret_key: "secret",
    )
  objects.bucket(settings, earlier: None)
}

pub fn an_object_goes_out_whole_under_its_name_test() -> Nil {
  use bucket, got <- answering(200, "")
  let content = <<0, 255, 10, 13>>
  assert bucket.put("a-1", content) == Ok(Nil)
  let assert Ok(#(Put, "/kumonren/a-1", host, sent)) = process.receive(got, 0)
  assert sent == content
  assert string.starts_with(host, "localhost:")
  assert process.receive(got, 0) == Error(Nil)
}

pub fn an_object_comes_back_test() -> Nil {
  use bucket, got <- answering(200, "bytes")
  assert bucket.get("a-1") == Ok(Some(<<"bytes":utf8>>))
  let assert Ok(#(Get, "/kumonren/a-1", _, <<>>)) = process.receive(got, 0)
  Nil
}

pub fn an_object_that_is_not_there_is_no_failure_test() -> Nil {
  use bucket, _ <- answering(404, missing)
  assert bucket.get("a-1") == Ok(None)
  assert bucket.delete("a-1") == Ok(Nil)
}

pub fn a_deleted_object_test() -> Nil {
  use bucket, got <- answering(204, "")
  assert bucket.delete("a-1") == Ok(Nil)
  let assert Ok(#(Delete, "/kumonren/a-1", _, _)) = process.receive(got, 0)
  Nil
}

pub fn a_list_names_the_objects_test() -> Nil {
  use bucket, got <- answering(
    200,
    "<?xml version=\"1.0\"?><ListBucketResult><Name>kumonren</Name><Contents>"
      <> "<Key>a-1</Key><Size>4</Size></Contents><Contents><Size>4</Size>"
      <> "<Key>b-2</Key></Contents></ListBucketResult>",
  )
  assert bucket.list("") == Ok(ports.RootPage(["a-1", "b-2"]))
  let assert Ok(#(Get, "/kumonren?list-type=2&max-keys=1000", _, _)) =
    process.receive(got, 0)
  let assert Ok(_) = bucket.list("b-2")
  let assert Ok(#(
    _,
    "/kumonren?list-type=2&max-keys=1000&start-after=b-2",
    _,
    _,
  )) = process.receive(got, 0)
  Nil
}

pub fn a_check_uses_everything_and_leaves_nothing_test() -> Nil {
  use bucket, got <- answering(200, "check")
  assert objects.check(bucket) == Ok(Nil)
  let assert Ok(#(Put, path, _, _)) = process.receive(got, 0)
  let assert Ok(#(Get, second, _, _)) = process.receive(got, 0)
  let assert Ok(#(Delete, third, _, _)) = process.receive(got, 0)
  let assert Ok(#(Get, "/kumonren?list-type=2&max-keys=1000", _, _)) =
    process.receive(got, 0)
  assert [second, third] == [path, path]
}

/// Or a wrong setting would look like a bucket without objects.
pub fn a_bucket_that_is_not_there_is_a_defect_test() -> Nil {
  use bucket, _ <- answering(404, no_bucket)
  let defect = ports.Defect("S3: status 404 NoSuchBucket")
  assert bucket.get("a-1") == Error(defect)
  assert bucket.delete("a-1") == Error(defect)
  assert bucket.put("a-1", <<1>>) == Error(defect)
}

pub fn a_refusal_keeps_the_words_of_the_server_out_of_the_log_test() -> Nil {
  use bucket, _ <- answering(403, "<Code>AccessDenied</Code> for key GK1")
  assert bucket.put("a-1", <<1>>)
    == Error(ports.Defect("S3: status 403 AccessDenied"))
}

pub fn a_bad_moment_of_the_server_passes_test() -> Nil {
  use status <- list.each([429, 500, 503])
  use bucket, _ <- answering(status, "")
  assert bucket.put("a-1", <<1>>) == Error(ports.Unavailable)
  assert bucket.get("a-1") == Error(ports.Unavailable)
}

pub fn a_server_that_is_away_test() -> Nil {
  // Nothing listens on this port.
  assert bucket("http://127.0.0.1:1").get("a-1") == Error(ports.Unavailable)
}

pub fn settings_that_no_server_could_have_are_refused_test() -> Nil {
  let read = fn(url, region, bucket, access_key, secret_key) {
    case objects.settings(url:, region:, bucket:, access_key:, secret_key:) {
      Ok(_) -> "ok"
      Error(invalid) -> string.inspect(invalid)
    }
  }
  assert read("https://s3.test", "eu-1", "b", "K", "/+=") == "ok"
  assert read("http://garage:3900", "garage", "b.c", "K", "s") == "ok"
  list.each(
    [
      "", "s3.test", "ftp://s3.test", "https://s3.test/", "https://s3.test/b",
      "https://s3.test?a", "https://u:p@s3.test", "https://",
    ],
    fn(url) {
      assert read(url, "r", "b", "K", "s") == "InvalidUrl"
    },
  )
  assert read("https://s3.test", "", "b", "K", "s") == "InvalidRegion"
  assert read("https://s3.test", "r", "a/b", "K", "s") == "InvalidBucket"
  assert read("https://s3.test", "r", "b", "K 1", "s") == "InvalidAccessKey"
  assert read("https://s3.test", "r", "b", "K", "") == "InvalidSecretKey"
}
