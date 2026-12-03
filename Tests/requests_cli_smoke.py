#!/usr/bin/env python3
"""Exercise local discovery, request capture and settings through separate CLI runs."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

exe = Path(os.environ.get("KEYLIGHT_TEST_EXECUTABLE", Path(__file__).resolve().parents[1] / "dist/Keylight.app/Contents/MacOS/Keylight"))
with tempfile.TemporaryDirectory(prefix="keylight-request-cli-") as temporary:
    root = Path(temporary)
    workspace = root / "Projects"
    checkout = workspace / "X-Fixture"
    checkout.mkdir(parents=True)
    env = dict(os.environ, KEYLIGHT_CONFIG=str(root / "settings/config.json"))

    def run(*args, expected=0):
        result = subprocess.run([str(exe), *args], env=env, capture_output=True, text=True, timeout=20)
        assert result.returncode == expected, (args, result.stdout, result.stderr)
        return result.stdout

    run("config", "requests", "directories", str(checkout))
    run("config", "requests", "queue", str(root / "Queue"))
    assert "1 local projects found" in run("projects", "refresh")
    project_id, name, category, path = run("projects", "list", "fixture").strip().split("\t")
    assert name == "X-Fixture" and category == "local"
    assert Path(path).resolve() == checkout.resolve()
    other = workspace / "Other"
    other.mkdir()
    run("config", "requests", "directories", str(checkout), str(other))
    assert len(run("projects", "list").splitlines()) == 2
    text = "  修正搜尋 🧩\n保留換行。\n"
    receipt = json.loads(run("request", "add", "--project", project_id, text))
    saved = Path(receipt["file"]).read_text()
    assert saved.endswith(text) and f'project_id: "{project_id}"' in saved
    assert 'model: "gpt-6.1-terra"' in saved and 'reasoning_effort: "high"' in saved
    assert 'permission_profile: "Development"' in saved
    entries = json.loads(run("request", "list", project_id))
    assert len(entries) == 1 and entries[0]["file"] == receipt["file"]
    assert Path(receipt["file"]).name.startswith("request-")
    appended = json.loads(run("request", "append", receipt["file"], "Append this detail"))
    assert appended == receipt and Path(receipt["file"]).read_text().endswith(text + "\n\nAppend this detail")
    inbox = json.loads(run("request", "add", "Inbox request"))
    assert "project_path: null" in Path(inbox["file"]).read_text()
    run("request", "add", "--project", "missing", "do not save", expected=1)
    run("request", "add", " \n", expected=1)
    assert len(list((root / "Queue").glob("*/request.md"))) == 1
    assert len(list((root / "Queue").glob("*/request-*.md"))) == 1
    before = run("config", "show")
    run("config", "requests", "effort", "invalid", expected=1)
    run("config", "requests", "wrong-field", "invalid", expected=1)
    assert run("config", "show") == before
    run("config", "requests", "directories")
    assert run("projects", "list") == ""
    run("request", "add", "--project", project_id, "outside scope", expected=1)
    print("PASS: CLI local directory discovery and capture, receipts, project scope and invalid settings")
