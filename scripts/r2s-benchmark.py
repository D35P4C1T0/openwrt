#!/usr/bin/env python3
"""Compare NanoPi R2S steering policies from a wired LAN client."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess
import time


def request(session, command):
    session.stdin.write(command + "\n")
    session.stdin.flush()
    lines = []
    expected = "done" if command == "sample" else command
    for line in session.stdout:
        if line.strip() == expected:
            return "".join(lines)
        lines.append(line)
    raise SystemExit("Router session ended. Check board, steering mode, RFS and SSH access.")


def measure(session, args, name, options):
    command = ["iperf3", "-c", args.server, "-J", "-O", "3", "-t", str(args.seconds), *options]
    with ExitStack() as stack:
        output = stack.enter_context((args.output / (name + ".json")).open("w"))
        test = stack.enter_context(subprocess.Popen(command, stdout=output))
        stack.callback(test.kill)
        time.sleep(4)
        if test.poll() is None:
            if args.ping:
                log = stack.enter_context((args.output / (name + ".ping")).open("w"))
                ping = stack.enter_context(subprocess.Popen(
                    ["ping", "-c", "5", "--", args.server], stdout=log, stderr=subprocess.STDOUT))
                stack.callback(ping.terminate)
            sample = request(session, "sample")
            (args.output / (name + ".txt")).write_text(sample)
        test.wait(timeout=args.seconds + 15)
    result = json.loads((args.output / (name + ".json")).read_text())
    if test.returncode or "error" in result:
        raise SystemExit(result.get("error", f"iperf3 failed: {name}"))
    end = result["end"]
    rates = [end["sum_received"]["bits_per_second"]]
    if "--bidir" in options:
        rates.append(end["sum_received_bidir_reverse"]["bits_per_second"])
    print(name, " / ".join(f"{rate / 1e6:.1f}" for rate in rates), "Mbps", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("router", help="SSH destination, e.g. root@192.168.1.1")
    parser.add_argument("server", help="iperf3 server beyond the PPPoE peer")
    parser.add_argument("output", type=Path, help="new results directory")
    parser.add_argument("--seconds", type=int, default=15)
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--ping", action="store_true", help="record loaded ping to server")
    parser.add_argument("--udp-rate", help="also send 128-byte UDP payloads at this rate, e.g. 20M")
    args = parser.parse_args()
    if args.seconds < 10 or args.rounds < 1:
        parser.error("use at least 10 seconds and one round")
    args.output.mkdir()
    profiles = ["direct", "split", "shared", "friendly"]
    ssh = ["ssh", "-T", "-o", "ServerAliveInterval=10", "--", args.router,
           "r2s-pppoe-check --benchmark"]
    with subprocess.Popen(ssh, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as session:
        for iteration in range(1, args.rounds + 1):
            for profile in profiles:
                request(session, profile)
                for streams in (1, 4):
                    for mode, flags in (("up", []), ("down", ["-R"]), ("both", ["--bidir"])):
                        name = f"{iteration}-{profile}-{streams}-{mode}"
                        measure(session, args, name, ["-P", str(streams), *flags])
                if args.udp_rate:
                    measure(session, args, f"{iteration}-{profile}-udp",
                            ["-u", "-l", "128", "-b", args.udp_rate])
            profiles.append(profiles.pop(0))
        session.stdin.close()
        if session.wait():
            raise SystemExit("Router session failed; verify restored steering masks")


if __name__ == "__main__":
    main()
