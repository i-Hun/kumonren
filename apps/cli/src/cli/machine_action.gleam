//// What `machine` can be asked to do. Pure.

pub type Action {
  /// Poll in this terminal, with the credential from standard input.
  Terminal(url: String)
  /// Set up the background service, with the credential from standard input.
  Install(url: String)
  Uninstall
  /// Decide at this terminal about the commands of the service.
  Review
  /// What the service itself runs, on the directory that `install` wrote.
  Serve(directory: String)
}

pub type Misuse {
  Unclear
}

/// The words after `machine`.
pub fn parse(words: List(String)) -> Result(Action, Misuse) {
  case words {
    ["install", url] -> Ok(Install(url))
    ["uninstall"] -> Ok(Uninstall)
    ["review"] -> Ok(Review)
    ["serve", directory] -> Ok(Serve(directory))
    ["install"] | ["serve"] -> Error(Unclear)
    [url] -> Ok(Terminal(url))
    _ -> Error(Unclear)
  }
}
