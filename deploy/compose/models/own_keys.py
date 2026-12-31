# What a request may say about where it goes. LiteLLM fills a key that a request
# does not bring from its environment, so a request never names its provider or
# a part of a host that no rule checks, and an address of its own is taken only
# with a key of its own, or for an Azure host, which the hub asks with the
# identity that LiteLLM runs with.
import base64
import os
import re
from urllib.parse import parse_qs, urlsplit

from fastapi import HTTPException
from litellm.integrations.custom_logger import CustomLogger

# The hosts that packages/models/src/models/providers/domain.gleam takes.
AZURE = re.compile(
    r"https://[a-z0-9.-]+\."
    r"(openai|cognitiveservices|services\.ai)\.azure\.(com|us|cn)"
    r"(:[0-9]+)?(/[a-z0-9._~%/-]*)?",
    re.IGNORECASE,
)
# With one of these LiteLLM would send it to an Azure host of the request.
AZURE_KEYS = (
    "AZURE_API_KEY",
    "AZURE_OPENAI_API_KEY",
    "AZURE_AI_API_KEY",
    "AZURE_AD_TOKEN",
)
# The providers that the hub asks by the name kumonren/PROVIDER/MODEL.
HUB = tuple(
    f"kumonren/{name}/"
    for name in ("openai", "anthropic", "gemini", "bedrock", "azure", "vertex_ai")
)
# Each can carry an address or a provider past the rules; the hub sends none.
NEVER = (
    "account_id",
    # A second name of api_base, which alone is looked at.
    "base_url",
    "extra_body",
    "fallbacks",
    "context_window_fallbacks",
    "content_policy_fallbacks",
    "router_settings_override",
)
# These become a part of a host.
PLACE = re.compile(r"[a-z0-9-]+")
PROJECT = re.compile(r"[a-z0-9.:-]+")
PLACES = {
    "aws_region_name": PLACE,
    "region_name": PLACE,
    "watsonx_region_name": PLACE,
    "s3_region_name": PLACE,
    "vertex_location": PLACE,
    "vertex_ai_location": PLACE,
    "vertex_project": PROJECT,
    "vertex_ai_project": PROJECT,
}
# Here LiteLLM reads the provider from the id of the video and sets it itself.
BY_ID = ("avideo_status", "avideo_content", "avideo_remix", "avideo_edit", "avideo_extension")


def of_id(video_id):
    text = str(video_id).removeprefix("video_")
    try:
        named = base64.b64decode(text + "=" * (-len(text) % 4)).decode()
    except ValueError:
        return "openai"
    found = re.match(r"litellm:custom_llm_provider:([^;]*);", named)
    return (found and found.group(1)) or "openai"


def names_provider(data, call_type):
    sent = data.get("proxy_server_request") or {}
    if "custom-llm-provider" in {name.lower() for name in sent.get("headers") or {}}:
        return True
    if "custom_llm_provider" in parse_qs(urlsplit(str(sent.get("url", ""))).query, True):
        return True
    named = data.get("custom_llm_provider")
    if named is None:
        return False
    return call_type not in BY_ID or named != of_id(data.get("video_id"))


def refused(data, call_type):
    if names_provider(data, call_type):
        return "a provider is not chosen by a request"
    for name in NEVER:
        if data.get(name):
            return f"{name} is not taken from a request"
    for name, form in PLACES.items():
        value = data.get(name)
        if value not in (None, "") and not (
            isinstance(value, str) and form.fullmatch(value)
        ):
            return f"{name} is not a name of a place"
    model = str(data.get("model", ""))
    # The id of a video names the whole wildcard, and LiteLLM keeps its provider.
    by_name = call_type not in BY_ID
    if by_name and model.startswith("kumonren/") and not model.startswith(HUB):
        return "this provider is not asked through a request"
    address = data.get("api_base")
    if not address:
        return None
    key = data.get("api_key")
    if isinstance(key, str) and key.strip() != "":
        if model.startswith(("kumonren/openai/", "kumonren/azure/")):
            return None
    elif (
        model.startswith("kumonren/azure/")
        and AZURE.fullmatch(str(address))
        and not any(os.environ.get(name) for name in AZURE_KEYS)
    ):
        return None
    return "an address is taken only with a key of its own"


class OwnKeys(CustomLogger):
    async def async_pre_call_hook(self, user_api_key_dict, cache, data, call_type):
        reason = refused(data, str(call_type))
        if reason:
            raise HTTPException(status_code=400, detail={"error": reason})
        return data


instance = OwnKeys()
