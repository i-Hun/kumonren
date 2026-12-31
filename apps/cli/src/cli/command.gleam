//// The arguments of one run. Pure.

import cli/machine_action
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Place {
  Place(team: Option(String), name: String)
}

pub type Output {
  Text
  Json
}

pub type Follow {
  /// Show the answer as it comes, until the turn ends or waits.
  Follow
  NoWait
}

/// What a person signs in with.
pub type With {
  /// What the hub asks for: a code from the browser, or the local token.
  OwnSignIn
  /// A key for programs.
  Key
}

pub type Decision {
  Approve
  Deny
}

/// Where a model comes from.
pub type Provider {
  OpenAi
  OpenRouter
  Anthropic
  Ollama
  Compatible
  ChatgptPlan
}

pub type ChatKind {
  Mattermost
  Slack
  Telegram
  NoChat
}

/// What the flags of `setup` say. Secrets are never among them.
pub type Wizard {
  Wizard(
    interactive: Bool,
    provider: Option(Provider),
    url: Option(String),
    model: Option(String),
    chat: Option(ChatKind),
    chat_url: Option(String),
  )
}

pub type Target {
  Compose
  Helm
}

pub type Command {
  Help
  Setup(Wizard)
  TeamSetup(target: Target, directory: String, wizard: Wizard)
  SetupCheck(directory: Option(String))
  SetupVerify(url: String)
  Login(url: String, with: With)
  Logout
  Machine(machine_action.Action)
  Chatgpt(directory: String)
  ChatgptSignOut(directory: String)
  Snapshot(root: String)
  Rollback(root: String, id: String)
  Send(
    place: Place,
    text: String,
    project: Option(String),
    request_key: Option(String),
    model: Option(String),
    follow: Follow,
    output: Output,
  )
  /// Talk with the agent line by line. `None`: the latest conversation.
  Chat(name: Option(String), team: Option(String), model: Option(String))
  Tui(name: Option(String), team: Option(String), model: Option(String))
  Acp(team: Option(String), model: Option(String))
  Watch(place: Place, output: Output)
  Show(place: Place, output: Output)
  /// One page of the person's conversations. `None`: the first one.
  Conversations(cursor: Option(String), output: Output)
  Stop(place: Place, output: Output)
  Decide(
    place: Place,
    card: String,
    digest: String,
    decision: Decision,
    output: Output,
  )
  Answer(place: Place, question: String, answer: String, output: Output)
  Spend(output: Output)
}

pub type Misuse {
  UnknownCommand(String)
  UnknownOption(String)
  MissingValue(option: String)
  WrongArguments(command: String)
  WrongName(String)
}

type Options {
  Options(
    team: Option(String),
    project: Option(String),
    request_key: Option(String),
    cursor: Option(String),
    model: Option(String),
    follow: Follow,
    output: Output,
    with: With,
    interactive: Bool,
    tui: Bool,
    provider: Option(String),
    url: Option(String),
    chat: Option(String),
    chat_url: Option(String),
    team_setup: Bool,
    target: Option(String),
    directory: Option(String),
  )
}

/// Options may stand anywhere; after `--` everything is an argument.
pub fn parse(arguments: List(String)) -> Result(Command, Misuse) {
  let start =
    Options(
      team: None,
      project: None,
      request_key: None,
      cursor: None,
      model: None,
      follow: Follow,
      output: Text,
      with: OwnSignIn,
      interactive: True,
      tui: False,
      provider: None,
      url: None,
      chat: None,
      chat_url: None,
      team_setup: False,
      target: None,
      directory: None,
    )
  use #(words, options) <- result.try(split(arguments, [], start))
  let checking = Options(..options, directory: None)
  let verifying = Options(..start, team_setup: True)
  case words {
    [] | ["help"] -> Ok(Help)
    [word, ..] if options.tui && word != "chat" -> Error(WrongArguments(word))
    ["setup", "check"] if checking == start -> Ok(SetupCheck(options.directory))
    ["setup", "verify", url] if options == verifying -> Ok(SetupVerify(url))
    ["setup"] -> setup(options)
    ["setup", ..] -> Error(WrongArguments("setup"))
    [word, ..] if options.target != None || options.directory != None ->
      Error(WrongArguments(word))
    ["machine", ..words] if options == start ->
      machine_action.parse(words)
      |> result.map(Machine)
      |> result.replace_error(WrongArguments("machine"))
    ["machine", ..] -> Error(WrongArguments("machine"))
    ["chatgpt", "logout", directory] if options == start ->
      Ok(ChatgptSignOut(directory))
    ["chatgpt", directory] if options == start -> Ok(Chatgpt(directory))
    ["chatgpt", ..] -> Error(WrongArguments("chatgpt"))
    [name, ..rest] -> command(name, rest, options)
  }
}

