#!/usr/bin/env python3
"""Pure pyserial CLI for interactive consoles and deterministic CI/AI automation."""

import argparse
import os
import select
import sys
import termios
import time
import tty

try:
    import serial
except ImportError:
    sys.stderr.write(
        "ERROR: pyserial not found. Install python3-serial "
        "(see docs/setup.md#5-review-schema--on-board-verification-tools-optional).\n"
    )
    sys.exit(1)

PREFIX = b"\x01"  # Ctrl-A
EXIT_KEY = b"\x1d"  # Ctrl-]
DEFAULT_PROMPTS = [b"=> ", b"# "]


def read_until(ser, patterns, timeout, echo=True):
    """Stream serial bytes until any pattern matches or timeout expires."""
    buf = bytearray()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        chunk = ser.read(4096)
        if chunk:
            buf.extend(chunk)
            if echo:
                sys.stdout.buffer.write(chunk)
                sys.stdout.buffer.flush()
            for pat in patterns:
                if pat in buf:
                    return pat
        else:
            time.sleep(0.05)
    return None


def cmd_term(args):
    if not sys.stdin.isatty():
        sys.stderr.write("ERROR: Interactive serial console requires a TTY stdin.\n")
        return 1

    with serial.Serial(args.dev, args.baud, timeout=0.05) as ser:
        fd = sys.stdin.fileno()
        old_attr = termios.tcgetattr(fd)
        prefix_active = False
        sys.stderr.write(
            f"[serial] Connected to {args.dev} @ {args.baud} "
            "(Ctrl-] or Ctrl-A Ctrl-X quit, Ctrl-A Ctrl-H help)\r\n"
        )
        sys.stderr.flush()
        try:
            tty.setraw(fd)
            while True:
                rlist, _, _ = select.select([fd, ser.fileno()], [], [], 0.1)
                if ser.fileno() in rlist:
                    data = ser.read(4096)
                    if data:
                        os.write(sys.stdout.fileno(), data)
                if fd in rlist:
                    ch = os.read(fd, 1024)
                    if not ch:
                        break
                    out = bytearray()
                    for b in ch:
                        byte = bytes([b])
                        if prefix_active:
                            prefix_active = False
                            if byte in (b"\x18", b"q", b"Q"):
                                return 0
                            if byte == PREFIX:
                                out.extend(PREFIX)
                            elif byte in (b"\x08", b"h", b"H", b"?"):
                                sys.stderr.write(
                                    "\r\n[serial] Ctrl-] or Ctrl-A Ctrl-X quit | "
                                    "Ctrl-A Ctrl-A send Ctrl-A\r\n"
                                )
                                sys.stderr.flush()
                            else:
                                out.extend(PREFIX + byte)
                        elif byte == EXIT_KEY:
                            return 0
                        elif byte == PREFIX:
                            prefix_active = True
                        else:
                            out.extend(byte)
                    if out:
                        ser.write(out)
        finally:
            termios.tcsetattr(fd, termios.TCSADRAIN, old_attr)
            sys.stderr.write("\r\n[serial] Disconnected.\r\n")
            sys.stderr.flush()
    return 0


def cmd_wait(args):
    patterns = [p.encode("utf-8") for p in args.pattern]
    with serial.Serial(args.dev, args.baud, timeout=0.1) as ser:
        hit = read_until(ser, patterns, args.timeout, echo=True)
    if hit is None:
        names = ", ".join(args.pattern)
        sys.stderr.write(
            f"\nERROR: Timed out after {args.timeout:.0f}s waiting for: {names}\n"
        )
        return 1
    return 0


def cmd_exec(args):
    patterns = [p.encode("utf-8") for p in args.wait] if args.wait else DEFAULT_PROMPTS
    cmd = sys.stdin.read() if args.stdin else args.cmd
    with serial.Serial(args.dev, args.baud, timeout=0.1) as ser:
        ser.reset_input_buffer()
        lines = cmd.splitlines() or [""]
        for line in lines:
            ser.write((line + "\r").encode("utf-8"))
            if len(lines) > 1:
                time.sleep(0.15)
        if args.no_wait:
            ser.flush()
            time.sleep(0.1)
            return 0
        hit = read_until(ser, patterns, args.timeout, echo=True)
    if hit is None:
        names = ", ".join(p.decode("utf-8", errors="replace") for p in patterns)
        sys.stderr.write(
            f"\nERROR: Timed out after {args.timeout:.0f}s waiting for: {names}\n"
        )
        return 1
    return 0


def main():
    parser = argparse.ArgumentParser(description="Pure pyserial CLI helper")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_term = sub.add_parser("term", help="Interactive raw serial console")
    p_term.add_argument("--dev", required=True)
    p_term.add_argument("--baud", type=int, default=115200)
    p_term.set_defaults(func=cmd_term)

    p_wait = sub.add_parser("wait", help="Wait for pattern(s) on serial output")
    p_wait.add_argument("--dev", required=True)
    p_wait.add_argument("--baud", type=int, default=115200)
    p_wait.add_argument("--pattern", action="append", required=True)
    p_wait.add_argument("--timeout", type=float, default=30.0)
    p_wait.set_defaults(func=cmd_wait)

    p_exec = sub.add_parser("exec", help="Send command(s) and wait for prompt/pattern")
    p_exec.add_argument("--dev", required=True)
    p_exec.add_argument("--baud", type=int, default=115200)
    cmd_group = p_exec.add_mutually_exclusive_group(required=True)
    cmd_group.add_argument("--cmd")
    cmd_group.add_argument("--stdin", action="store_true", help="Read command(s) from stdin")
    p_exec.add_argument("--wait", action="append")
    p_exec.add_argument("--timeout", type=float, default=15.0)
    p_exec.add_argument("--no-wait", action="store_true")
    p_exec.set_defaults(func=cmd_exec)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
