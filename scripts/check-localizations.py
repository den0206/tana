#!/usr/bin/env python3
"""Check Japanese coverage and interpolation types in both string catalogs."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parent.parent
catalogs = [root / "app/AgentSweep/Localizable.xcstrings",
            root / "app/AgentSweepCore/Sources/AgentSweepCore/Resources/Localizable.xcstrings"]


def arguments(text):
    result = {}
    for index, match in enumerate(re.finditer(r"%(?:(\d+)\$)?(lld|@)", text), 1):
        position = int(match[1] or index)
        assert position not in result, f"Duplicate argument {position}: {text}"
        result[position] = match[2]
    return result


count = 0
for path in catalogs:
    catalog = json.loads(path.read_text())
    assert catalog["sourceLanguage"] == "en", path
    for key, entry in catalog["strings"].items():
        unit = entry["localizations"]["ja"]["stringUnit"]
        assert unit["state"] == "translated" and unit["value"], (path, key)
        assert arguments(key) == arguments(unit["value"]), (path, key)
        count += 1
print(f"PASS: {count} Japanese translations; interpolation types and positions match.")
