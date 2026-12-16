"""Checks every SKILL.md against the Agent Skills specification and that the files it names exist."""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
problems = []

for skill in sorted(ROOT.glob("skills/*/SKILL.md")):
    text = skill.read_text(encoding="utf-8")
    where = skill.relative_to(ROOT)
    match = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not match:
        problems.append(f"{where}: no front matter")
        continue
    fields = dict(re.findall(r"^([a-z-]+): (.*)$", match.group(1), re.M))
    name, description = fields.get("name", ""), fields.get("description", "")
    if name != skill.parent.name:
        problems.append(f"{where}: name is {name!r}, the folder is {skill.parent.name!r}")
    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or len(name) > 64:
        problems.append(f"{where}: {name!r} is not a valid skill name")
    if not 1 <= len(description) <= 1024:
        problems.append(f"{where}: the description is {len(description)} characters; the limit is 1024")
    if len(text.splitlines()) > 500:
        problems.append(f"{where}: over 500 lines; move detail into references/")
    named = set(re.findall(r"(?:references|scripts|assets)/[A-Za-z0-9_./-]*[A-Za-z0-9_-]", text))
    for path in sorted(named):
        if not (skill.parent / path).exists():
            problems.append(f"{where}: names {path}, which does not exist")

print("\n".join(problems) or "skills: ok")
sys.exit(bool(problems))
