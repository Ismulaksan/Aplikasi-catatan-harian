from __future__ import annotations

import json
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Dict, List, Optional, Protocol

from ..config import Settings


@dataclass(frozen=True)
class ModelCompletion:
    reply: str
    provider: str
    model: str
    is_fallback: bool = False


class AIModelProvider(Protocol):
    name: str

    def is_configured(self) -> bool: ...
    def complete(self, system_prompt: str, user_message: str) -> ModelCompletion: ...


class OpenAIProvider:
    name = "openai"

    def __init__(self, api_key: str, model: str):
        self._api_key = api_key
        self._model = model

    def is_configured(self) -> bool:
        return bool(self._api_key)

    def complete(self, system_prompt: str, user_message: str) -> ModelCompletion:
        payload = json.dumps({
            "model": self._model,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_message},
            ],
            "temperature": 0.3,
        }).encode("utf-8")
        req = urllib.request.Request(
            "https://api.openai.com/v1/chat/completions",
            data=payload,
            headers={
                "Authorization": f"Bearer {self._api_key}",
                "Content-Type": "application/json",
            },
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=25) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        text = data["choices"][0]["message"]["content"].strip()
        return ModelCompletion(reply=text, provider=self.name, model=self._model)


class AnthropicProvider:
    name = "anthropic"

    def __init__(self, api_key: str, model: str):
        self._api_key = api_key
        self._model = model

    def is_configured(self) -> bool:
        return bool(self._api_key)

    def complete(self, system_prompt: str, user_message: str) -> ModelCompletion:
        payload = json.dumps({
            "model": self._model,
            "max_tokens": 1024,
            "system": system_prompt,
            "messages": [{"role": "user", "content": user_message}],
        }).encode("utf-8")
        req = urllib.request.Request(
            "https://api.anthropic.com/v1/messages",
            data=payload,
            headers={
                "x-api-key": self._api_key,
                "anthropic-version": "2023-06-01",
                "Content-Type": "application/json",
            },
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=25) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        text = "".join(b.get("text", "") for b in data.get("content", []) if b.get("type") == "text").strip()
        return ModelCompletion(reply=text, provider=self.name, model=self._model)


class GeminiProvider:
    name = "gemini"

    def __init__(self, api_key: str, model: str):
        self._api_key = api_key
        self._model = model

    def is_configured(self) -> bool:
        return bool(self._api_key)

    def complete(self, system_prompt: str, user_message: str) -> ModelCompletion:
        url = f"https://generativelanguage.googleapis.com/v1beta/models/{self._model}:generateContent?key={self._api_key}"
        payload = json.dumps({
            "system_instruction": {"parts": [{"text": system_prompt}]},
            "contents": [{"role": "user", "parts": [{"text": user_message}]}],
        }).encode("utf-8")
        req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=25) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        parts = data["candidates"][0]["content"]["parts"]
        text = "".join(p.get("text", "") for p in parts).strip()
        return ModelCompletion(reply=text, provider=self.name, model=self._model)


class ModelGateway:
    """
    Modular multi-provider AI gateway (spec §23.2 & §23.3).
    Never locks to one vendor and transparently falls back if no external provider key is configured.
    """

    def __init__(self, settings: Settings):
        self.default_preference = settings.default_ai_provider
        self._providers: Dict[str, AIModelProvider] = {
            "openai": OpenAIProvider(settings.openai_api_key, settings.openai_model),
            "anthropic": AnthropicProvider(settings.anthropic_api_key, settings.anthropic_model),
            "gemini": GeminiProvider(settings.gemini_api_key, settings.gemini_model),
        }

    def available_providers(self) -> List[str]:
        return [name for name, p in self._providers.items() if p.is_configured()]

    def complete(
        self,
        system_prompt: str,
        user_message: str,
        grounded_fallback: str,
        preferred_provider: Optional[str] = None,
    ) -> ModelCompletion:
        order: List[str] = []
        choice = preferred_provider or self.default_preference
        if choice in self._providers:
            order.append(choice)
        for name in ("gemini", "anthropic", "openai"):
            if name not in order:
                order.append(name)

        for name in order:
            provider = self._providers[name]
            if not provider.is_configured():
                continue
            try:
                return provider.complete(system_prompt, user_message)
            except (urllib.error.URLError, KeyError, ValueError, TimeoutError):
                continue

        # Honest transparent fallback — NEVER claims an unconfigured external model responded.
        return ModelCompletion(
            reply=grounded_fallback,
            provider="local_grounded_fallback",
            model="deterministic-v1",
            is_fallback=True,
        )
