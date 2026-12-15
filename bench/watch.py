"""Run an immediate nameless hook after each shell write, idle and with twelve busy processes.

python3 bench/watch.py BINARY
Use a disposable HOME and XDG_STATE_HOME. The page lives only in a temporary directory.
"""

from contextlib import ExitStack
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import threading


def child(stack, argv, **kwargs):
    process = stack.enter_context(subprocess.Popen(argv, **kwargs))
    stack.callback(process.terminate)
    return process


def exercise(binary, root, count, workers):
    def hook(event, turn):
        request = dict(cwd=str(root), session_id=root.name, tool_use_id=str(turn),
                       hook_event_name=event, tool_name="Bash", tool_input={"command": "build"})
        args = [binary, "agent", "hook", "--harness", "claude"]
        if event == "PreToolUse":
            args.append("--pre")
        return subprocess.run(args, cwd=root, input=json.dumps(request), capture_output=True,
                              text=True, timeout=15, check=True).stdout

    (root / "lfm.json").write_text('{"title":"Test","language":"en","url":"https://example.com/"}')
    page = root / "page.html"
    page.write_text("<main>Hello</main>")
    with ExitStack() as stack:
        dev = child(stack, [binary, "dev", "--port", "0"], cwd=root, stdout=subprocess.PIPE)
        assert select.select([dev.stdout], [], [], 60)[0], "dev startup timed out"
        header = dev.stdout.readline()
        assert b"events + cookies" in header, header
        # Drain the terminal log so a full pipe cannot delay the server.
        reader = threading.Thread(target=dev.stdout.read, daemon=True)
        reader.start()
        busy = [child(stack, ["yes"], stdout=subprocess.DEVNULL) for _ in range(workers)]
        for turn in range(count):
            assert dev.poll() is None and (root / ".lfm/dev.sock").exists()
            hook("PreToolUse", turn)
            token = f"missing{turn:04d}x"
            page.write_text("<main>{{ " + token + " }}</main>")
            answer = hook("PostToolUse", turn)
            assert token in answer, (turn, answer)
            assert "cookie-" not in answer and not list((root / ".lfm").glob("cookie-*"))
        assert all(p.poll() is None for p in busy)
        print(f"{count} immediate answers with {workers} busy processes, load {os.getloadavg()[0]:.1f}")


if __name__ == "__main__":
    for size in (0, 12):
        with tempfile.TemporaryDirectory(prefix="lfm-shell-") as directory:
            exercise(Path(sys.argv[1]).resolve(), Path(directory).resolve(), 200, size)
