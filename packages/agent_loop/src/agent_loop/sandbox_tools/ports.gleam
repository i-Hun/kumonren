//// The one thing the base tools need from outside: a sandbox that runs a
//// command. An adapter over `sandbox.run` only renames the results.

/// What a command that ended or was stopped left behind.
pub type Output {
  /// `text` holds standard output and errors together.
  Output(text: String, exit_code: Int, ending: Ending, extent: Extent)
}

/// How a command came to its end.
pub type Ending {
  Exited
  /// Its time was over.
  TimedOut
}

/// Whether the sandbox kept the whole output or dropped the end of it.
pub type Extent {
  Whole
  Cut
}

/// Why there is no output of a command.
pub type Failure {
  /// The outcome is unknown: the command may have run.
  Unavailable
  /// The command did not run.
  NotRunning
  Refused(detail: String)
}

/// The sandbox of one turn.
pub type Sandbox {
  /// Runs the text of a command in bash for at most so many seconds.
  Sandbox(run: fn(String, Int) -> Result(Output, Failure))
}
