//// Which environment settings personal setup may store, and which are secrets.

import gleam/list

/// A stored setting. A sealed value is opened only with the secret of the vault.
pub type Row {
  Row(name: String, value: String, sealed: Bool)
}

pub const model_names = [
  "KUMONREN_MODEL", "KUMONREN_MODEL_URL", "KUMONREN_MODEL_KEY",
  "KUMONREN_MODEL_PROFILE", "KUMONREN_CONTEXT_TOKENS",
  "KUMONREN_MAX_OUTPUT_TOKENS", "KUMONREN_MODEL_TIMEOUT_SECONDS",
  "KUMONREN_PRICE_VERSION", "KUMONREN_INPUT_PRICE", "KUMONREN_OUTPUT_PRICE",
  "KUMONREN_BUDGET_MICRO", "KUMONREN_TURN_LIMIT_MICRO",
  "KUMONREN_TURN_REQUEST_LIMIT",
]

pub const chat_names = [
  "KUMONREN_MATTERMOST_URL", "KUMONREN_MATTERMOST_TOKEN",
  "KUMONREN_SLACK_APP_TOKEN", "KUMONREN_SLACK_BOT_TOKEN",
  "KUMONREN_TELEGRAM_TOKEN",
]

const media_names = [
  "KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_KEY", "KUMONREN_SPEECH_MODEL",
  "KUMONREN_SPEECH_VOICE", "KUMONREN_SPEECH_PRICE", "KUMONREN_TRANSCRIPTION_URL",
  "KUMONREN_TRANSCRIPTION_KEY", "KUMONREN_TRANSCRIPTION_MODEL",
  "KUMONREN_TRANSCRIPTION_PRICE",
]

const langfuse_public_key = "KUMONREN_LANGFUSE_PUBLIC_KEY"

const langfuse_secret_key = "KUMONREN_LANGFUSE_SECRET_KEY"

const langfuse_names = [
  "KUMONREN_LANGFUSE_URL", langfuse_public_key, langfuse_secret_key,
]

const secret_names = [
  "KUMONREN_MODEL_KEY", "KUMONREN_MATTERMOST_TOKEN", "KUMONREN_SLACK_APP_TOKEN",
  "KUMONREN_SLACK_BOT_TOKEN", "KUMONREN_TELEGRAM_TOKEN", "KUMONREN_SPEECH_KEY",
  "KUMONREN_TRANSCRIPTION_KEY", langfuse_public_key, langfuse_secret_key,
]

pub fn names() -> List(String) {
  list.flatten([model_names, chat_names, media_names, langfuse_names])
}

pub fn allowed(name: String) -> Bool {
  list.contains(model_names, name)
  || list.contains(chat_names, name)
  || list.contains(media_names, name)
  || list.contains(langfuse_names, name)
}

pub fn secret(name: String) -> Bool {
  list.contains(secret_names, name)
}
