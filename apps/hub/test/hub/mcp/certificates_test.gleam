//// The certificates of the hub and the MCP gateway, read by OpenSSL.

import gleam/int
import gleam/result
import hub/mcp/certificates
import shellout
import simplifile

pub fn the_gateway_cannot_pose_as_the_hub_test() -> Nil {
  use own <- written()
  assert verified(own, by: own, file: "server", name: "hub")
  assert !verified(own, by: own, file: "server", name: "other")
  assert !verified(own, by: own, file: "client", name: "hub")
  let assert Ok(_) =
    openssl(["verify", "-CAfile", "ca.crt", "client/tls.crt"], own)
  assert public_key("server", own) != public_key("client", own)
}

pub fn the_certificates_of_another_start_are_refused_test() -> Nil {
  use own <- written()
  use other <- written()
  assert !verified(own, by: other, file: "server", name: "hub")
}

/// The key beside the certificate is the one that it names.
fn public_key(file: String, directory: String) -> String {
  let assert Ok(of_certificate) =
    openssl(["x509", "-in", file <> "/tls.crt", "-noout", "-pubkey"], directory)
  let assert Ok(of_key) =
    openssl(["pkey", "-in", file <> "/tls.key", "-pubout"], directory)
  assert of_certificate == of_key
  of_key
}

fn verified(
  directory: String,
  by authority: String,
  file file: String,
  name name: String,
) -> Bool {
  openssl(
    [
      "verify",
      "-x509_strict",
      "-CAfile",
      authority <> "/ca.crt",
      "-purpose",
      "sslserver",
      "-verify_hostname",
      name,
      file <> "/tls.crt",
    ],
    directory,
  )
  |> result.is_ok
}

fn openssl(
  arguments: List(String),
  in directory: String,
) -> Result(String, #(Int, String)) {
  shellout.command(run: "openssl", with: arguments, in: directory, opt: [])
}

fn written(then: fn(String) -> Nil) -> Nil {
  let directory =
    "/tmp/kumonren-certificates-" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(Nil) = certificates.write(host: "hub", directory:)
  then(directory)
  let assert Ok(Nil) = simplifile.delete(directory)
  Nil
}
