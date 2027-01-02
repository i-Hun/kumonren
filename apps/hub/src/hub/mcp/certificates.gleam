//// The certificates by which the hub and the MCP gateway know each other. They
//// are made before both start, in a container of their own.

import ffi_certificates.{type Pair}
import gleam/list
import gleam/result
import simplifile

/// Writes `ca.crt` and the pairs `server/tls` of the hub and `client/tls` of the
/// gateway. Each of the two gets its own and the authority, and no other key.
/// `host` is the name by which the gateway finds the hub.
pub fn write(
  host host: String,
  directory directory: String,
) -> Result(Nil, simplifile.FileError) {
  let pairs = ffi_certificates.pairs(host)
  use _ <- result.try(pair(directory <> "/server", pairs.server))
  use _ <- result.try(pair(directory <> "/client", pairs.client))
  simplifile.write(directory <> "/ca.crt", pairs.authority)
}

fn pair(directory: String, pair: Pair) -> Result(Nil, simplifile.FileError) {
  use _ <- result.try(simplifile.create_directory_all(directory))
  list.try_each(
    [#("/tls.crt", pair.certificate), #("/tls.key", pair.key)],
    fn(file) { simplifile.write(directory <> file.0, file.1) },
  )
}
