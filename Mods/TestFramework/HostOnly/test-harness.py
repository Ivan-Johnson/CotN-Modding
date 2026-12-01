#!/usr/bin/env python3
"""Runs the installed tests through TestFramework's `test-harness` channel
(the `run` and `stop` procedures in TestFramework/api.lua), printing the
game's log lines as they come. `test-harness run --help` has the usage."""

import argparse
import fcntl
import os
import signal
import sys
import time
from pathlib import Path

# Run from the checkout, Python would write __pycache__ beside these files.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "IpcFramework" / "HostOnly"))

from ipc_client import GameNotResponding, RpcClient, RpcError  # noqa: E402

RUN_HELP = """\
Runs the selected tests of the installed mods, which must include
TestFramework and IpcFramework; `live-game-run` installs them.

SELECTOR is a test's name, a mod's name (every test it registers), a test
file's basename (`weapons.lua`), or MOD#STEM for one file of one mod
(`ClaimTests#skeletons`). With several, every test any of them selects runs,
in registration order; one that selects nothing fails the run. With none, or
--all, every registered test runs. A slow survey test (`slow` in
registerTest) takes its small sample unless --slow is given.

On SIGINT, SIGTERM or SIGHUP it stops the suite, then exits. If it dies
without doing so, e.g. of SIGKILL, the mod stops the suite once the
heartbeat goes quiet, after 5 s.

stdout gets the game's new log lines, and `test-harness: suite restarted`
when a reload restarted the suite, after which the suite's lines start over;
the verdict goes to stderr.

Exit status: 0 when the suite completed with no failure; 1 when it failed,
was stopped or timed out; 2 when the game stopped responding; 3 for bad
usage, a missing variable or a busy game lock; 5 when a bundled script
failed to load.

Environment: COTN_LOG, COTN_LOCAL_MODS_DIR, ITJ_BUNDLE_NAME (default
DevBundle), ITJ_GAME_TIMEOUT_SECONDS and ITJ_GAME_STALL_SECONDS (the
defaults of --timeout and --stall), and the game lock's variables, as for
live-game-run. Under `live-game-run -- test-harness ...`, ITJ_GAME_LOCK_FD
names the lock it holds and ITJ_GAME_LOG_OFFSET where its install's log
lines begin."""


class Interrupted(Exception):
    def __init__(self, signum):
        super().__init__(signum)
        self.signum = signum


class LoadError(Exception):
    pass


def say(message):
    try:
        print(f"test-harness: {message}", file=sys.stderr, flush=True)
    except OSError:
        pass


# Set once the suite is being stopped.
stopping = False


def show(line):
    try:
        print(line, flush=True)
    except BrokenPipeError:
        sys.stdout = open(os.devnull, "w")
        # Whoever read the output has gone; stop the suite. The reader often
        # dies of the signal that is already stopping it, and then the stop
        # goes on.
        if not stopping:
            raise Interrupted(signal.SIGPIPE) from None


STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def on_signal(signum, _frame):
    for each in STOP_SIGNALS:
        signal.signal(each, signal.SIG_IGN)
    raise Interrupted(signum)


def seconds(name, default):
    value = os.environ.get(name, "")
    return float(value) if value else default


# The open lock file, once hold_game_lock has taken the lock itself.
_held_lock = None


