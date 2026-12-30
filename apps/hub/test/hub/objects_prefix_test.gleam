import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process
import gleam/http.{Delete, Get, Put}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company
import hub/objects_setting
import hub/support
import mist
import objects
import pog

const prefix = "KUMONREN_S3_PREFIX"

const old_prefix = "KUMONREN_S3_OLD_PREFIX"

const old_url = "KUMONREN_S3_OLD_URL"

const default_old_url = "KUMONREN_S3_DEFAULT_OLD_URL"

fn settings(
  values: List(#(String, String)),
) -> Result(objects.Bucket, company.Problem) {
  list.append(support.settings(), values)
  |> dict.from_list
  |> support.reader
  |> objects_setting.read
}

fn serve(
  answer: fn(http.Method, String) -> #(Int, String),
  run: fn(String) -> Nil,
) -> Nil {
  let opened = process.new_subject()
  let assert Ok(server) =
    fn(request: Request(mist.Connection)) {
      let target = case request.query {
        Some(query) -> request.path <> "?" <> query
        None -> request.path
      }
      let #(status, body) = answer(request.method, target)
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    }
    |> mist.new
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(opened, port) })
    |> mist.start
  let assert Ok(port) = process.receive(opened, 1000)
  run("http://localhost:" <> int.to_string(port))
  process.send_exit(server.pid)
}

