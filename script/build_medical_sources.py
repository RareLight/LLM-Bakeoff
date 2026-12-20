"""Regenerate scorer-only source suggestions from the two maintained project inputs."""
import hashlib
import json
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
catalog = json.loads((root / "NativeApp/Resources/catalog.json").read_text(encoding="utf-8"))
medical = next(s["questions"] for s in catalog if s["name"] == "medical")
prompts = {q["id"]: q["text"] for q in medical}
cases = {}
sources = []
for line in (root / "docs/MEDICAL.md").read_text(encoding="utf-8").splitlines():
    if not line.startswith("|") or "https://" not in line:
        continue
    urls = re.findall(r"\((https://[^)]+)\)", line)
    if not urls:
        raise ValueError(line)
    for url in urls:
        if url not in sources:
            sources.append(url)
    for first, last in re.findall(r"\bm(\d+)(?:–m(\d+))?", line.split("https://")[0]):
        for n in range(int(first), int(last or first) + 1):
            key = f"m{n}"
            digest = hashlib.sha256(prompts[key].encode()).hexdigest()
            entry = cases.setdefault(key, dict(digest=digest, links=[]))
            entry["links"] = sorted(set(entry["links"]).union(sources.index(url) for url in urls))
output = root / "NativeApp/LLMBakeoff/medical-sources.json"
output.write_text(json.dumps(dict(sources=sources, cases=cases), indent=2) + "\n", encoding="utf-8")
