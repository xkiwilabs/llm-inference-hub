"""LiteLLM callback: adds Deprecation/Sunset headers to responses for the retired small/large model names.

Registered in config.yaml as `callbacks: hub_hooks.proxy_handler_instance`; this directory is mounted at /app/hub.
Never alters the response body and never fails a request. LiteLLM 1.82.6 runs this hook on the OpenAI and
Anthropic routes (streaming included) but not on the Gemini /v1beta route — see docs/02-client-connection.md.
"""
import logging
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from litellm.integrations.custom_logger import CustomLogger  # noqa: E402

import hub_deprecation  # noqa: E402

log = logging.getLogger("hub_hooks")
ALIASES = hub_deprecation.load_aliases(os.path.join(os.path.dirname(os.path.abspath(__file__)), "legacy-aliases.json"))


class HubDeprecationHeaders(CustomLogger):
    async def async_post_call_response_headers_hook(self, data, user_api_key_dict, response, request_headers=None):
        try:
            return hub_deprecation.headers_for_request(data.get("model"), ALIASES) or None
        except Exception:  # never let the plugin break a request
            log.exception("hub_hooks: could not build deprecation headers")
            return None


proxy_handler_instance = HubDeprecationHeaders()
