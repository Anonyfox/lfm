"""Replay concurrent Claude edits on a disposable copy of a site.

python3 bench/sessions.py BINARY SITE PAGE PAGE PAGE PAGE PAGE
Name five built page folders relative to SITE, each error-free with a </main>.
The copy lives under TMPDIR. Set HOME and XDG_STATE_HOME to test folders.
"""

import concurrent.futures
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import threading
import time


def exercise(binary, root, names):
    files = [root / name / "page.html" for name in names]
    for path in files:
        if not path.resolve().is_relative_to(root):
            raise ValueError(f"{path} leaves the disposable site")
    original = [path.read_bytes() for path in files]
    if any(b"</main>" not in body for body in original):
        raise ValueError("Choose pages with a </main> in each template")
    socket = root / ".lfm/dev.sock"

    def run(*args, payload=None):
        return subprocess.run(
            [binary, *args], cwd=root, input=json.dumps(payload) if payload else "",
            text=True, capture_output=True, timeout=60, check=True,
        ).stdout

    def hook(i, event, turn):
        assert dev.poll() is None and socket.exists()
        payload = dict(cwd=str(root), session_id=f"{root.name}-{count}-{i}", hook_event_name=event)
        if event.endswith("ToolUse"):
            payload.update(tool_name="Edit", tool_use_id=str(turn),
                           tool_input={"file_path": str(files[i])})
        flags = {"PreToolUse": ["--pre"], "Stop": ["--stop"]}.get(event, [])
        raw = run("agent", "hook", "--harness", "claude", *flags, payload=payload)
        result = json.loads(raw) if raw else {}
        if event == "Stop" and result:
            assert result["decision"] == "block", result
        text = result.get("reason") or result.get("hookSpecificOutput", {}).get("additionalContext", "")
        for j, name in enumerate(names):
            if i != j:
                assert f"agent{j}.invalid" not in text, (i, text)
                assert f"{name}/page.html" not in text and f"frames/{name}/" not in text, (i, text)
        return text

    def check(turn, broken):
        # All windows overlap. No post-tool request can predate any save.
        barrier = threading.Barrier(count, timeout=20)

        def edit(i):
            assert not hook(i, "PreToolUse", turn)
            barrier.wait()
            body = original[i]
            if i in broken:
                link = f'<a href="https://agent{i}.invalid/{turn}">Check {i}</a>\n'
                body = body.replace(b"</main>", link.encode() + b"</main>", 1)
            start = time.monotonic()
            files[i].write_bytes(body)
            barrier.wait()
            reply = hook(i, "PostToolUse", turn)
            return reply, round(1000 * (time.monotonic() - start))

        replies = list(pool.map(edit, range(count)))
        gates = list(pool.map(lambda i: hook(i, "Stop", turn), range(count)))
        for i, (reply, _) in enumerate(replies):
            if i in broken:
                link = f"agent{i}.invalid/{turn}"
                assert link in reply and link in gates[i], (i, reply, gates[i])
            else:
                assert not gates[i] and "error links.declared" not in reply, (i, reply, gates[i])
        assert not any(pool.map(lambda i: hook(i, "Stop", turn), range(count)))
        print(count, "sessions,", len(broken), "blocked, save to answer (ms)", [t for _, t in replies])

    dev = subprocess.Popen([binary, "dev", "--port", "0"], cwd=root, stdout=subprocess.PIPE)
    try:
        if not select.select([dev.stdout], [], [], 120)[0]:
            raise TimeoutError("dev startup")
        header = dev.stdout.readline()
        assert b"compiled in" in header, header
        assert not (root / ".lfm/frames").exists()
        for count in (2, 5):
            with concurrent.futures.ThreadPoolExecutor(count) as pool:
                check(1, range(count))
                check(2, range(1, count))
                check(3, [])
                list(pool.map(lambda i: hook(i, "SessionEnd", 4), range(count)))
    finally:
        if dev.poll() is None:
            dev.terminate()
            try:
                dev.wait(timeout=45)
            except subprocess.TimeoutExpired:
                dev.kill()
                dev.wait()
        if socket.exists():
            run("dev", "--stop")
        assert not socket.exists() and not (root / ".lfm/frames").exists()


if __name__ == "__main__":
    if len(sys.argv) != 8 or not __debug__:
        sys.exit(__doc__)
    executable, site, *pages = sys.argv[1:]
    if (Path(site) / ".lfm/dev.sock").exists():
        sys.exit("Stop dev on the source site first.")
    with tempfile.TemporaryDirectory(prefix="site-sessions-") as directory:
        copy = Path(directory).resolve()
        flags = "-cR" if sys.platform == "darwin" else "-a"
        subprocess.run(["cp", flags, str(Path(site).resolve()) + "/.", copy], check=True)
        exercise(Path(executable).resolve(), copy, pages)
