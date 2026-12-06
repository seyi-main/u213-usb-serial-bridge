#!/usr/bin/env python3
"""Run the Keychain relay and a local-only NUT logger."""
import argparse
import os
from pathlib import Path
import re
import select
import signal
import subprocess
import time

FORMAT = (
    "%TIME @Y-@m-@dT@H:@M:@S@z%%t%VAR ups.status%%t%VAR ups.load%"
    "%t%VAR battery.charge%%t%VAR battery.runtime%%t%VAR input.voltage%"
    "%t%VAR output.voltage%"
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--relay", required=True, type=Path)
    parser.add_argument("--ca", required=True, type=Path)
    parser.add_argument("--fingerprint", required=True)
    parser.add_argument("--host", required=True)
    parser.add_argument("--connect-address")
    parser.add_argument("--bridge-port", type=int, default=8899)
    parser.add_argument("--nut-prefix", required=True, type=Path)
    parser.add_argument("--ups-name", default="ups", help="local NUT UPS name (default: ups)")
    parser.add_argument("--nut-port", type=int, default=3493,
                        help="local NUT server TCP port (default: 3493)")
    parser.add_argument("--state", required=True, type=Path)
    parser.add_argument("--log", required=True, type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", args.ups_name):
        parser.error(
            "--ups-name must start with a letter or digit and use only "
            "letters, digits, dots, underscores, or hyphens"
        )
    if not 1 <= args.nut_port <= 65535:
        parser.error("--nut-port must be between 1 and 65535")
    state = args.state
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    env = dict(os.environ, NUT_CONFPATH=str(state), NUT_STATEPATH=str(state),
               NUT_PIDPATH=str(state), NUT_ALTPIDPATH=str(state))
    target = f"{args.ups_name}@127.0.0.1:{args.nut_port}"
    processes = []

    def start(command, **kwargs):
        process = subprocess.Popen(command, env=env, **kwargs)
        processes.append(process)
        return process

    def stop(*_):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    try:
        relay_args = [args.relay, args.host, str(args.bridge_port), args.ca, args.fingerprint]
        if args.connect_address:
            relay_args.append(args.connect_address)
        relay = start(relay_args, stdout=subprocess.PIPE, text=True)
        if not select.select([relay.stdout], [], [], 12)[0]:
            raise RuntimeError("The authenticated relay timed out.")
        tty = relay.stdout.readline().strip()
        if not tty.startswith("/dev/"):
            raise RuntimeError("The authenticated relay did not return a tty.")
        print(f"Authenticated relay PID {relay.pid}, tty {tty}", flush=True)

        (state / "ups.conf").write_text(f"[{args.ups_name}]\n  driver = nutdrv_hashx\n  port = {tty}\n")
        (state / "upsd.conf").write_text(f"LISTEN 127.0.0.1 {args.nut_port}\n")
        (state / "upsd.users").write_text("# No command users.\n")
        nut = args.nut_prefix
        start([nut / "bin/nutdrv_hashx", "-F", "-a", args.ups_name])
        start([nut / "sbin/upsd", "-F", "-4"])
        for _ in range(20):
            if any(child.poll() is not None for child in processes):
                raise RuntimeError("A UPS process exited before telemetry was available.")
            check = subprocess.run(
                [nut / "bin/upsc", target, "ups.load"],
                env=env, capture_output=True, text=True, timeout=3,
            )
            if check.returncode == 0 and check.stdout.strip().isdigit():
                break
            time.sleep(1)
        else:
            raise RuntimeError(f"NUT did not return a load reading for {target}.")
        start([nut / "bin/upslog", "-F", "-s", target, "-i", "30",
               "-l", args.log, "-f", FORMAT])
        while all(child.poll() is None for child in processes):
            time.sleep(1)
    finally:
        for child in reversed(processes):
            if child.poll() is None:
                child.terminate()
        for child in reversed(processes):
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


if __name__ == "__main__":
    os.umask(0o077)
    main()
