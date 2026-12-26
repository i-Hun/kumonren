//// What the hub does once, before it serves, so that a connection stays cheap.

import ffi

/// Per connection, doubled by Linux. A silent stream keeps the default 128 kB.
const receive_buffer_bytes = 8192

/// Bounds the receive buffer of the sockets and returns the context as a term
/// that requests share instead of copying.
pub fn prepare(context: context) -> context {
  ffi.set_receive_buffer(receive_buffer_bytes)
  ffi.share(context)
}