pub fn invalid_prefixes_name_the_setting_test() -> Nil {
  use key <- list.each([prefix, old_prefix])
  use value <- list.each([
    "/prod", "prod/", "team//prod", ".", "team/..", "./prod", "a b", " a",
    "a%2Fb", "a?b", "a#b", "a+b", "a\\b", "a\nb", "é", "K",
  ])
  assert settings([#(key, value)]) == Error(company.Invalid(key))
}

pub fn an_explicit_empty_prefix_uses_the_root_test() -> Nil {
  use url <- serve(fn(method, target) {
    case method, target {
      Get, "/kumonren/root" -> #(200, "root")
      _, _ -> #(403, "")
    }
  })
  let assert Ok(bucket) = settings([#("KUMONREN_S3_URL", url), #(prefix, "")])
  assert bucket.get("root") == Ok(Some(<<"root":utf8>>))
}

pub fn startup_and_object_requests_stay_below_the_prefix_test() -> Nil {
  let seen = process.new_subject()
  use url <- serve(fn(method, target) {
    process.send(seen, #(method, target))
    case method, target {
      Get,
        "/kumonren?delimiter=%2F&encoding-type=url&list-type=2&max-keys=1000&prefix=Team~.a%2Fprod_1%2F"
      -> #(
        200,
        "<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>",
      )
      _, "/kumonren/Team~.a/prod_1/" <> _ -> #(200, "bytes")
      _, _ -> #(403, "")
    }
  })
  let assert Ok(bucket) =
    settings([#("KUMONREN_S3_URL", url), #(prefix, "Team~.a/prod_1")])
  assert objects.check(bucket) == Ok(Nil)
  let check = "/kumonren/Team~.a/prod_1/kumonren-check"
  assert process.receive(seen, 0) == Ok(#(Put, check))
  assert process.receive(seen, 0) == Ok(#(Get, check))
  assert process.receive(seen, 0) == Ok(#(Delete, check))
  let assert Ok(#(Get, _)) = process.receive(seen, 0)
  assert bucket.put("owned", <<1>>) == Ok(Nil)
  assert bucket.get("owned") == Ok(Some(<<"bytes":utf8>>))
  assert bucket.delete("owned") == Ok(Nil)
  let object = "/kumonren/Team~.a/prod_1/owned"
  assert process.receive(seen, 0) == Ok(#(Put, object))
  assert process.receive(seen, 0) == Ok(#(Get, object))
  assert process.receive(seen, 0) == Ok(#(Delete, object))
  let assert Error(_) = bucket.get("../outside")
  let assert Error(_) = bucket.put("%2e%2e", <<1>>)
  let assert Error(_) = bucket.delete("..")
  assert process.receive(seen, 0) == Error(Nil)
}

pub fn listing_excludes_foreign_keys_even_if_the_server_returns_them_test() -> Nil {
  let suffix = "-" <> string.repeat("b", 32)
  let name = string.repeat("a", 64) <> suffix
  let nested = string.repeat("b", 64) <> suffix
  let same_start = string.repeat("c", 64) <> suffix
  let adjacent = string.repeat("d", 64) <> suffix
  let root = string.repeat("e", 64) <> suffix
  let result =
    list.map(
      [
        "team/prod/" <> name,
        "team/prod/deeper/" <> nested,
        "team/prod-old/" <> same_start,
        "team/other/" <> adjacent,
        "team/prod/foreign",
        root,
      ],
      fn(key) { "<Contents><Key>" <> key <> "</Key></Contents>" },
    )
    |> string.concat
  use url <- serve(fn(_, _) {
    #(
      200,
      "<ListBucketResult><IsTruncated>false</IsTruncated>"
        <> result
        <> "</ListBucketResult>",
    )
  })
  let assert Ok(bucket) =
    settings([#("KUMONREN_S3_URL", url), #(prefix, "team/prod")])
  let foreign = [nested, same_start, adjacent, root, "foreign"]
  assert objects.missing(bucket, [name, ..foreign]) == Ok(foreign)
}

pub fn a_physical_page_without_our_names_still_has_an_opaque_cursor_test() -> Nil {
  let query =
    "delimiter=%2F&encoding-type=url&list-type=2&max-keys=1000&prefix=team%2Fprod%2F"
  let first = "/kumonren?" <> query
  let second =
    "/kumonren?continuation-token=%5B%2B%2F%3D%26%3C%27%22%3E%20%21%24%28%29%2A%252F&"
    <> query
  let name = string.repeat("a", 64) <> "-" <> string.repeat("b", 32)
  use url <- serve(fn(_, target) {
    case target {
      _ if target == first -> #(
        200,
        "<ListBucketResult><IsTruncated>true</IsTruncated>"
          <> "<CommonPrefixes><Prefix>team%2Fprod%2Fdeeper%2F</Prefix></CommonPrefixes>"
          <> "<NextContinuationToken>[+/=&amp;&lt;&apos;&quot;&gt;&#32;!$()*%2F</NextContinuationToken></ListBucketResult>",
      )
      _ if target == second -> #(
        200,
        "<ListBucketResult><IsTruncated>false</IsTruncated>"
          <> "<Contents><Key>team%2Fprod%2F"
          <> name
          <> "</Key></Contents></ListBucketResult>",
      )
      _ -> #(403, "")
    }
  })
  let assert Ok(bucket) =
    settings([#("KUMONREN_S3_URL", url), #(prefix, "team/prod")])
  assert objects.missing(bucket, [name]) == Ok([])
}

pub fn copy_walks_past_full_pages_of_only_foreign_objects_test() -> Nil {
  let new =
    "delimiter=%2F&encoding-type=url&list-type=2&max-keys=1000&prefix=team%2Fnew%2F"
  let old =
    "delimiter=%2F&encoding-type=url&list-type=2&max-keys=1000&prefix=team%2Fold%2F"
  let seen = process.new_subject()
  let nested =
    list.repeat(Nil, 1000)
    |> list.index_map(fn(_, i) {
      "<CommonPrefixes><Prefix>team/old/nested-"
      <> int.to_string(i)
      <> "/</Prefix></CommonPrefixes>"
    })
    |> string.concat
  let foreign =
    list.repeat(Nil, 1000)
    |> list.index_map(fn(_, i) {
      "<Contents><Key>team/old/foreign-"
      <> int.to_string(i)
      <> "</Key></Contents>"
    })
    |> string.concat
  let terminal =
    "<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>"
  use url <- serve(fn(_, target) {
    process.send(seen, target)
    let query = string.drop_start(target, 10)
    case query {
      _ if query == new -> #(200, terminal)
      _ if query == old -> #(200, more(nested, "[one="))
      "continuation-token=%5Bone%3D&" <> rest if rest == old -> #(
        200,
        more(foreign, "]two="),
      )
      "continuation-token=%5Dtwo%3D&" <> rest if rest == old -> #(200, terminal)
      _ -> #(403, "")
    }
  })
  let assert Ok(bucket) =
    settings([
      #("KUMONREN_S3_URL", url),
      #(prefix, "team/new"),
      #(old_prefix, "team/old"),
    ])
  // No valid name means no database access; a premature end would skip requests.
  let database = pog.named_connection(process.new_name("unused"))
  assert objects.copy_rest(database, bucket) == Ok(0)
  assert process.receive(seen, 0) == Ok("/kumonren?" <> new)
  assert process.receive(seen, 0) == Ok("/kumonren?" <> old)
  assert process.receive(seen, 0)
    == Ok("/kumonren?continuation-token=%5Bone%3D&" <> old)
  assert process.receive(seen, 0)
    == Ok("/kumonren?continuation-token=%5Dtwo%3D&" <> old)
  assert process.receive(seen, 0) == Error(Nil)
}

fn more(contents: String, token: String) -> String {
  "<ListBucketResult><IsTruncated>true</IsTruncated>"
  <> contents
  <> "<NextContinuationToken>"
  <> token
  <> "</NextContinuationToken></ListBucketResult>"
}

pub fn a_same_bucket_migration_reads_from_its_old_location_only_when_missing_test() -> Nil {
  let seen = process.new_subject()
  use url <- serve(fn(_, target) {
    process.send(seen, target)
    case target {
      "/kumonren/team/new/copied" -> #(200, "new")
      "/kumonren/team/new/pending" | "/kumonren/pending" -> #(
        404,
        "<Error><Code>NoSuchKey</Code></Error>",
      )
      "/kumonren/pending-root" -> #(200, "root")
      "/kumonren/team/new/pending-root" -> #(
        404,
        "<Error><Code>NoSuchKey</Code></Error>",
      )
      "/kumonren/team/old/pending" -> #(200, "old")
      _ -> #(403, "")
    }
  })
  let current = "KUMONREN_S3_URL"
  let assert Ok(bucket) =
    settings([#(current, url), #(prefix, "team/new"), #(old_prefix, "team/old")])
  assert bucket.get("pending") == Ok(Some(<<"old":utf8>>))
  assert process.receive(seen, 0) == Ok("/kumonren/team/new/pending")
  assert process.receive(seen, 0) == Ok("/kumonren/team/old/pending")
  assert bucket.get("copied") == Ok(Some(<<"new":utf8>>))
  assert process.receive(seen, 0) == Ok("/kumonren/team/new/copied")
  assert process.receive(seen, 0) == Error(Nil)
  let assert Ok(from_root) =
    settings([#(current, url), #(prefix, "team/new"), #(old_prefix, "")])
  assert from_root.get("pending-root") == Ok(Some(<<"root":utf8>>))
  let assert Ok(to_root) =
    settings([#(current, url), #(old_prefix, "team/old")])
  assert to_root.get("pending") == Ok(Some(<<"old":utf8>>))
}

pub fn an_explicit_old_connection_reads_from_its_bucket_and_prefix_test() -> Nil {
  use url <- serve(fn(_, target) {
    case target {
      "/kumonren/team/new/pending" -> #(
        404,
        "<Error><Code>NoSuchKey</Code></Error>",
      )
      "/old-bucket/archive/pending" -> #(200, "from archive")
      _ -> #(403, "")
    }
  })
  let assert Ok(bucket) =
    settings([
      #("KUMONREN_S3_URL", url),
      #(prefix, "team/new"),
      #(old_url, url),
      #(old_prefix, "archive"),
      #("KUMONREN_S3_OLD_REGION", "garage"),
      #("KUMONREN_S3_OLD_BUCKET", "old-bucket"),
      #("KUMONREN_S3_OLD_ACCESS_KEY", "old-key"),
      #("KUMONREN_S3_OLD_SECRET_KEY", "old-secret"),
    ])
  assert bucket.get("pending") == Ok(Some(<<"from archive":utf8>>))
}

pub fn compose_legacy_fallback_never_opens_root_for_a_scoped_installation_test() -> Nil {
  let values = [
    #(default_old_url, "http://garage:3900"),
    #("KUMONREN_S3_OLD_REGION", "garage"),
    #("KUMONREN_S3_OLD_BUCKET", "kumonren"),
    #("KUMONREN_S3_OLD_ACCESS_KEY", "key"),
    #("KUMONREN_S3_OLD_SECRET_KEY", "secret"),
  ]
  let assert Ok(root) = settings(values)
  assert root.earlier != None
  let assert Ok(disabled) = settings([#(old_url, ""), ..values])
  assert disabled.earlier == None
  let assert Ok(scoped) = settings([#(prefix, "team/new"), ..values])
  assert scoped.earlier == None
  let assert Ok(same_scope) =
    settings([#(prefix, "team/new"), #(old_prefix, "team/new"), ..values])
  assert same_scope.earlier == None
}
