"""Behavior test for IpcFramework, both sides: the real ipc.lua, in the fake
game test-ipc-game.lua under LuaJIT, against the real ipc_client.py. Needs
no live game. Run it from Mods/: python3 LiveGame/test-ipc.py"""

import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.dont_write_bytecode = True
MODS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(MODS / "IpcFramework" / "HostOnly"))

from ipc_client import Channel, RpcClient, RpcError  # noqa: E402

scratch = Path(tempfile.mkdtemp())
game_mods = scratch / "mods"
mod_dir = game_mods / "DevBundle" / "EchoMod"
mod_dir.mkdir(parents=True)
log_path = scratch / "NecroDancer.log"
log_path.touch()
control = scratch / "control"
control.mkdir()
game = None


def fail(message):
    print(f"FAIL: {message}", file=sys.stderr)
    print(log_path.read_text(), file=sys.stderr)
    sys.exit(1)


def wait_for_log(text, timeout=5):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if text in log_path.read_text():
            return
        time.sleep(0.05)
    fail(f"the log never showed {text!r}")


def start_game():
    global game
    loads = log_path.read_text().count("[Echo] loaded")
    game = subprocess.Popen(
        ["luajit", str(MODS / "LiveGame" / "test-ipc-game.lua"), str(MODS), str(game_mods), str(log_path), str(control)]
    )
    deadline = time.monotonic() + 5
    while log_path.read_text().count("[Echo] loaded") <= loads:
        if time.monotonic() > deadline or game.poll() is not None:
            fail("the fake game did not load")
        time.sleep(0.05)


def stop_game():
    (control / "quit").touch()
    game.wait(timeout=5)


def client(kind=RpcClient, name="echo", **options):
    return kind(mod_dir, name, log_path, heartbeat=0.2, stall=0, **options)


def expect_error(call, text):
    try:
        call.result(timeout=5)
    except RpcError as error:
        if text not in str(error):
            fail(f"the error {error!r} does not say {text!r}")
        return
    fail(f"a call that should fail with {text!r} succeeded")


start_game()
try:
    # A call's params come back as its result, newlines, backslashes and
    # bytes past ASCII included.
    params = {"text": "a\nb\\c\r é \"q\" 'q'", "list": [1, 2.5, "x"], "nested": {"t": True, "f": False}}
    with client() as rpc:
        result = rpc.call("echo", params).result(timeout=5)
        if result != params:
            fail(f"echo returned {result!r}")

        # Notifications reach on_event in order, before the result.
        events = []
        result = rpc.call("notify", on_event=lambda event, data: events.append((event, data))).result(timeout=5)
        if events != [("tick", 1), ("tick", 2)] or result != "done":
            fail(f"notify gave {events!r} then {result!r}")

        expect_error(rpc.call("fail"), "deliberate")
        expect_error(rpc.call("missing"), "unknown procedure missing")
        session = rpc.session
    # Leaving the client closes its session.
    wait_for_log(f"[Echo] echo closed {session} closed")

    # A text channel answers with text.
    with client(Channel, "raw") as raw:
        raw.send("hi\nthere")
        reply = raw.receive(timeout=5)
        if reply != "got hi\nthere":
            fail(f"the raw channel answered {reply!r}")

    # A client that dies, heartbeat and all, loses its session after the
    # timeout, and the mod drops what that session sends later.
    rpc = client().__enter__()
    rpc.call("echo").result(timeout=5)
    rpc._stop.set()
    rpc._beats.join()
    wait_for_log(f"[Echo] echo closed {rpc.session} lost", timeout=4)
    try:
        rpc.call("echo").result(timeout=1.5)
        fail("a lost session's call was answered")
    except TimeoutError:
        pass

    # A message whose line arrives in two writes is read once, whole.
    with client() as rpc:
        append = rpc._append

        def split_append(line):
            with open(rpc._in_path, "a") as channel:
                channel.write(line[:10])
            time.sleep(0.5)
            append(line[10:])

        rpc._append = split_append
        result = rpc.call("echo", {"whole": "line"}).result(timeout=5)
        rpc._append = append
        # Time for a repeated answer to reach the log.
        time.sleep(0.5)
        if result != {"whole": "line"}:
            fail(f"a split line gave {result!r}")
        if log_path.read_text().count(f"[Ipc] echo {rpc.session} ") != 1:
            fail("a split line was answered more than once")

    # A call still open when the mod reloads runs again after a restart
    # notification, and is answered once.
    with client() as rpc:
        events = []
        call = rpc.call("later", {"seconds": 1}, on_event=lambda event, data: events.append(event))
        time.sleep(0.3)
        (control / "reload").touch()
        if call.result(timeout=5) != "late" or events != ["restart"]:
            fail(f"a call open across a reload gave events {events!r}")
        # The reload neither repeats nor loses a message.
        if rpc.call("echo", {"after": "reload"}).result(timeout=5) != {"after": "reload"}:
            fail("a call after the reload failed")

    # A reinstall deletes the channel's files; the next client starts over.
    (mod_dir / "ipc-echo-in.txt").unlink()
    (mod_dir / "ipc-echo-heartbeat.txt").unlink()
    with client() as rpc:
        if rpc.call("echo", {"after": "reinstall"}).result(timeout=5) != {"after": "reinstall"}:
            fail("a call after a reinstall failed")

    # A game that starts with a call in the file skips it when its session's
    # heartbeat never changes; the check for that follows the next case, so
    # it covers that case's game start too.
    stop_game()
    (mod_dir / "ipc-echo-heartbeat.txt").write_text("stale-1 7\n")
    with open(mod_dir / "ipc-echo-in.txt", "a") as channel:
        channel.write('stale-1 msg {"call":1,"proc":"echo","params":{}}\n')
    start_game()
    with client() as rpc:
        if rpc.call("echo", {"fresh": True}).result(timeout=5) != {"fresh": True}:
            fail("a call after a game start failed")

    # A call sent before the game starts runs once the game sees its
    # session's heartbeat change.
    stop_game()
    with client() as rpc:
        early = rpc.call("echo", {"early": True})
        start_game()
        if early.result(timeout=5) != {"early": True}:
            fail("a call sent before a game start did not run")
    if "[Ipc] echo stale-1 " in log_path.read_text():
        fail("a game start ran a call from before it")
finally:
    if game and game.poll() is None:
        stop_game()

if threading.active_count() > 1:
    fail("a heartbeat thread outlived its client")
shutil.rmtree(scratch)
print("ipc test passed")
