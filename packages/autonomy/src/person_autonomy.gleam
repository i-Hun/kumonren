//// The rules of the autonomy module, pure. Other packages import this file and
//// `autonomy_store`, which keeps what a person set.
////
//// How much the agent of a person decides alone: a mode, what the person
//// changed in it and the mode of one conversation, inside what the
//// installation allows. Nothing that a model says changes it.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

/// One question that the agent may decide itself.
pub type Aspect {
  Stuck
  Ask
  Idea
  Plan
  Grow
  Model
  Drop
  Review
  Undo
  Final
  Send
  /// A command on the person's own computer.
  Machine
  Chat
  /// A message that the agent writes first to the chat of the person.
  Message
  Sched
  Mem
  Skill
}

pub type Group {
  Cards
  Outside
  Conversations
  Learning
}

pub type Value {
  AskMe
  AgentDecides
}

/// How much the agent asks by default.
pub type Mode {
  /// Also about what other people see, what comes from outside and cards.
  Limited
  /// Only about critical actions: they can destroy or expose something, and
  /// nothing takes them back.
  Full
  /// About nothing.
  Yolo
}

/// The mode of a person who has not chosen one.
pub const default_mode = Full

/// The word of a mode in the API and in the database.
pub fn mode_word(mode: Mode) -> String {
  case mode {
    Limited -> "limited"
    Full -> "full"
    Yolo -> "yolo"
  }
}

pub type UnknownMode {
  UnknownMode
}

pub fn mode(word: String) -> Result(Mode, UnknownMode) {
  case word {
    "limited" -> Ok(Limited)
    "full" -> Ok(Full)
    "yolo" -> Ok(Yolo)
    _ -> Error(UnknownMode)
  }
}

/// What the installation allows, and what a team or a card narrows it to.
pub type Level {
  Unlimited
  /// The person is always asked about what cannot be taken back.
  ReversibleOnly
  /// The person is also asked about every change.
  ReadOnly
}

/// What holds where two limits meet.
pub fn strictest(one: Level, other: Level) -> Level {
  case one, other {
    ReadOnly, ReadOnly
    | ReadOnly, ReversibleOnly
    | ReadOnly, Unlimited
    | ReversibleOnly, ReadOnly
    | Unlimited, ReadOnly
    -> ReadOnly
    ReversibleOnly, ReversibleOnly
    | ReversibleOnly, Unlimited
    | Unlimited, ReversibleOnly
    -> ReversibleOnly
    Unlimited, Unlimited -> Unlimited
  }
}

/// The word of a level in the setting of the installation, in the API and in
/// the database.
pub fn level_word(level: Level) -> String {
  case level {
    Unlimited -> "full"
    ReversibleOnly -> "reversible"
    ReadOnly -> "read"
  }
}

pub type UnknownLevel {
  UnknownLevel
}

pub fn level(word: String) -> Result(Level, UnknownLevel) {
  case word {
    "full" -> Ok(Unlimited)
    "reversible" -> Ok(ReversibleOnly)
    "read" -> Ok(ReadOnly)
    _ -> Error(UnknownLevel)
  }
}

pub type ConversationMode {
  Chosen(Mode)
  /// Every aspect asks.
  AskAboutAll
}

/// A conversation with a mode of its own, and the words that asked for it.
pub type Conversation {
  Conversation(mode: ConversationMode, quote: Option(String))
}

/// What a person set: their mode, their aspect overrides and their tools.
pub type Settings {
  Settings(mode: Mode, changes: Dict(Aspect, Value), tools: Dict(String, Value))
}

/// Whether a mode change would discard a saved aspect or tool override,
/// even if the installation requires asking now.
pub fn has_mode_reset_overrides(settings: Settings) -> Bool {
  has_agent_override(settings.changes) || has_agent_override(settings.tools)
}

fn has_agent_override(overrides: Dict(key, Value)) -> Bool {
  dict.fold(overrides, False, fn(found, _, value) {
    found || value == AgentDecides
  })
}

/// `changed`: the person set an override. `locked`: the installation
/// asks, whatever is set.
pub type Setting {
  Setting(aspect: Aspect, value: Value, changed: Bool, locked: Bool)
}

/// What holds now: every aspect in the order of `aspects`, and the rules of
/// tools. Ask `tool_value` about a call, never `tools` alone.
pub type Resolved {
  Resolved(
    aspects: List(Setting),
    tools: Dict(String, Value),
    /// Aspects explicitly set to ask, apart from defaults and the ceiling.
    chosen_asks: List(Aspect),
    /// Aspects chosen individually or by asking about all, not by a mode.
    explicit_asks: List(Aspect),
    /// The person is asked more than about critical actions by default, so
    /// what came from outside and requests with a granted key ask too.
    careful: Bool,
  )
}

pub const aspects = [
  Stuck,
  Ask,
  Idea,
  Plan,
  Grow,
  Model,
  Drop,
  Review,
  Undo,
  Final,
  Send,
  Machine,
  Chat,
  Message,
  Sched,
  Mem,
  Skill,
]

/// The word of an aspect in the API and in the database.
pub fn aspect_id(aspect: Aspect) -> String {
  case aspect {
    Stuck -> "stuck"
    Ask -> "ask"
    Idea -> "idea"
    Plan -> "plan"
    Grow -> "grow"
    Model -> "model"
    Drop -> "drop"
    Review -> "review"
    Undo -> "undo"
    Final -> "final"
    Send -> "send"
    Machine -> "machine"
    Chat -> "chat"
    Message -> "message"
    Sched -> "sched"
    Mem -> "mem"
    Skill -> "skill"
  }
}

pub type UnknownAspect {
  UnknownAspect
}

