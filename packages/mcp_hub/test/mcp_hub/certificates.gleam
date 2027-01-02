//// Certificates of two authorities for one test: ours and a stranger's.

import exception
import ffi_certificates.{type Pair}
import gleam/string
import shellout
import simplifile

/// Runs the test with a directory that holds `ca.crt`, the pairs `hub` and
/// `gateway` that it signed, and `gateway-stranger`, signed by another authority.
pub fn with_certificates(test_: fn(String) -> a) -> a {
  let assert Ok(path) =
    shellout.command(run: "mktemp", with: ["-d"], in: ".", opt: [])
  let directory = string.trim(path)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = simplifile.delete(directory)
    Nil
  })
  let ours = ffi_certificates.pairs("localhost")
  let strange = ffi_certificates.pairs("localhost")
  let assert Ok(Nil) = simplifile.write(directory <> "/ca.crt", ours.authority)
  write(directory, "hub", ours.server)
  write(directory, "gateway", ours.client)
  write(directory, "gateway-stranger", strange.client)
  test_(directory)
}

fn write(directory: String, name: String, pair: Pair) -> Nil {
  let path = directory <> "/" <> name
  let assert Ok(Nil) = simplifile.write(path <> ".crt", pair.certificate)
  let assert Ok(Nil) = simplifile.write(path <> ".key", pair.key)
  Nil
}
