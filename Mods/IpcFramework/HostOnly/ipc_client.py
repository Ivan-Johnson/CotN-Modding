"""The client side of IpcFramework: talks to a channel that a mod opened with
ipc.lua's open() (Channel) or rpc() (RpcClient). ipc.lua's header describes
the files and log lines; this module writes the one and reads the other.
"""

import base64
import json
import os
import re
import threading
import time
from pathlib import Path


class GameNotResponding(Exception):
    """The game's log has not grown for the stall limit."""


class RpcError(Exception):
    """A procedure failed, or the mod could not run it."""


class LogReader:
    """Reads the lines the game adds to its log, from `offset` (default: its
    end now). Notes when the log last grew, for a stall check."""

    def __init__(self, path, offset=None):
        self.path = Path(path)
        self.offset = self.path.stat().st_size if offset is None else offset
        self.grew_at = time.monotonic()
        self._partial = b""

    def read_lines(self):
        size = self.path.stat().st_size
        if size < self.offset:
            # The game restarted, and began a new log.
            self.offset = 0
            self._partial = b""
        if size == self.offset:
            return []
        with open(self.path, "rb") as log:
            log.seek(self.offset)
            data = log.read(size - self.offset)
        self.offset += len(data)
        self.grew_at = time.monotonic()
        *lines, self._partial = (self._partial + data).split(b"\n")
        return [line.rstrip(b"\r").decode("utf-8", "replace") for line in lines]


class Channel:
    """One session on the channel `name` of the mod installed at `mod_dir`.
    Use it as a context manager: entering starts the session and its
    heartbeat; leaving sends close and stops the heartbeat. A process that
    dies without leaving stops the heartbeat with it, and the mod ends the
    session after its heartbeat timeout.

    receive() and RpcClient pass every other new log line to `on_line`, so a
    caller can show the game's output as it comes. They raise
    GameNotResponding once the log has not grown for `stall` seconds (0: no
    limit)."""

    def __init__(self, mod_dir, name, log_path, heartbeat=1.0, stall=120.0, log_offset=None, on_line=None):
        self.mod_dir = Path(mod_dir)
        self.name = name
        self.session = f"{time.time_ns()}-{os.getpid()}"
        self.heartbeat = heartbeat
        self.stall = stall
        self.on_line = on_line
        self.log = LogReader(log_path, log_offset)
        self._in_path = self.mod_dir / f"ipc-{name}-in.txt"
        self._beat_path = self.mod_dir / f"ipc-{name}-heartbeat.txt"
        self._prefix = re.compile(rf"\[Ipc\] {re.escape(name)} {re.escape(self.session)} ([A-Za-z0-9+/=]*)")
        self._received = []
        self._lines = []
        self._stop = threading.Event()
        self._beats = None

    def __enter__(self):
        if not self.mod_dir.is_dir():
            raise FileNotFoundError(f"{self.mod_dir} does not exist; install the mod first")
        # Before any message: the mod drops a message whose session has no
        # heartbeat yet.
        self._write_beat(0)
        self._beats = threading.Thread(target=self._beat_loop, daemon=True)
        self._beats.start()
        return self

    def __exit__(self, *exc):
        self.close()

    def _write_beat(self, count):
        temporary = self.mod_dir / f".ipc-{self.name}-heartbeat.{os.getpid()}.tmp"
        temporary.write_text(f"{self.session} {count}\n")
        temporary.replace(self._beat_path)

    def _beat_loop(self):
        count = 0
        while not self._stop.wait(self.heartbeat):
            count += 1
            self._write_beat(count)

    def _append(self, line):
        with open(self._in_path, "a", encoding="utf-8") as channel:
            channel.write(line + "\n")

    def send(self, text):
        escaped = text.replace("\\", "\\\\").replace("\n", "\\n").replace("\r", "\\r")
        self._append(f"{self.session} msg {escaped}")

    def close(self):
        if self._beats is None:
            return
        self._stop.set()
        self._beats.join()
        self._beats = None
        self._append(f"{self.session} close")

    def poll(self):
        """Reads the log's new lines once, in order: each of the mod's
        messages to this session goes to deliver(), and every other line to
        on_line."""
        self._lines.extend(self.log.read_lines())
        # One line at a time, so a line whose handler raises leaves the rest
        # for the next poll.
        while self._lines:
            line = self._lines.pop(0)
            match = self._prefix.search(line)
            if match:
                self.deliver(base64.b64decode(match.group(1)).decode("utf-8", "replace"))
            elif "[Ipc] " not in line and self.on_line:
                self.on_line(line)
        if self.stall and time.monotonic() - self.log.grew_at >= self.stall:
            raise GameNotResponding(f"no new NecroDancer.log line for {self.stall:g}s")

    def deliver(self, text):
        self._received.append(text)

    def receive(self, timeout):
        """The mod's next message, or None after `timeout` seconds."""
        deadline = time.monotonic() + timeout
        while not self._received:
            self.poll()
            if self._received or time.monotonic() >= deadline:
                break
            time.sleep(0.1)
        return self._received.pop(0) if self._received else None


class Call:
    """A call made with RpcClient.call. Its notifications, the "restart" one
    too, go to on_event(event, data) in the order of the log's lines."""

    def __init__(self, client, call_id, on_event):
        self._client = client
        self.id = call_id
        self.on_event = on_event
        self.done = False
        self._result = None
        self._error = None

    def _settle(self, message):
        if "event" in message:
            if self.on_event:
                self.on_event(message["event"], message.get("data"))
        elif "error" in message:
            self.done = True
            self._error = message["error"]
        else:
            self.done = True
            self._result = message.get("result")

    def result(self, timeout):
        """Waits up to `timeout` seconds for the reply, and returns its result;
        raises RpcError for a failed call and TimeoutError when none came."""
        deadline = time.monotonic() + timeout
        while not self.done:
            if time.monotonic() >= deadline:
                raise TimeoutError(f"no reply to call {self.id} within {timeout:g}s")
            self._client.poll()
            if not self.done:
                time.sleep(0.1)
        if self._error is not None:
            raise RpcError(self._error)
        return self._result


class RpcClient(Channel):
    """A Channel to a mod's rpc() channel: call(proc, params) sends a call and
    returns it; its result() waits for the reply."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._calls = {}
        self._next_id = 0

    def call(self, proc, params=None, on_event=None):
        self._next_id += 1
        call = Call(self, self._next_id, on_event)
        self._calls[call.id] = call
        self.send(json.dumps({"call": call.id, "proc": proc, "params": params or {}}, separators=(",", ":")))
        return call

    def deliver(self, text):
        message = json.loads(text)
        call = self._calls.get(message.get("call"))
        if call is None:
            raise RpcError(message.get("error", f"a message for no call: {text}"))
        call._settle(message)
