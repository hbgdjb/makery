#!/usr/bin/env python3
"""Rewrite the DSH Mobile `dsh_runtime.xml` model_config for a test route.

Usage:
  python tools/p1/set_app_model_prefs.py <input.xml> <output.xml> --base-url ... --model ... [--key ...] [--name ...]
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
parser.add_argument("--base-url", required=True)
parser.add_argument("--model", required=True)
parser.add_argument("--key", default="")
parser.add_argument("--name", default="Test Model")
args = parser.parse_args()

text = Path(args.source).read_text(encoding="utf-8")
match = re.search(r'<string name="model_config">([^<]*)</string>', text)
if not match:
    raise SystemExit("model_config not found")
config = json.loads(html.unescape(match.group(1)))
config["baseURL"] = args.base_url
config["model"] = args.model
config["name"] = args.name
config["preset"] = args.model
config["models"] = [args.model]
config["modelsSource"] = "provider"
config.pop("contextWindow", None)
config.pop("maxTokens", None)
encoded = html.escape(json.dumps(config, ensure_ascii=False).replace("/", "\\/"), quote=True)
text = text[: match.start(1)] + encoded + text[match.end(1) :]
if args.key:
    text = re.sub(r'(<string name="model_api_key">)[^<]*(</string>)', rf"\g<1>{html.escape(args.key)}\g<2>", text)
Path(args.target).write_text(text, encoding="utf-8", newline="\n")
print("wrote", args.target)
