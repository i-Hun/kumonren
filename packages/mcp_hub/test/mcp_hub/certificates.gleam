//// Certificates of two authorities for one test: ours and a stranger's.

import exception
import gleam/string
import shellout
import simplifile

/// Runs the test with a directory that holds `ca`, `hub` and `gateway`, all
/// signed by `ca`, and `gateway-stranger`, signed by another authority.
pub fn with_certificates(test_: fn(String) -> a) -> a {
  let assert Ok(path) =
    shellout.command(run: "mktemp", with: ["-d"], in: ".", opt: [])
  let directory = string.trim(path)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = simplifile.delete(directory)
    Nil
  })
  authority(directory, "ca")
  authority(directory, "stranger")
  signed(directory, by: "ca", name: "hub", usage: "serverAuth")
  signed(directory, by: "ca", name: "gateway", usage: "clientAuth")
  signed(
    directory,
    by: "stranger",
    name: "gateway-stranger",
    usage: "clientAuth",
  )
  test_(directory)
}

fn authority(directory: String, name: String) -> Nil {
  openssl(directory, name, [
    "-subj",
    "/CN=" <> name,
    "-addext",
    "basicConstraints=critical,CA:TRUE",
  ])
}

fn signed(
  directory: String,
  by authority: String,
  name name: String,
  usage usage: String,
) -> Nil {
  openssl(directory, name, [
    "-CA",
    authority <> ".crt",
    "-CAkey",
    authority <> ".key",
    "-subj",
    "/CN=" <> name,
    "-addext",
    "subjectAltName=DNS:localhost",
    "-addext",
    "basicConstraints=critical,CA:FALSE",
    "-addext",
    "extendedKeyUsage=" <> usage,
  ])
}

fn openssl(directory: String, name: String, options: List(String)) -> Nil {
  let assert Ok(_) =
    shellout.command(
      run: "openssl",
      with: [
        "req",
        "-x509",
        "-newkey",
        "ec",
        "-pkeyopt",
        "ec_paramgen_curve:prime256v1",
        "-nodes",
        "-days",
        "1",
        "-keyout",
        name <> ".key",
        "-out",
        name <> ".crt",
        ..options
      ],
      in: directory,
      opt: [],
    )
  Nil
}
