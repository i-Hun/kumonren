//// The bucket as an S3 server gives it, Garage or any other. The name of the
//// bucket goes into the path, which every server understands. A request is sent
//// once; whoever asked may ask again.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import gleam/uri
import objects/domain
import objects/listing
import objects/ports.{type Bucket, type Failure, type Page, Bucket}
import objects/s3_listing
import objects/signature

/// Enough for the largest object over a slow line.
const timeout_ms = 30_000

/// The start of the hub waits for these answers.
const check_timeout_ms = 3000

/// Checked settings of one bucket.
pub opaque type Settings {
  Settings(
    url: String,
    host: String,
    bucket: String,
    directory: String,
    key: signature.Key,
    timeout_ms: Int,
  )
}

/// Always one name, so a crash leaves one small object at most.
const check_name = "kumonren-check"

/// Hubs that start together use the same object, and one may delete it before
/// another has read it.
const check_attempts = 5

/// The field that no server could take.
pub type Invalid {
  InvalidUrl
  InvalidRegion
  InvalidBucket
  InvalidAccessKey
  InvalidSecretKey
  InvalidPrefix
}

/// Gives the first setting that no server could take.
pub fn settings(
  url url: String,
  region region: String,
  bucket bucket: String,
  access_key access_key: String,
  secret_key secret_key: String,
) -> Result(Settings, Invalid) {
  use host <- result.try(host(url))
  use <- bool.guard(!is_word(region), Error(InvalidRegion))
  use <- bool.guard(!is_word(bucket), Error(InvalidBucket))
  use <- bool.guard(!is_word(access_key), Error(InvalidAccessKey))
  use <- bool.guard(string.is_empty(secret_key), Error(InvalidSecretKey))
  let key = signature.Key(region:, id: access_key, secret: secret_key)
  Ok(Settings(url:, host:, bucket:, directory: "", key:, timeout_ms:))
}

pub fn with_prefix(
  settings: Settings,
  prefix: String,
) -> Result(Settings, Invalid) {
  case prefix {
    "" -> Ok(Settings(..settings, directory: ""))
    _ -> {
      use <- bool.guard(
        !list.all(string.split(prefix, "/"), is_segment),
        Error(InvalidPrefix),
      )
      Ok(Settings(..settings, directory: prefix <> "/"))
    }
  }
}

fn is_segment(segment: String) -> Bool {
  segment != ""
  && segment != "."
  && segment != ".."
  && list.all(string.to_graphemes(segment), string.contains(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~",
    _,
  ))
}

/// The host as the client writes it into the header: with a port only when it
/// is not the usual one.
fn host(url: String) -> Result(String, Invalid) {
  case uri.parse(url) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      userinfo: None,
      host: Some(host),
      port:,
      path: "",
      query: None,
      fragment: None,
    ))
      if host != ""
    ->
      case scheme, port {
        "https", None | "https", Some(443) | "http", None | "http", Some(80) ->
          Ok(host)
        "https", Some(port) | "http", Some(port) ->
          Ok(host <> ":" <> int.to_string(port))
        _, _ -> Error(InvalidUrl)
      }
    _ -> Error(InvalidUrl)
  }
}

/// Letters that need no escape in a path or in a header.
fn is_word(text: String) -> Bool {
  text != ""
  && {
    use letter <- list.all(string.to_graphemes(string.lowercase(text)))
    string.contains("abcdefghijklmnopqrstuvwxyz0123456789-._", letter)
  }
}

/// Whether both name the same location, whatever the credentials are.
pub fn is_same(one: Settings, other: Settings) -> Bool {
  one.url == other.url
  && one.bucket == other.bucket
  && one.directory == other.directory
}

/// The bucket behind these settings.
pub fn bucket(settings: Settings) -> Bucket {
  Bucket(
    put: fn(name, content) { put(settings, name, content) },
    get: fn(name) { get(settings, name) },
    delete: fn(name) { delete(settings, name) },
    list: fn(after) { list(settings, after) },
    check: fn() {
      check(Settings(..settings, timeout_ms: check_timeout_ms), check_attempts)
    },
    earlier: None,
  )
}

fn check(settings: Settings, attempts: Int) -> Result(Nil, Failure) {
  use _ <- result.try(put(settings, check_name, <<"check":utf8>>))
  use probe <- result.try(get(settings, check_name))
  case probe {
    None if attempts > 1 -> {
      process.sleep(50 + int.random(200))
      check(settings, attempts - 1)
    }
    None -> Error(ports.Defect("S3: the startup probe is missing"))
    Some(_) -> {
      use _ <- result.try(delete(settings, check_name))
      list(settings, "") |> result.replace(Nil)
    }
  }
}

