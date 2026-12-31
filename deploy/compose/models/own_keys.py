# Where a request may say its provider is. LiteLLM fills a key that a request
# does not bring from its environment, so an address of the request's own is
# taken only with a key of its own, or for an Azure host, which the hub asks
# with the identity that LiteLLM runs with.
import re

from fastapi import HTTPException
from litellm.integrations.custom_logger import CustomLogger

# The hosts that packages/models/src/models/providers/domain.gleam takes.
AZURE = re.compile(
    r"https://[A-Za-z0-9.-]+\."
    r"(openai|cognitiveservices|services\.ai)\.azure\.(com|us|cn)"
    r"(:[0-9]+)?(/[A-Za-z0-9._~%/-]*)?"
)
# Each can carry an address of its own past the rule; the hub sends none.
NESTED = (
    "fallbacks",
    "context_window_fallbacks",
    "content_policy_fallbacks",
    "router_settings_override",
)


def refused(data):
    if any(data.get(name) for name in NESTED):
        return "fallbacks are not taken from a request"
    address = data.get("api_base") or data.get("base_url")
    if not address:
        return None
    if data.get("custom_llm_provider"):
        return "a provider is not chosen beside an address"
    model = str(data.get("model", ""))
    if model.startswith("kumonren/azure/") and AZURE.fullmatch(str(address)):
        return None
    key = data.get("api_key")
    own = isinstance(key, str) and key.strip() != ""
    if model.startswith(("kumonren/openai/", "kumonren/azure/")) and own:
        return None
    return "an address is taken only with a key of its own"


class OwnKeys(CustomLogger):
    async def async_pre_call_hook(self, user_api_key_dict, cache, data, call_type):
        reason = refused(data)
        if reason:
            raise HTTPException(status_code=400, detail={"error": reason})
        return data


instance = OwnKeys()
