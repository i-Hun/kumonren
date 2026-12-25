//// The signature against one that another program made: `curl --aws-sigv4`
//// 8.5.0 with the example key of the AWS documentation.

import gleam/list
import gleam/string
import objects/signature

const key =
  signature.Key(
    region: "us-east-1",
    id: "AKIAIOSFODNN7EXAMPLE",
    secret: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
  )

fn signature_of(
  method: String,
  path: String,
  query: String,
  content: BitArray,
) -> String {
  let headers =
    signature.headers(
      key,
      method:,
      host: "127.0.0.1:3999",
      path:,
      query:,
      content:,
      time: "20261224T222840Z",
    )
  let assert Ok(header) = list.key_find(headers, "authorization")
  let assert Ok(#(before, signature)) = string.split_once(header, "Signature=")
  assert before
    == "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20261224/us-east-1/s3/aws4_request,"
    <> "SignedHeaders=host;x-amz-content-sha256;x-amz-date,"
  signature
}

pub fn a_request_without_content_test() -> Nil {
  assert signature_of("GET", "/kumonren/a-b", "", <<>>)
    == "502ead4b3db62d8c8f6923c16cb12054295cf9a9397d4bebb5d7f7c1518a9a38"
}

pub fn a_request_with_content_test() -> Nil {
  assert signature_of("PUT", "/kumonren/a-b", "", <<"content":utf8>>)
    == "6b58a76d69fcd87e44f1ff9e1fb0710ab8dee0f89857742df3e6ab3b879cbce2"
}