fn put(
  settings: Settings,
  name: String,
  content: BitArray,
) -> Result(Nil, Failure) {
  use path <- result.try(object_path(settings, name))
  let method = ffi.HttpPut("application/octet-stream", content)
  case send(settings, "PUT", method, path, "", content) {
    Ok(#(200, _, _)) -> Ok(Nil)
    reply -> Error(failure(reply))
  }
}

fn get(settings: Settings, name: String) -> Result(Option(BitArray), Failure) {
  use path <- result.try(object_path(settings, name))
  let reply = send(settings, "GET", ffi.HttpGet, path, "", <<>>)
  case reply {
    Ok(#(200, _, content)) -> Ok(Some(content))
    Ok(#(403, _, body)) if settings.directory != "" -> {
      let reason = code(body)
      let absent = case reason == "AccessDenied" && domain.is_name(name) {
        // A prefix-restricted key may get AccessDenied for an absent object.
        True -> listing.contains(list(settings, _), name) == Ok(False)
        False -> False
      }
      case absent {
        True -> Ok(None)
        False -> Error(refusal(403, reason))
      }
    }
    _ -> absent(reply, None)
  }
}

fn delete(settings: Settings, name: String) -> Result(Nil, Failure) {
  use path <- result.try(object_path(settings, name))
  let reply = send(settings, "DELETE", ffi.HttpDelete, path, "", <<>>)
  case reply {
    Ok(#(200, _, _)) | Ok(#(204, _, _)) -> Ok(Nil)
    _ -> absent(reply, Nil)
  }
}

fn object_path(settings: Settings, name: String) -> Result(String, Failure) {
  use <- bool.guard(
    settings.directory != "" && !is_segment(name),
    Error(ports.Defect("S3: invalid object name")),
  )
  Ok("/" <> settings.directory <> name)
}

fn list(settings: Settings, after: String) -> Result(Page, Failure) {
  // Query names are in canonical order before signing and transmission.
  let query = s3_listing.query(settings.directory, after)
  let reply = send(settings, "GET", ffi.HttpGet, "", query, <<>>)
  case reply {
    Ok(#(200, _, body)) ->
      case bit_array.to_string(body) {
        Ok(text) -> s3_listing.page(settings.directory, after, text)
        Error(Nil) -> Error(ports.Defect("S3: a list that is no text"))
      }
    _ -> Error(failure(reply))
  }
}

type Reply =
  Result(ffi.HttpReply, ffi.HttpFailure)

fn send(
  settings: Settings,
  method: String,
  request: ffi.HttpMethod,
  object: String,
  query: String,
  content: BitArray,
) -> Reply {
  let path = "/" <> settings.bucket <> object
  let headers =
    signature.headers(
      settings.key,
      method:,
      host: settings.host,
      path:,
      query:,
      content:,
      time: now(),
    )
  ffi.http_request(
    method: request,
    url: settings.url
      <> path
      <> case query {
      "" -> ""
      _ -> "?" <> query
    },
    headers: [#("connection", "close"), ..headers],
    timeout_ms: settings.timeout_ms,
  )
}

/// As `20270131T235959Z`.
fn now() -> String {
  timestamp.system_time()
  |> timestamp.to_rfc3339(calendar.utc_offset)
  |> string.slice(at_index: 0, length: 19)
  |> string.replace("-", "")
  |> string.replace(":", "")
  <> "Z"
}

/// `value` if the server says that the object is not there. A bucket that is not
/// there has the same status and is a wrong setting.
fn absent(reply: Reply, value: value) -> Result(value, Failure) {
  case reply {
    Ok(#(404, _, body)) ->
      case code(body) {
        "NoSuchKey" -> Ok(value)
        _ -> Error(failure(reply))
      }
    _ -> Error(failure(reply))
  }
}

fn failure(reply: Reply) -> Failure {
  case reply {
    // Too many requests, or the server has a bad moment.
    Ok(#(status, _, _)) if status >= 500 || status == 429 -> ports.Unavailable
    Ok(#(status, _, body)) -> refusal(status, code(body))
    Error(ffi.HttpTls) -> ports.Defect("S3: TLS was refused")
    Error(ffi.HttpTimeout)
    | Error(ffi.HttpUnreachable)
    | Error(ffi.HttpBroken) -> ports.Unavailable
  }
}

fn refusal(status: Int, code: String) -> Failure {
  ports.Defect("S3: status " <> int.to_string(status) <> " " <> code)
}

/// The code of an error, such as `NoSuchKey`. The rest of the body may hold
/// parts of the request, so it stays out of the log.
fn code(body: BitArray) -> String {
  let found = {
    use text <- result.try(bit_array.to_string(body))
    use #(_, rest) <- result.try(string.split_once(text, "<Code>"))
    use #(code, _) <- result.map(string.split_once(rest, "</Code>"))
    code
  }
  case found {
    Ok(code) -> string.slice(code, at_index: 0, length: 60)
    Error(Nil) -> "without a code"
  }
}
