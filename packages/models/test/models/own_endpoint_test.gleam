//// A model may cost nothing only at an address of one's own.

import gleam/list
import model_providers

pub fn a_computer_or_network_of_ones_own_is_own_test() -> Nil {
  [
    "http://localhost:11434/v1", "http://127.0.0.1:11434/v1",
    "http://host.docker.internal:11434/v1", "http://ollama:11434/v1",
    "http://10.1.2.3/v1", "http://172.16.0.9/v1", "http://172.31.0.9/v1",
    "http://192.168.1.10:8000/v1", "http://100.100.0.1/v1",
    "http://[::1]:8000/v1", "http://[fd12:3456::1]/v1", "http://gpu.local/v1",
    "http://vllm.models.svc.cluster.local:8000/v1",
    "https://models.corp.internal/v1", "http://box.lan./v1",
    "http://10.255.255.255/v1", "http://GPU.local/v1", "http://my_box:8000/v1",
    "http://[fc00::1]/v1", "http://[fe80::1]/v1", "http://litellm:4000/v1",
    "http://provider/v1", "http://vllm-1/v1", "http://s3/v1", "http://ai.lan/v1",
  ]
  |> list.each(fn(url) {
    assert #(url, model_providers.own_endpoint(url)) == #(url, True)
  })
}

pub fn a_public_address_is_not_own_test() -> Nil {
  [
    "https://api.openai.com/v1", "https://openrouter.ai/api/v1",
    "https://api.anthropic.com/v1", "https://llm.example.com/v1",
    "http://172.32.0.1/v1", "http://100.128.0.1/v1", "http://8.8.8.8/v1",
    "http://10.example.com/v1", "http://[2001:db8::1]/v1",
    "http://localhost.example.com/v1", "not an address", "",
    // Other spellings of an IPv4 address, which may be a public one.
    "http://134744072/v1", "http://0x08080808/v1", "http://010.1.1.1/v1",
    "http://10.999.0.1/v1", "http://8.8/v1",
    // Names that a client may read as a public one.
    "http://example%2ecom/v1", "http://example。com/v1", "http://ai./v1",
    "http://user@localhost:11434/v1", "http://[fc::1]/v1", "http://[fd::1]/v1",
    // Country codes and internationalized names may be top-level domains.
    "http://ai/v1", "http://TO/v1", "http://ai./v1", "http://xn--p1ai/v1",
    "http://XN--P1AI./v1",
  ]
  |> list.each(fn(url) {
    assert #(url, model_providers.own_endpoint(url)) == #(url, False)
  })
}
