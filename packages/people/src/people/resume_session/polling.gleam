import gleam/erlang/process
import people/domain

/// Pause before checking again whether the other request got its answer.
pub fn pause() -> Nil {
  process.sleep(domain.wait_ms)
}
