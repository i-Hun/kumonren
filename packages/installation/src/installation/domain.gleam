//// Which settings of the environment a person may set in the web UI, and which
//// of them are secrets.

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

const secret_names = [
  "KUMONREN_MODEL_KEY", "KUMONREN_MATTERMOST_TOKEN", "KUMONREN_SLACK_APP_TOKEN",
  "KUMONREN_SLACK_BOT_TOKEN", "KUMONREN_TELEGRAM_TOKEN",
]

pub fn names() -> List(String) {
  list.append(model_names, chat_names)
}

pub fn allowed(name: String) -> Bool {
  list.contains(names(), name)
}

pub fn secret(name: String) -> Bool {
  list.contains(secret_names, name)
}
