import gleam/dict
import setting_names

fn unread(settings: List(#(String, String))) -> List(String) {
  setting_names.unread(dict.from_list(settings), ["KUMONREN_", "SANDBOX_"])
}

pub fn a_typing_error_in_a_name_is_found_test() -> Nil {
  assert unread([
      #("KUMONREN_KEEP_CONVERSATION_DAYS", "90"),
      #("KUMONREN_AUTONOMI", "read"),
      #("KUMONREN_AUTONOMY", "full"),
      #("SANDBOX_HOST", "example.com"),
      #("SANDBOX_HOSTS", "example.com"),
      // Not set, and not ours.
      #("KUMONREN_NOTHING", ""),
      #("PATH", "/bin"),
    ])
    == ["KUMONREN_AUTONOMI", "KUMONREN_KEEP_CONVERSATION_DAYS", "SANDBOX_HOST"]
  assert setting_names.unread(
      dict.from_list([#("SANDBOX_HOST", "example.com")]),
      ["KUMONREN_"],
    )
    == []
}

pub fn an_additional_model_brings_its_own_names_test() -> Nil {
  let settings = [
    #("KUMONREN_ADDITIONAL_MODELS", "FAST,BIG2"),
    #("KUMONREN_FAST_MODEL_URL", "https://example.com"),
    #("KUMONREN_BIG2_INPUT_PRICE", "1"),
    #("KUMONREN_BIG2_IMPUT_PRICE", "1"),
    #("KUMONREN_SLOW_MODEL", "slow"),
  ]
  assert unread(settings)
    == ["KUMONREN_BIG2_IMPUT_PRICE", "KUMONREN_SLOW_MODEL"]
}
