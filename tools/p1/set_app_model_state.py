#!/usr/bin/env python3
"""Rewrite the DSH Mobile runtime SharedPreferences for a switch test.

Usage:
  python tools/p1/set_app_model_state.py <input.xml> <output.xml> \
      --preset mockB --base-url http://10.0.2.2:18080/v1 --model model-b \
      [--key key-provider-B-BBB222] [--name MockB] [--clear-key]
"""
from __future__ import annotations

import argparse
import html
import json
import re
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("source")
parser.add_argument("target")
parser.add_argument("--preset", required=True)
parser.add_argument("--base-url", required=True)
parser.add_argument("--model", required=True)
parser.add_argument("--key", default="")
parser.add_argument("--name", default="Test Model")
parser.add_argument("--clear-key", action="store_true")
args = parser.parse_args()

text = Path(args.source).read_text(encoding="utf-8")
if "<map />" in text:
    text = text.replace("<map />", "<map>\n</map>")
match = re.search(r'<string name="model_config">([^<]*)</string>', text)
if match:
    config = json.loads(html.unescape(match.group(1)))
else:
    config = {}
config.update(
    {
        "preset": args.preset,
        "baseURL": args.base_url,
        "model": args.model,
        "name": args.name,
        "api": "openai-completions",
        "models": [args.model],
        "modelsSource": "provider",
        "vision": False,
        "reuseModelKeyForSearch": False,
    }
)
for key in ("contextWindow", "maxTokens", "providerId"):
    config.pop(key, None)
encoded = html.escape(
    json.dumps(config, ensure_ascii=False, separators=(",", ":")).replace("/", "\\/"),
    quote=True,
)

key_value = "" if args.clear_key else args.key
if re.search(r'<string name="model_api_key">', text):
    text = re.sub(
        r'(<string name="model_api_key">)[^<]*(</string>)',
        rf"\g<1>{html.escape(key_value)}\g<2>",
        text,
    )
else:
    text = text.replace(
        "</map>",
        f'    <string name="model_api_key">{html.escape(key_value)}</string>\n</map>',
    )
if re.search(r'<string name="deepseek_search_api_key">', text):
    text = re.sub(
        r'(<string name="deepseek_search_api_key">)[^<]*(</string>)',
        "<string name=\"deepseek_search_api_key\"></string>",
        text,
    )
config_entry = f'    <string name="model_config">{encoded}</string>'
if match:
    text = text[: match.start(0)] + config_entry + text[match.end(0):]
else:
    text = text.replace("</map>", f"{config_entry}\n</map>", 1)
Path(args.target).write_text(text, encoding="utf-8", newline="\n")
print(
    "wrote",
    args.target,
    "preset=",
    args.preset,
    "model=",
    args.model,
    "key=",
    "none" if args.clear_key or not args.key else "set",
)
