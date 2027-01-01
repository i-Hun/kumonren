//// Which environment settings personal setup may store, and which are secrets.

import gleam/list

/// A stored setting. A sealed value is opened only with the secret of the vault.
pub type Row {
  Row(name: String, value: String, sealed: Bool)
}

const model_names = [
  "KUMONREN_MODEL", "KUMONREN_MODEL_URL", "KUMONREN_MODEL_KEY",
  "KUMONREN_MODEL_PROFILE", "KUMONREN_CONTEXT_TOKENS",
  "KUMONREN_MAX_OUTPUT_TOKENS", "KUMONREN_MODEL_TIMEOUT_SECONDS",
  "KUMONREN_PRICE_VERSION", "KUMONREN_INPUT_PRICE", "KUMONREN_OUTPUT_PRICE",
  "KUMONREN_BUDGET_MICRO", "KUMONREN_TURN_LIMIT_MICRO",
  "KUMONREN_TURN_REQUEST_LIMIT",
]

pub const mattermost_names = [
  "KUMONREN_MATTERMOST_URL", "KUMONREN_MATTERMOST_TOKEN",
]

pub const slack_names = ["KUMONREN_SLACK_APP_TOKEN", "KUMONREN_SLACK_BOT_TOKEN"]

pub const telegram_names = ["KUMONREN_TELEGRAM_TOKEN"]

const speech_names = [
  "KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_KEY", "KUMONREN_SPEECH_MODEL",
  "KUMONREN_SPEECH_VOICE", "KUMONREN_SPEECH_PRICE",
]

const transcription_names = [
  "KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_KEY",
  "KUMONREN_TRANSCRIPTION_MODEL", "KUMONREN_TRANSCRIPTION_PRICE",
]

const langfuse_public_key = "KUMONREN_LANGFUSE_PUBLIC_KEY"

const langfuse_secret_key = "KUMONREN_LANGFUSE_SECRET_KEY"

const langfuse_names = [
  "KUMONREN_LANGFUSE_URL", langfuse_public_key, langfuse_secret_key,
]

/// Every name that may be stored, by the service that needs all of its group.
pub const services = [
  model_names,
  mattermost_names,
  slack_names,
  telegram_names,
  speech_names,
  transcription_names,
  langfuse_names,
]

const secret_names = [
  "KUMONREN_MODEL_KEY", "KUMONREN_MATTERMOST_TOKEN", "KUMONREN_SLACK_APP_TOKEN",
  "KUMONREN_SLACK_BOT_TOKEN", "KUMONREN_TELEGRAM_TOKEN", "KUMONREN_SPEECH_KEY",
  "KUMONREN_TRANSCRIPTION_KEY", langfuse_public_key, langfuse_secret_key,
]

pub fn names() -> List(String) {
  list.flatten(services)
}

pub fn allowed(name: String) -> Bool {
  list.any(services, list.contains(_, name))
}

pub fn secret(name: String) -> Bool {
  list.contains(secret_names, name)
}
