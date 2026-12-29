//// What the steps of the setup work with: the hub, the terminal and the
//// computer. A test gives its own.

import cli/exit
import cli/hub.{type Hub}
import gleam/option.{type Option}

/// Nobody typed a line, or the terminal cannot hide one.
pub type Untyped {
  Untyped
}

/// The address lists no models.
pub type Unlisted {
  Unlisted
}

/// Why a part of the plan did not happen, in words for the person.
pub type Why {
  Why(text: String)
}

/// How the step of the model ended.
pub type Outcome {
  /// The setup goes on with this model, or with none.
  Settled(plan: Bool)
  /// The setup ends here.
  Ended(exit.Code)
}

pub type Terminal {
  Terminal(
    say: fn(String) -> Nil,
    /// The line that was typed. An error: nobody can type.
    ask: fn(String) -> Result(String, Untyped),
    /// The same, hidden.
    secret: fn(String) -> Result(String, Untyped),
  )
}

/// The ChatGPT plan: the host script adds its services to the installation.
pub type Plan {
  Plan(
    /// `None`: this installation cannot have a plan.
    directory: Option(String),
    /// The services of the plan have just started.
    ready: Bool,
    /// The installation runs them.
    on: Bool,
    /// The sign-in of the person. `False`: nobody can be asked.
    sign_in: fn(String, Bool) -> Result(Nil, Why),
    /// Tells the host script what to do after this run.
    mark: fn(String) -> Result(Nil, Why),
    sign_out: fn(String) -> Nil,
  )
}

pub type World {
  World(
    hub: Hub,
    terminal: Terminal,
    environment: fn(String) -> Option(String),
    /// The models that the address lists, asked with these headers.
    models: fn(String, List(#(String, String))) ->
      Result(List(String), Unlisted),
    /// One wait between two reads of the hub.
    pause: fn() -> Nil,
    plan: Plan,
    /// Sends a first message and shows the reply.
    send: fn(String) -> exit.Code,
  )
}
