//// The client of S3 against a server that answers as it is told. A real one
//// is in the smoke tests of Compose and Kubernetes.

import gleam/erlang/process.{type Subject}
import gleam/http.{Delete, Get, Put}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import objects
import objects/ports
import objects/s3_fixture.{type Got}

const missing = "<Error><Code>NoSuchKey</Code><Message>words</Message></Error>"

const no_bucket = "<Error><Code>NoSuchBucket</Code></Error>"

const denied = "<Error><Code>AccessDenied</Code></Error>"

const root_query = "encoding-type=url&list-type=2&max-keys=1000"

const current_query =
  "delimiter=%2F&encoding-type=url&list-type=2&max-keys=1000&prefix=current%2F"

const old_query =
  "delimiter=%2F&encoding-type=url&list-type=2&max-keys=1000&prefix=old%2F"

/// Runs a server that gives every request this answer.
fn answering(
  status: Int,
  body: String,
  run: fn(objects.Bucket, Subject(Got)) -> Nil,
) -> Nil {
  use url, got <- s3_fixture.serving(fn(_, _) { #(status, body) })
  run(bucket(url), got)
}

fn bucket(url: String) -> objects.Bucket {
  objects.bucket(connection(url), earlier: None)
}

fn connection(url: String) -> objects.Settings {
  let assert Ok(settings) =
    objects.settings(
      url:,
      region: "garage",
      bucket: "kumonren",
      access_key: "GK1",
      secret_key: "secret",
    )
  settings
}

fn migration(url: String) -> objects.Bucket {
  let settings = connection(url)
  let assert Ok(current) = objects.with_prefix(settings, "current")
  let assert Ok(old) = objects.with_prefix(settings, "old")
  objects.bucket(current, earlier: Some(old))
}

fn managed() -> String {
  string.repeat("a", 64) <> "-" <> string.repeat("b", 32)
}

fn record(key: String) -> String {
  "<Contents><Key>" <> key <> "</Key></Contents>"
}

fn page(records: String, next: String) -> String {
  let marker = case next {
    "" -> "<IsTruncated>false</IsTruncated>"
    _ ->
      "<IsTruncated>true</IsTruncated><NextContinuationToken>"
      <> next
      <> "</NextContinuationToken>"
  }
  "<ListBucketResult xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\">"
  <> marker
  <> records
  <> "</ListBucketResult>"
}

fn expect_requests(got: Subject(Got), targets: List(String)) -> Nil {
  list.each(targets, fn(target) {
    let assert Ok(#(Get, received, _, _)) = process.receive(got, 0)
    assert received == target
  })
  assert process.receive(got, 0) == Error(Nil)
}

pub fn checked_scope_absence_lets_a_read_fall_back_test() -> Nil {
  let path = "/kumonren/current/" <> managed()
  let old = "/kumonren/old/" <> managed()
  let first = "/kumonren?" <> current_query
  let last = "/kumonren?continuation-token=page%2B%26%3D%252F&" <> current_query
  use url, got <- s3_fixture.serving(fn(_, target) {
    case target {
      _ if target == path -> #(403, denied)
      _ if target == first -> #(
        200,
        page(
          "<Prefix>current/</Prefix>"
            <> "<CommonPrefixes><Prefix>current%2Felse%2F</Prefix></CommonPrefixes>",
          "page+&amp;=%2F",
        ),
      )
      _ if target == last -> #(
        200,
        page(
          "<EncodingType>url</EncodingType><Prefix>current%2F</Prefix>"
            <> "<ContinuationToken>page+&amp;=%2F</ContinuationToken>"
            <> record("current%2Fdeep%2F" <> managed())
            <> record("current-old%2F" <> managed()),
          "",
        ),
      )
      _ if target == old -> #(200, "old bytes")
      _ -> #(500, "")
    }
  })
  assert migration(url).get(managed()) == Ok(Some(<<"old bytes":utf8>>))
  expect_requests(got, [path, first, last, old])
}

pub fn a_denied_managed_key_that_is_listed_does_not_fall_back_test() -> Nil {
  let current = "/kumonren/current/" <> managed()
  let old = "/kumonren/old/" <> managed()
  let first = "/kumonren?" <> current_query
  let last = "/kumonren?continuation-token=more&" <> current_query
  use url, got <- s3_fixture.serving(fn(_, target) {
    case target {
      _ if target == current -> #(403, denied)
      _ if target == first -> #(200, page("", "more"))
      _ if target == last -> #(200, page(record("current%2F" <> managed()), ""))
      _ if target == old -> #(200, "old bytes")
      _ -> #(500, "")
    }
  })
  assert migration(url).get(managed())
    == Error(ports.Defect("S3: status 403 AccessDenied"))
  expect_requests(got, [current, first, last])
}

pub fn a_wrong_prefix_cannot_authorize_fallback_test() -> Nil {
  use reply <- list.each([
    "<EncodingType>url</EncodingType><Prefix>other%2F</Prefix>",
    "<Prefix>current%2F</Prefix>",
    "<Prefix>current/</Prefix><Prefix>current/</Prefix>",
  ])
  refused_after_listing(Some(page(reply, "")), #(500, ""))
}

pub fn a_wrong_second_page_token_cannot_authorize_fallback_test() -> Nil {
  use reply <- list.each([
    "<ContinuationToken>other</ContinuationToken>",
    "<ContinuationToken/>",
    "<ContinuationToken>again</ContinuationToken><ContinuationToken>again</ContinuationToken>",
  ])
  refused_after_listing(None, #(200, page(reply, "")))
}

pub fn a_failed_incomplete_malformed_or_stalled_list_keeps_the_read_error_test() -> Nil {
  use outcome <- list.each([
    #(403, denied),
    #(503, ""),
    #(
      200,
      "<ListBucketResult><IsTruncated>true</IsTruncated></ListBucketResult>",
    ),
    #(200, page("<Contents><Key>current%2Fbad", "")),
    #(200, page(record("current%2F%GG"), "")),
    #(200, page("<KeyCount>1</KeyCount>", "")),
    #(200, page("", "again")),
  ])
  refused_after_listing(None, outcome)
}

fn refused_after_listing(
  first_page: Option(String),
  outcome: #(Int, String),
) -> Nil {
  let current = "/kumonren/current/" <> managed()
  let first = "/kumonren?" <> current_query
  let last = "/kumonren?continuation-token=again&" <> current_query
  let old = "/kumonren/old/" <> managed()
  use url, got <- s3_fixture.serving(fn(_, target) {
    case target {
      _ if target == current -> #(403, denied)
      _ if target == first -> #(
        200,
        option.unwrap(first_page, page("", "again")),
      )
      _ if target == last -> outcome
      _ if target == old -> #(200, "old bytes")
      _ -> #(500, "")
    }
  })
  assert migration(url).get(managed())
    == Error(ports.Defect("S3: status 403 AccessDenied"))
  case first_page {
    Some(_) -> expect_requests(got, [current, first])
    None -> expect_requests(got, [current, first, last])
  }
}

pub fn the_old_port_distinguishes_absence_from_an_alias_and_a_denied_read_test() -> Nil {
  use status <- list.each([200, 403, 404])
  let probe = "/kumonren/old/" <> managed()
  let listing = "/kumonren?" <> old_query
  let old_record = record("old%2F" <> managed())
  use url, got <- s3_fixture.serving(fn(_, target) {
    case target, status {
      _, 200 if target == probe -> #(200, "probe bytes")
      _, _ if target == probe -> #(403, denied)
      _, 403 if target == listing -> #(200, page(old_record, ""))
      _, _ if target == listing -> #(200, page("", ""))
      _, _ -> #(500, "")
    }
  })
  let assert Some(old) = migration(url).earlier
  let expected = case status {
    200 -> Ok(Some(<<"probe bytes":utf8>>))
    403 -> Error(ports.Defect("S3: status 403 AccessDenied"))
    _ -> Ok(None)
  }
  assert old.get(managed()) == expected
  let assert Ok(#(Get, read, _, _)) = process.receive(got, 0)
  assert read == probe
  case status {
    200 -> Nil
    _ -> {
      let assert Ok(#(Get, read, _, _)) = process.receive(got, 0)
      assert read == listing
    }
  }
  assert process.receive(got, 0) == Error(Nil)
}

pub fn startup_needs_a_readable_probe_and_does_not_list_to_check_it_test() -> Nil {
  use #(failure, looks) <- list.each([
    #(#(403, denied), 1),
    #(#(404, missing), 5),
  ])
  use url, got <- s3_fixture.serving(fn(method, _) {
    case method {
      Put | Delete -> #(200, "")
      _ -> failure
    }
  })
  let assert Error(_) = objects.check(migration(url))
  let expected = "/kumonren/current/kumonren-check"
  list.each(list.repeat(Nil, looks), fn(_) {
    let assert Ok(#(Put, path, _, _)) = process.receive(got, 0)
    assert path == expected
    let assert Ok(#(Get, path, _, _)) = process.receive(got, 0)
    assert path == expected
  })
  assert process.receive(got, 0) == Error(Nil)
}

/// Its probe may be gone because another hub has just checked the bucket too.
pub fn two_hubs_may_check_the_bucket_at_once_test() -> Nil {
  let taken = process.new_name("objects_probe_taken")
  use url, _ <- s3_fixture.serving(fn(method, path) {
    case method, path {
      Get, "/kumonren/kumonren-check" ->
        case
          process.register(
            process.spawn_unlinked(fn() { process.sleep(5000) }),
            taken,
          )
        {
          Ok(Nil) -> #(404, missing)
          Error(Nil) -> #(200, "check")
        }
      _, _ -> #(200, page("", ""))
    }
  })
  assert objects.check(bucket(url)) == Ok(Nil)
}

pub fn root_listing_walks_past_a_full_foreign_page_using_the_server_token_test() -> Nil {
  let first = "/kumonren?" <> root_query
  let last = "/kumonren?continuation-token=root%2F%26%3D&" <> root_query
  let foreign =
    list.repeat(Nil, 1000)
    |> list.index_map(fn(_, i) { record("000-foreign-" <> int.to_string(i)) })
    |> string.concat
  use url, got <- s3_fixture.serving(fn(_, target) {
    case target {
      _ if target == first -> #(200, page("<Prefix/>" <> foreign, "root/&amp;="))
      _ if target == last -> #(
        200,
        page(
          "<CommonPrefixes><Prefix>"
            <> managed()
            <> "</Prefix></CommonPrefixes>"
            <> record("000-dir%2F" <> managed())
            <> record(managed()),
          "",
        ),
      )
      _ -> #(500, "")
    }
  })
  assert objects.missing(bucket(url), [managed()]) == Ok([])
  expect_requests(got, [first, last])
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
  use bucket, _ <- answering(
    200,
    "<?xml version=\"1.0\"?>"
      <> page(record("foreign") <> record(managed()), "next"),
  )
  assert bucket.list("") == Ok(ports.Page([managed()], Some("next")))
}

pub fn a_check_uses_everything_and_leaves_nothing_test() -> Nil {
  use url, got <- s3_fixture.serving(fn(_, path) {
    case path {
      "/kumonren/kumonren-check" -> #(200, "check")
      _ -> #(200, page("", ""))
    }
  })
  assert objects.check(bucket(url)) == Ok(Nil)
  let assert Ok(#(Put, path, _, _)) = process.receive(got, 0)
  let assert Ok(#(Get, second, _, _)) = process.receive(got, 0)
  let assert Ok(#(Delete, third, _, _)) = process.receive(got, 0)
  let assert Ok(#(Get, target, _, _)) = process.receive(got, 0)
  assert target == "/kumonren?" <> root_query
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
