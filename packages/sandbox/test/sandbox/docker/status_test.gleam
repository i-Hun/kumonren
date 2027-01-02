import gleam/option.{None, Some}
import gleam/string
import sandbox/docker/engine
import sandbox/docker/status
import sandbox/words

/// An end that Docker tells, in the words that the page has for Kubernetes.
pub fn a_sandbox_that_died_says_how_test() -> Nil {
  let #(_, body) = engine.container("exited")
  let body =
    body
    |> string.replace("\"OOMKilled\":false", "\"OOMKilled\":true")
    |> string.replace("\"ExitCode\":0", "\"ExitCode\":137")
    |> string.replace("0001-01-01T00:00:00Z", "2027-01-02T05:50:00.123456789Z")
  let assert Ok(container) = status.read_container(body)
  let instance = status.instance(container)
  assert words.phase_word(instance.phase) == "Failed"
  assert instance.container
    == words.Ended(words.End(
      reason: Some(words.reason("OOMKilled")),
      exit_code: Some(137),
      signal: None,
      finished_at: words.time("2027-01-02T05:50:00Z"),
    ))
  assert instance.restarts == None
}