def hold_game_lock(mods_dir, command):
    """Takes the game lock (ADR 0009) for the rest of this process. Under
    live-game-run, which holds it already and names its descriptor in
    ITJ_GAME_LOCK_FD, the lock is taken through that descriptor, which
    succeeds at once. Otherwise it waits for the lock up to
    ITJ_GAME_LOCK_TIMEOUT_SECONDS, and records this process as the holder.
    Raises TimeoutError, naming the holder, when the wait runs out."""
    global _held_lock
    inherited = os.environ.get("ITJ_GAME_LOCK_FD")
    if inherited:
        try:
            fcntl.flock(int(inherited), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as error:
            raise TimeoutError(f"ITJ_GAME_LOCK_FD={inherited} does not hold the game lock: {error}") from error
        return
    path = Path(os.environ.get("ITJ_GAME_LOCK_FILE") or Path(mods_dir) / "itj-game.lock")
    timeout = seconds("ITJ_GAME_LOCK_TIMEOUT_SECONDS", seconds("ITJ_GAME_TIMEOUT_SECONDS", 900))
    lock = open(path, "a")
    deadline = time.monotonic() + timeout
    while True:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            if time.monotonic() >= deadline:
                holder = path.read_text().strip()
                raise TimeoutError(f"the game is busy; gave up after {timeout:g}s waiting for {path}. Holder: {holder}")
            time.sleep(0.2)
    path.write_text(f"pid={os.getpid()} command={command} started={time.strftime('%Y-%m-%dT%H:%M:%S%z')}\n")
    # Kept open, and so locked, until the process exits.
    _held_lock = lock


class ArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        say(message)
        sys.exit(3)


def parse_run_args(argv):
    run = ArgumentParser(
        prog="test-harness run",
        description=RUN_HELP,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    run.add_argument("selectors", nargs="*", metavar="SELECTOR")
    run.add_argument("--all", action="store_true", help="run every registered test (the default)")
    run.add_argument(
        "--expect",
        nargs="+",
        default=[],
        metavar="FILE",
        help="start once each of these test files has registered a test, as a reload can load them late; "
        "one that never does fails the run",
    )
    run.add_argument(
        "--small-samples-except",
        nargs="*",
        metavar="FILE",
        help="survey tests take their small sample (api.smallSample), except those of these files; "
        "slow tests follow --slow instead",
    )
    run.add_argument("--slow", action="store_true", help="slow tests take their full sample")
    run.add_argument("--timeout", type=float, default=seconds("ITJ_GAME_TIMEOUT_SECONDS", 900), help="seconds")
    run.add_argument(
        "--stall",
        type=float,
        default=seconds("ITJ_GAME_STALL_SECONDS", 120),
        help="fail once the log gains nothing for this many seconds; 0 turns the check off",
    )
    args = run.parse_intermixed_args(argv)
    if args.all and args.selectors:
        run.error("--all takes no SELECTOR")
    return args


def stop_suite(client):
    global stopping
    stopping = True
    try:
        result = client.call("stop").result(timeout=5)
        say("stopped the suite" if result.get("stopped") else "no suite was running")
    except (TimeoutError, RpcError, GameNotResponding) as error:
        say(f"could not stop the suite: {error}")


def run(args):
    mods_dir = os.environ.get("COTN_LOCAL_MODS_DIR")
    log_path = os.environ.get("COTN_LOG")
    if not mods_dir or not log_path:
        say("COTN_LOCAL_MODS_DIR and COTN_LOG must name the game's mods directory and log")
        return 3
    bundle = os.environ.get("ITJ_BUNDLE_NAME") or "DevBundle"
    load_error = f"Error loading script '{bundle}."

    def on_line(line):
        show(line)
        if load_error in line and not stopping:
            raise LoadError(line)

    try:
        hold_game_lock(mods_dir, "test-harness run " + " ".join(args.selectors))
    except TimeoutError as error:
        say(str(error))
        return 3

    offset = os.environ.get("ITJ_GAME_LOG_OFFSET")
    params = {
        "select": args.selectors,
        "expect": args.expect,
        "smallSamplesExcept": args.small_samples_except,
        "slow": args.slow,
    }

    def on_event(event, _data):
        if event == "restart":
            show("test-harness: suite restarted")
            say("the mod reloaded during the run, which restarted the suite")

    try:
        client = RpcClient(
            Path(mods_dir) / bundle / "TestFramework",
            "test-harness",
            log_path,
            stall=args.stall,
            log_offset=int(offset) if offset else None,
            on_line=on_line,
        )
        with client:
            for each in STOP_SIGNALS:
                signal.signal(each, on_signal)
            try:
                summary = client.call("run", params, on_event=on_event).result(timeout=args.timeout)
                # Past this point a signal has no suite left to stop.
                for each in STOP_SIGNALS:
                    signal.signal(each, signal.SIG_DFL)
            except Interrupted as interrupted:
                say(f"stopping the suite on signal {interrupted.signum}")
                stop_suite(client)
                return 128 + interrupted.signum
            except LoadError as error:
                say(f"a bundled script failed to load: {error}")
                stop_suite(client)
                return 5
            except TimeoutError as error:
                say(f"{error}; stopping the suite")
                stop_suite(client)
                return 1
            except GameNotResponding as error:
                say(f"game not responding ({error}); restart the game and re-run")
                return 2
            except RpcError as error:
                say(f"the run failed: {error}")
                return 1
    except FileNotFoundError as error:
        say(str(error))
        return 3
    if summary.get("stopped"):
        say(f"the suite was stopped: {summary.get('reason')}")
        return 1
    failures = summary.get("failures")
    say(f"suite completed: {failures} failure(s)")
    return 0 if failures == 0 else 1


def main():
    if sys.argv[1:2] != ["run"]:
        print("usage: test-harness run [--help | SELECTOR...]", file=sys.stderr)
        sys.exit(0 if sys.argv[1:2] in (["-h"], ["--help"]) else 3)
    sys.exit(run(parse_run_args(sys.argv[2:])))


if __name__ == "__main__":
    main()