pub fn aspect(id: String) -> Result(Aspect, UnknownAspect) {
  list.find(aspects, fn(aspect) { aspect_id(aspect) == id })
  |> result.replace_error(UnknownAspect)
}

pub fn group(aspect: Aspect) -> Group {
  case aspect {
    Stuck | Ask | Idea | Plan | Grow | Model | Drop | Review -> Cards
    Undo | Final | Send | Machine -> Outside
    Chat | Message | Sched -> Conversations
    Mem | Skill -> Learning
  }
}

/// What the mode says when the person changed nothing.
pub fn mode_value(mode: Mode, aspect: Aspect) -> Value {
  let agent = case mode {
    Yolo -> True
    Full -> !list.contains([Final, Machine], aspect)
    Limited -> list.contains([Grow, Undo, Mem, Skill], aspect)
  }
  case agent {
    True -> AgentDecides
    False -> AskMe
  }
}

/// Whether the installation asks about this, whatever is set.
pub fn locked(level: Level, aspect: Aspect) -> Bool {
  case level {
    Unlimited -> False
    ReversibleOnly ->
      list.contains([Final, Send, Machine, Message, Sched], aspect)
    ReadOnly ->
      list.contains([Undo, Final, Send, Machine, Message, Sched], aspect)
  }
}

/// `conversation` is `None` when it follows the settings of the person.
pub fn resolve(
  level: Level,
  settings: Settings,
  conversation: Option(ConversationMode),
) -> Resolved {
  let #(base, changes, tools) = case conversation {
    None -> #(Some(settings.mode), settings.changes, settings.tools)
    Some(Chosen(mode)) -> {
      // Another mode changes the defaults, not what the person set by hand to
      // be asked about.
      let changes = case mode == settings.mode {
        True -> settings.changes
        False -> dict.filter(settings.changes, fn(_, value) { value == AskMe })
      }
      #(Some(mode), changes, settings.tools)
    }
    Some(AskAboutAll) -> {
      let asking = dict.filter(settings.tools, fn(_, rule) { rule == AskMe })
      #(None, dict.new(), asking)
    }
  }
  let aspects =
    list.map(aspects, fn(aspect) {
      let plain = case base {
        Some(mode) -> mode_value(mode, aspect)
        None -> AskMe
      }
      let wanted = dict.get(changes, aspect) |> result.unwrap(plain)
      case locked(level, aspect) {
        True ->
          Setting(
            aspect:,
            value: AskMe,
            changed: dict.has_key(settings.changes, aspect),
            locked: True,
          )
        False ->
          Setting(
            aspect:,
            value: wanted,
            changed: dict.has_key(changes, aspect),
            locked: False,
          )
      }
    })
  let explicit_asks = case conversation {
    Some(AskAboutAll) -> list.map(aspects, fn(one) { one.aspect })
    Some(Chosen(_)) | None ->
      dict.to_list(changes)
      |> list.filter_map(fn(entry) {
        case entry {
          #(aspect, AskMe) -> Ok(aspect)
          #(_, AgentDecides) -> Error(Nil)
        }
      })
  }
  let chosen_asks = case conversation {
    Some(Chosen(mode)) ->
      list.filter_map(aspects, fn(one) {
        let chosen =
          dict.get(changes, one.aspect)
          |> result.unwrap(mode_value(mode, one.aspect))
        case chosen {
          AskMe -> Ok(one.aspect)
          AgentDecides -> Error(Nil)
        }
      })
    Some(AskAboutAll) | None -> explicit_asks
  }
  let careful = base == None || base == Some(Limited)
  Resolved(aspects:, tools:, chosen_asks:, explicit_asks:, careful:)
}

pub fn value(resolved: Resolved, aspect: Aspect) -> Value {
  case list.find(resolved.aspects, fn(one) { one.aspect == aspect }) {
    Ok(one) -> one.value
    Error(Nil) -> AskMe
  }
}

/// The limit under which these settings were resolved.
pub fn held_to(resolved: Resolved) -> Level {
  let holds = fn(aspect) {
    list.any(resolved.aspects, fn(one) { one.aspect == aspect && one.locked })
  }
  case holds(Undo), holds(Final) {
    True, _ -> ReadOnly
    False, True -> ReversibleOnly
    False, False -> Unlimited
  }
}

/// Whether `writer` asks about anything that `than` lets the agent decide.
pub fn stricter(writer: Resolved, than owner: Resolved) -> Bool {
  let more = fn(mine: Value, theirs: Value) {
    mine == AskMe && theirs == AgentDecides
  }
  let in_aspects =
    list.any(aspects, fn(one) { more(value(writer, one), value(owner, one)) })
  let tools = list.append(dict.keys(writer.tools), dict.keys(owner.tools))
  in_aspects
  || { writer.careful && !owner.careful }
  || list.any(tools, fn(tool) {
    // A rule that asks holds also for a tool that only reads.
    let rule_asks = fn(resolved: Resolved) {
      dict.get(resolved.tools, tool) == Ok(AskMe)
    }
    { rule_asks(writer) && !rule_asks(owner) }
    || list.any([Undo, Final], fn(one) {
      more(tool_value(writer, tool, one), tool_value(owner, tool, one))
    })
  })
}

/// For a call of `tool` that `aspect` covers: the rule of the tool wins over
/// the aspect, and never goes past the installation.
pub fn tool_value(resolved: Resolved, tool: String, aspect: Aspect) -> Value {
  let held =
    list.any(resolved.aspects, fn(one) { one.aspect == aspect && one.locked })
  use <- bool.guard(held, AskMe)
  dict.get(resolved.tools, tool)
  |> result.lazy_unwrap(fn() { value(resolved, aspect) })
}
