//// How a request to S3 proves who sends it: AWS Signature Version 4, only for
//// what we send: three signed headers, and nothing that needs an escape. Pure.
//// <https://docs.aws.amazon.com/AmazonS3/latest/API/sig-v4-header-based-auth.html>

import gleam/crypto
import gleam/list
import gleam/string
import objects/domain

/// A key of S3 and its region.
pub type Key {
  Key(region: String, id: String, secret: String)
}

/// The headers of a request with their signature. `path` holds no characters
/// that an address would have to escape, `query` has its names in order, and
/// `time` is `20270131T235959Z`.
pub fn headers(
  key: Key,
  method method: String,
  host host: String,
  path path: String,
  query query: String,
  content content: BitArray,
  time time: String,
) -> List(#(String, String)) {
  let digest = domain.digest(content)
  let signed = [
    #("host", host),
    #("x-amz-content-sha256", digest),
    #("x-amz-date", time),
  ]
  let names = list.map(signed, fn(header) { header.0 }) |> string.join(";")
  let lines = list.map(signed, fn(header) { header.0 <> ":" <> header.1 })
  let request =
    list.flatten([[method, path, query], lines, ["", names, digest]])
    |> string.join("\n")
  let day = string.slice(time, at_index: 0, length: 8)
  let scope = string.join([day, key.region, "s3", "aws4_request"], "/")
  let text =
    string.join(
      ["AWS4-HMAC-SHA256", time, scope, domain.digest(<<request:utf8>>)],
      "\n",
    )
  let signature =
    list.fold(
      [day, key.region, "s3", "aws4_request", text],
      <<"AWS4":utf8, key.secret:utf8>>,
      fn(secret, part) { crypto.hmac(<<part:utf8>>, crypto.Sha256, secret) },
    )
    |> domain.hex
  let authorization =
    "AWS4-HMAC-SHA256 Credential="
    <> key.id
    <> "/"
    <> scope
    <> ",SignedHeaders="
    <> names
    <> ",Signature="
    <> signature
  [#("authorization", authorization), ..signed]
}
