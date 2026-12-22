//// The one thing the base tools need from outside: a sandbox that runs a
//// command. An adapter over `sandbox.run` only renames the results.

pub type Output {
  /// `text` holds standard output and errors together. `cut` says that the
  /// sandbox dropped the end of it.
  Output(text: String, exit_code: Int, timed_out: Bool, cut: Bool)
}

pub type Failure {
  /// The outcome is unknown: the command may have run.
  Unavailable
  /// The command did not run.
  NotRunning
  Refused(detail: String)
}

pub type Sandbox {
  /// Runs the text of a command in bash for at most so many seconds.
  Sandbox(run: fn(String, Int) -> Result(Output, Failure))
}