/// The options that need a value after them.
const valued = [
  "--team", "--project", "--model", "--provider", "--url", "--chat",
  "--chat-url", "--idempotency-key", "--cursor", "--target", "--output",
]

fn split(
  arguments: List(String),
  words: List(String),
  options: Options,
) -> Result(#(List(String), Options), Misuse) {
  case arguments {
    [] -> Ok(#(list.reverse(words), options))
    ["--", ..rest] -> Ok(#(list.append(list.reverse(words), rest), options))
    ["--help", ..] -> Ok(#(["help"], options))
    ["--json", ..rest] -> split(rest, words, Options(..options, output: Json))
    ["--no-wait", ..rest] ->
      split(rest, words, Options(..options, follow: NoWait))
    ["--key", ..rest] -> split(rest, words, Options(..options, with: Key))
    ["--tui", ..rest] -> split(rest, words, Options(..options, tui: True))
    ["--non-interactive", ..rest] ->
      split(rest, words, Options(..options, interactive: False))
    ["--provider", value, ..rest] ->
      split(rest, words, Options(..options, provider: Some(value)))
    ["--url", value, ..rest] ->
      split(rest, words, Options(..options, url: Some(value)))
    ["--chat", value, ..rest] ->
      split(rest, words, Options(..options, chat: Some(value)))
    ["--chat-url", value, ..rest] ->
      split(rest, words, Options(..options, chat_url: Some(value)))
    ["--project", value, ..rest] ->
      split(rest, words, Options(..options, project: Some(value)))
    ["--model", value, ..rest] ->
      split(rest, words, Options(..options, model: Some(value)))
    ["--team", ..rest]
      if words == ["setup"]
      || words == ["check", "setup"]
      || words == ["verify", "setup"]
    -> split(rest, words, Options(..options, team_setup: True))
    ["--team", value, ..rest] ->
      split(rest, words, Options(..options, team: Some(value)))
    ["--target", value, ..rest] ->
      split(rest, words, Options(..options, target: Some(value)))
    ["--output", value, ..rest] ->
      split(rest, words, Options(..options, directory: Some(value)))
    ["--idempotency-key", value, ..rest] ->
      split(rest, words, Options(..options, request_key: Some(value)))
    ["--cursor", value, ..rest] ->
      split(rest, words, Options(..options, cursor: Some(value)))
    [word, ..rest] ->
      case string.starts_with(word, "--"), list.contains(valued, word) {
        True, True -> Error(MissingValue(word))
        True, False -> Error(UnknownOption(word))
        False, _ -> split(rest, [word, ..words], options)
      }
  }
}

fn command(
  word: String,
  rest: List(String),
  options: Options,
) -> Result(Command, Misuse) {
  let Options(
    team:,
    project:,
    request_key:,
    cursor:,
    model:,
    follow:,
    output:,
    with:,
    ..,
  ) = options
  let team_name = case team {
    Some(team) -> name(team) |> result.map(Some)
    None -> Ok(None)
  }
  let place = fn(conversation, next: fn(Place) -> Command) {
    use conversation <- result.try(name(conversation))
    use team <- result.map(team_name)
    next(Place(team, conversation))
  }
  let chat = case options.tui {
    True -> Tui
    False -> Chat
  }
  case word, rest {
    "login", [url] -> Ok(Login(url, with))
    "logout", [] -> Ok(Logout)
    "snapshot", [root] -> Ok(Snapshot(root))
    "rollback", [root, id] -> Ok(Rollback(root, id))
    "list", [] -> Ok(Conversations(cursor, output))
    "send", [conversation, first, ..more] -> {
      let text = string.join([first, ..more], " ")
      use place <- place(conversation)
      Send(place, text, project, request_key, model, follow, output)
    }
    "follow", [conversation] -> place(conversation, Watch(_, output))
    "show", [conversation] -> place(conversation, Show(_, output))
    "stop", [conversation] -> place(conversation, Stop(_, output))
    "approve", [conversation, card, digest] ->
      place(conversation, Decide(_, card, digest, Approve, output))
    "deny", [conversation, card, digest] ->
      place(conversation, Decide(_, card, digest, Deny, output))
    "answer", [conversation, question, first, ..more] -> {
      let answer = string.join([first, ..more], " ")
      use place <- place(conversation)
      Answer(place, question, answer, output)
    }
    "spend", [] -> Ok(Spend(output))
    "chat", [] -> result.map(team_name, chat(None, _, model))
    "chat", [conversation] -> {
      use team <- result.try(team_name)
      use conversation <- result.map(name(conversation))
      chat(Some(conversation), team, model)
    }
    "acp", [] -> result.map(team_name, Acp(_, model))
    "help", _
    | "login", _
    | "logout", _
    | "snapshot", _
    | "rollback", _
    | "list", _
    | "send", _
    | "follow", _
    | "show", _
    | "stop", _
    | "approve", _
    | "deny", _
    | "answer", _
    | "spend", _
    | "chat", _
    | "acp", _
    -> Error(WrongArguments(word))
    _, _ -> Error(UnknownCommand(word))
  }
}

fn setup(options: Options) -> Result(Command, Misuse) {
  use wizard <- result.try(wizard(options))
  case options.team_setup, options.target, options.directory {
    False, None, None -> Ok(Setup(wizard))
    True, Some(target), Some(path)
      if path != ""
      && { wizard.provider == None || wizard.provider == Some(Compatible) }
    ->
      case target {
        "compose" -> Ok(TeamSetup(Compose, path, wizard))
        "helm" -> Ok(TeamSetup(Helm, path, wizard))
        _ -> Error(WrongArguments("setup"))
      }
    _, _, _ -> Error(WrongArguments("setup"))
  }
}

fn wizard(options: Options) -> Result(Wizard, Misuse) {
  let named = fn(given: Option(String), of: fn(String) -> Option(value)) {
    case option.map(given, of) {
      None -> Ok(None)
      Some(None) -> Error(WrongArguments("setup"))
      Some(Some(value)) -> Ok(Some(value))
    }
  }
  use provider <- result.try(
    named(options.provider, fn(word) {
      case word {
        "openai" -> Some(OpenAi)
        "openrouter" -> Some(OpenRouter)
        "anthropic" -> Some(Anthropic)
        "ollama" -> Some(Ollama)
        "compatible" -> Some(Compatible)
        "chatgpt" -> Some(ChatgptPlan)
        _ -> None
      }
    }),
  )
  use chat <- result.map(
    named(options.chat, fn(word) {
      case word {
        "mattermost" -> Some(Mattermost)
        "slack" -> Some(Slack)
        "telegram" -> Some(Telegram)
        "none" -> Some(NoChat)
        _ -> None
      }
    }),
  )
  Wizard(
    interactive: options.interactive,
    provider:,
    url: options.url,
    model: options.model,
    chat:,
    chat_url: options.chat_url,
  )
}

pub fn name(name: String) -> Result(String, Misuse) {
  let allowed =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"
  case
    name != ""
    && string.code_unit_size(name) <= 64
    && list.all(string.to_graphemes(name), string.contains(allowed, _))
  {
    True -> Ok(name)
    False -> Error(WrongName(name))
  }
}
