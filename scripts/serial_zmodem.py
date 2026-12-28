#!/usr/bin/env python3
"""Serial ZMODEM send/receive helper with dynamic max-baud negotiation."""

import argparse
import hashlib
import os
import posixpath
import secrets
import select
import shlex
import subprocess
import sys
import tempfile
import termios
import time

try:
    import serial
except ImportError:
    sys.stderr.write("ERROR: pyserial not found. Install python3-serial.\n")
    sys.exit(1)

# Includes 24 MHz integer-divisor rates (500000, 1500000) and classic rates.
BAUD_CANDIDATES = (
    230400, 460800, 500000, 576000, 921600, 1000000,
    1152000, 1500000, 2000000, 2500000, 3000000, 3500000, 4000000,
)
PROMPTS = (b"# ", b"$ ")
ZMODEM_CANCEL = b"\x18" * 10 + b"\x08" * 10
MAX_BUF = 256 * 1024


def log(msg):
    sys.stderr.write(f"[zmodem] {msg}\n")
    sys.stderr.flush()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def fmt_size(n):
    if n >= 1048576:
        return f"{n / 1048576:.2f} MiB ({n} B)"
    return f"{n / 1024:.1f} KiB ({n} B)" if n >= 1024 else f"{n} B"


def set_baud(ser, baud):
    ser.baudrate = baud
    try:
        ser.flush()
    except (OSError, termios.error):
        pass


def write_all(ser, data, timeout=5.0):
    view, off, end = memoryview(data), 0, time.monotonic() + timeout
    while off < len(view):
        if time.monotonic() >= end:
            raise TimeoutError("Timed out writing to serial port")
        if not select.select([], [ser.fileno()], [], 0.1)[1]:
            continue
        try:
            off += os.write(ser.fileno(), view[off:])
        except BlockingIOError:
            pass


def read_until(ser, patterns, timeout, seed=b""):
    """Read until any pattern matches; return (matched, before, tail)."""
    buf, end = bytearray(seed), time.monotonic() + timeout
    while True:
        for pat in patterns:
            idx = buf.find(pat)
            if idx != -1:
                return pat, bytes(buf[:idx]), bytes(buf[idx + len(pat):])
        if time.monotonic() >= end:
            return None, bytes(buf), b""
        wait = max(0.01, min(0.05, end - time.monotonic()))
        if not select.select([ser.fileno()], [], [], wait)[0]:
            continue
        try:
            chunk = os.read(ser.fileno(), 8192)
        except BlockingIOError:
            continue
        if chunk:
            buf.extend(chunk)


def read_line_and_prompt(ser, seed, timeout=2.0):
    """Consume '<rc>\\n' tail after an end marker and wait for prompt if missing."""
    buf, end = bytearray(seed), time.monotonic() + timeout
    while b"\n" not in buf and time.monotonic() < end:
        if select.select([ser.fileno()], [], [], 0.05)[0]:
            try:
                buf.extend(os.read(ser.fileno(), 1024))
            except BlockingIOError:
                pass
    head, _, after = bytes(buf).partition(b"\n")
    if not any(p in after for p in PROMPTS):
        read_until(ser, PROMPTS, 2.0)
    return head.strip().decode("ascii", errors="replace")


def sync_prompt(ser, timeout=3.0, recover=False):
    ser.reset_input_buffer()
    write_all(ser, b"\r")
    if read_until(ser, PROMPTS, timeout)[0] is not None:
        return True
    if not recover:
        return False
    write_all(ser, b"\x03\r")
    return read_until(ser, PROMPTS, 2.0)[0] is not None


def run_remote(ser, cmd, timeout=8.0):
    """Execute cmd in a subshell on target and return (rc, output)."""
    tok = secrets.token_hex(4)
    start_p, end_p = f"__BS_{tok}__".encode(), f"__BE_{tok}__:".encode()
    wrapped = (
        f"printf '\\r\\n__BS_%s__\\r\\n' {tok}; "
        f"( {cmd}; ); _rc=$?; printf '\\r\\n__BE_%s__:%s\\r\\n' {tok} \"$_rc\"\r"
    )
    ser.reset_input_buffer()
    write_all(ser, wrapped.encode("utf-8"))
    hit, _, tail = read_until(ser, (start_p,), timeout)
    if hit is None:
        raise RuntimeError(f"Timed out waiting for remote command start: {cmd}")
    hit, body, after = read_until(ser, (end_p,), timeout, seed=tail)
    if hit is None:
        raise RuntimeError(f"Timed out waiting for remote command end: {cmd}")
    rc_str = read_line_and_prompt(ser, after)
    return (int(rc_str) if rc_str.isdigit() else 1), body.decode("utf-8", errors="replace").strip()


def restore_target(ser, base_baud, active_baud):
    if active_baud != base_baud:
        try:
            write_all(ser, f"stty sane {base_baud} 2>/dev/null\r".encode(), 2.0)
            ser.flush()
            time.sleep(0.15)
        except (OSError, TimeoutError):
            pass
    try:
        set_baud(ser, base_baud)
    except (OSError, ValueError):
        pass
    sync_prompt(ser, timeout=2.0, recover=True)


def wait_revert(ser, base_baud, tok):
    try:
        set_baud(ser, base_baud)
    except (OSError, ValueError):
        pass
    hit, _, tail = read_until(ser, (f"__RV_{tok}__".encode(), f"__NO_{tok}__".encode()), 2.2)
    if hit is None:
        sync_prompt(ser, timeout=2.0, recover=True)
    elif not any(p in tail for p in PROMPTS):
        read_until(ser, PROMPTS, 1.5)


def probe_baud(ser, base_baud, baud):
    """Verify TX+RX at baud with fast __NO__ rejection and auto-revert on failure."""
    tok = secrets.token_hex(4)
    ping = f"{tok}_" + ("U5aZ09xQ" * 8)
    ack = f"ACK_{tok}"
    go_p, no_p = f"__GO_{tok}__".encode(), f"__NO_{tok}__".encode()
    ok_p = f"__OK_{tok}__{ping}__END__".encode()
    lk_p = f"__LK_{tok}__".encode()
    rst = f"stty sane {base_baud} 2>/dev/null; sleep 0.05"
    # Wait at base_baud before switching so unsupported stty rates report __NO__ cleanly.
    cmd = (
        f"printf '\\r\\n__GO_%s__\\r\\n' {tok}; sleep 0.05; "
        f"if stty {baud} -echo 2>/dev/null; then "
        f"sleep 0.22; read -t 1 -r _p || true; "
        f"case \"$_p\" in *\"{tok}_\"*) "
        f"printf '\\r\\n__OK_%s__%s__END__\\r\\n' {tok} \"$_p\"; "
        f"read -t 1 -r _c || true; "
        f"case \"$_c\" in *\"{ack}\"*) printf '\\r\\n__LK_%s__\\r\\n' {tok} ;; "
        f"*) {rst}; printf '\\r\\n__RV_%s__\\r\\n' {tok} ;; esac ;; "
        f"*) {rst}; printf '\\r\\n__RV_%s__\\r\\n' {tok} ;; esac; "
        f"else {rst}; printf '\\r\\n__NO_%s__\\r\\n' {tok}; fi\r"
    )
    ser.reset_input_buffer()
    write_all(ser, cmd.encode("ascii"))
    hit, _, go_tail = read_until(ser, (go_p, no_p), 2.0)
    if hit != go_p:
        if hit == no_p:
            read_until(ser, PROMPTS, 1.0)
            return False, "target rejected"
        sync_prompt(ser, timeout=2.0, recover=True)
        return False, "no go marker"

    if no_p in go_tail:
        if not any(p in go_tail for p in PROMPTS):
            read_until(ser, PROMPTS, 1.0)
        return False, "target rejected"
    hit_no, _, no_tail = read_until(ser, (no_p,), 0.24)
    if hit_no == no_p:
        if not any(p in no_tail for p in PROMPTS):
            read_until(ser, PROMPTS, 1.0)
        return False, "target rejected"

    try:
        set_baud(ser, baud)
    except (OSError, ValueError) as e:
        wait_revert(ser, base_baud, tok)
        return False, f"host rejected ({e})"

    time.sleep(0.10)
    ser.reset_input_buffer()
    write_all(ser, (ping + "\r").encode("ascii"))
    if read_until(ser, (ok_p,), 0.55)[0] != ok_p:
        wait_revert(ser, base_baud, tok)
        return False, "echo mismatch or timeout"

    write_all(ser, (ack + "\r").encode("ascii"))
    if read_until(ser, (lk_p,), 0.8)[0] != lk_p:
        wait_revert(ser, base_baud, tok)
        return False, "lock ack failed"

    read_until(ser, PROMPTS, 1.0)
    return True, "verified"


def negotiate_max_baud(ser, base_baud, max_baud):
    cands = [b for b in reversed(BAUD_CANDIDATES) if base_baud < b <= max_baud and hasattr(termios, f"B{b}")]
    if not cands:
        return base_baud
    log(f"Probing baud rates (base {base_baud}, max {max_baud})...")
    for baud in cands:
        ok, reason = probe_baud(ser, base_baud, baud)
        log(f"  {baud}: {'OK' if ok else 'skip'} ({reason})")
        if ok:
            return baud
    log(f"No higher baud rate succeeded; staying at {base_baud}")
    return base_baud


def bridge(ser, proc, initial, idle_timeout, end_pat, is_recv):
    """Non-blocking serial <-> sz/rz pipe bridge; intercepts end_pat before shell sees ZFIN."""
    ser_fd, in_fd, out_fd = ser.fileno(), proc.stdin.fileno(), proc.stdout.fileno()
    os.set_blocking(in_fd, False)
    os.set_blocking(out_fd, False)
    to_proc, to_ser = bytearray(initial), bytearray()
    tail_win = len(end_pat) + 32
    scan = bytearray(initial[-tail_win:])
    in_open = out_open = True
    captured_end = b""
    last_io = time.monotonic()

    try:
        while not captured_end and (out_open or to_ser or proc.poll() is None):
            rlist = ([ser_fd] if in_open and len(to_proc) < MAX_BUF else []) + (
                [out_fd] if out_open and len(to_ser) < MAX_BUF else []
            )
            wlist = ([in_fd] if in_open and to_proc else []) + ([ser_fd] if to_ser else [])
            if not rlist and not wlist:
                time.sleep(0.02)
                if time.monotonic() - last_io > idle_timeout:
                    raise TimeoutError(f"ZMODEM transfer idle timeout after {idle_timeout:.0f}s")
                continue

            wait = min(0.1, max(0.01, idle_timeout - (time.monotonic() - last_io)))
            r, w, _ = select.select(rlist, wlist, [], wait)
            if r or w:
                last_io = time.monotonic()
            elif time.monotonic() - last_io > idle_timeout:
                raise TimeoutError(f"ZMODEM transfer idle timeout after {idle_timeout:.0f}s")

            if ser_fd in r:
                chunk = os.read(ser_fd, 8192)
                if chunk:
                    probe = bytes(scan) + chunk
                    idx = probe.find(end_pat)
                    if idx != -1:
                        pre_len = idx - len(scan)
                        if pre_len > 0:
                            to_proc.extend(chunk[:pre_len])
                        captured_end = probe[idx:]
                        to_ser.clear()
                        break
                    scan = bytearray((scan + chunk)[-tail_win:])
                    to_proc.extend(chunk)
            if out_fd in r:
                chunk = os.read(out_fd, 8192)
                if chunk:
                    to_ser.extend(chunk)
                else:
                    out_open = False
            if in_fd in w:
                try:
                    del to_proc[:os.write(in_fd, to_proc)]
                except BrokenPipeError:
                    in_open = False
                    to_proc.clear()
                    proc.stdin.close()
                except BlockingIOError:
                    pass
            if ser_fd in w:
                try:
                    del to_ser[:os.write(ser_fd, to_ser)]
                except BlockingIOError:
                    pass
            if proc.poll() is not None and in_open:
                in_open = False
                to_proc.clear()
                proc.stdin.close()

        if captured_end and proc.poll() is None:
            # Flush buffered bytes (e.g. ZFIN in the same read as end_pat) before closing.
            if in_open and to_proc:
                drain_end = time.monotonic() + 1.0
                while to_proc and proc.poll() is None:
                    remain = drain_end - time.monotonic()
                    if remain <= 0:
                        break
                    if not select.select([], [in_fd], [], min(0.05, remain))[1]:
                        continue
                    try:
                        n = os.write(in_fd, to_proc)
                        if n <= 0:
                            break
                        del to_proc[:n]
                    except BlockingIOError:
                        continue
                    except OSError:
                        in_open = False
                        to_proc.clear()
                        break
            # Target peer already exited; unblock rz waiting for a lost OO.
            if is_recv and in_open and not to_proc:
                try:
                    if select.select([], [in_fd], [], 0.2)[1]:
                        os.write(in_fd, b"OO")
                except OSError:
                    pass
                proc.stdin.close()
            try:
                return proc.wait(timeout=2.0), captured_end
            except subprocess.TimeoutExpired:
                proc.terminate()
                return proc.wait(timeout=2.0), captured_end
        return proc.wait(timeout=5.0), captured_end
    finally:
        for pipe in (proc.stdin, proc.stdout):
            try:
                pipe.close()
            except OSError:
                pass


def preflight(ser, mode, verify, remote_path, local_name):
    tool = "rz" if mode == "send" else "sz"
    cmds = [f"command -v stty {tool}" + (" sha256sum" if verify else "") + " >/dev/null"]
    if mode == "send":
        if not remote_path or remote_path == ".":
            cmds += ["echo MODE=dir", "echo RDIR=$(pwd)", f"echo RFINAL=$(pwd)/{shlex.quote(local_name)}"]
        elif remote_path.endswith("/"):
            q = shlex.quote(remote_path)
            cmds += [f"mkdir -p {q}", "echo MODE=dir", f"echo RDIR=$(cd {q} && pwd)", f"echo RFINAL=$(cd {q} && pwd)/{shlex.quote(local_name)}"]
        else:
            q = shlex.quote(remote_path)
            qp = shlex.quote(posixpath.dirname(remote_path) or ".")
            qb = shlex.quote(posixpath.basename(remote_path))
            cmds.append(
                f"if [ -d {q} ]; then echo MODE=dir; echo RDIR=$(cd {q} && pwd); echo RFINAL=$(cd {q} && pwd)/{shlex.quote(local_name)}; "
                f"else mkdir -p {qp}; echo MODE=file; echo RDIR=$(cd {qp} && pwd); echo RFINAL=$(cd {qp} && pwd)/{qb}; fi"
            )
    else:
        q = shlex.quote(remote_path)
        cmds += [f"[ -f {q} ] && [ -r {q} ]", f"echo RFINAL={q}"]

    rc, out = run_remote(ser, " && ".join(cmds), timeout=8.0)
    if rc != 0:
        raise RuntimeError(f"Target preflight failed (rc={rc}): {out or 'missing tool or inaccessible path'}")
    info = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)
    if "RFINAL" not in info:
        raise RuntimeError(f"Unexpected preflight output: {out}")
    return {k.strip(): v.strip() for k, v in info.items()}


def run_session(ser, is_recv, base_baud, active_baud, host_cmd, target_body, timeout, host_cwd=None):
    tok = secrets.token_hex(4)
    start_p, end_p = f"__ZSTART_{tok}__".encode(), f"__ZEND_{tok}__:".encode()
    remote_cmd = (
        f"stty raw -echo -ixon -ixoff 2>/dev/null; "
        f"printf '\\r\\n__ZSTART_%s__\\r\\n' {tok}; "
        f"{target_body}; _rc=$?; sleep 0.18; "
        f"stty sane {base_baud} 2>/dev/null; sleep 0.12; "
        f"printf '\\r\\n__ZEND_%s__:%s\\r\\n' {tok} \"$_rc\"\r"
    )
    ser.reset_input_buffer()
    write_all(ser, remote_cmd.encode("utf-8"))
    hit, _, tail = read_until(ser, (start_p,), 10.0)
    if hit != start_p:
        restore_target(ser, base_baud, active_baud)
        raise RuntimeError("Timed out waiting for target ZMODEM start marker.")

    proc = subprocess.Popen(host_cmd, cwd=host_cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=None)
    try:
        host_rc, captured = bridge(ser, proc, tail, timeout, end_p, is_recv)
        try:
            ser.flush()
        except (OSError, termios.error):
            pass
        if not captured:
            time.sleep(0.03)
    except BaseException:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=2.0)
        try:
            write_all(ser, ZMODEM_CANCEL, timeout=2.0)
            time.sleep(0.15)
        except (OSError, TimeoutError):
            pass
        if active_baud != base_baud:
            set_baud(ser, base_baud)
        if read_until(ser, (end_p,), 4.0)[0] is None:
            restore_target(ser, base_baud, active_baud)
        raise

    if active_baud != base_baud:
        set_baud(ser, base_baud)
    if captured:
        hit, end_tail = end_p, captured[len(end_p):]
    else:
        hit, _, end_tail = read_until(ser, (end_p,), max(8.0, min(timeout, 15.0)))
    if hit != end_p:
        restore_target(ser, base_baud, active_baud)
        return host_rc, None
    rc_str = read_line_and_prompt(ser, end_tail)
    return host_rc, (int(rc_str) if rc_str.isdigit() else 1)


def verify_sha256(ser, remote_file, local_file):
    local = sha256_file(local_file)
    rc, out = run_remote(ser, f"sha256sum {shlex.quote(remote_file)}", timeout=30.0)
    if rc != 0 or not out:
        raise RuntimeError(f"Failed to compute remote SHA-256: {out}")
    remote = out.split()[0].strip().lower()
    if remote != local:
        raise RuntimeError(f"SHA-256 mismatch: local={local} remote={remote}")
    return local


def transfer(args, mode):
    is_recv = mode == "recv"
    verify = not args.no_verify
    with serial.Serial(args.dev, args.baud, timeout=0, xonxoff=False, rtscts=False, dsrdtr=False) as ser:
        if not sync_prompt(ser, timeout=3.0):
            raise RuntimeError("No Linux shell prompt detected on serial port.")
        if not is_recv:
            local_path = os.path.abspath(args.local_file)
            local_name = os.path.basename(local_path)
            size = os.path.getsize(local_path)
            info = preflight(ser, "send", verify, args.remote_path, local_name)
        else:
            rbase = posixpath.basename(args.remote_file.rstrip("/")) or "received.bin"
            lp = args.local_path
            if not lp or lp == ".":
                dest_path = os.path.abspath(rbase)
            elif lp.endswith(os.sep) or os.path.isdir(lp):
                os.makedirs(lp, exist_ok=True)
                dest_path = os.path.abspath(os.path.join(lp, rbase))
            else:
                os.makedirs(os.path.dirname(os.path.abspath(lp)), exist_ok=True)
                dest_path = os.path.abspath(lp)
            info = preflight(ser, "recv", verify, args.remote_file, "")

        active = negotiate_max_baud(ser, args.baud, args.max_baud) if args.auto_baud and args.max_baud > args.baud else args.baud
        esc = ["-e"] if args.escape else []
        esc_s = " -e" if args.escape else ""
        rfinal = info["RFINAL"]

        def check_rc(h_rc, t_rc):
            if h_rc != 0 or t_rc != 0:
                host_tool, target_tool = ("rz", "sz") if is_recv else ("sz", "rz")
                raise RuntimeError(f"ZMODEM {mode} failed (host {host_tool} rc={h_rc}, target {target_tool} rc={t_rc}).")

        if not is_recv:
            host_cmd = ["sz", "-b", *esc, local_path]
            if info["MODE"] == "file":
                tmp = f"{info['RDIR']}/.zm_{secrets.token_hex(4)}"
                target = (
                    f"(mkdir -p {shlex.quote(tmp)} && cd {shlex.quote(tmp)} && "
                    f"rz -b -y -q{esc_s} 2>/dev/null && mv -f {shlex.quote(local_name)} {shlex.quote(rfinal)}; "
                    f"_r=$?; cd / >/dev/null 2>&1; rm -rf {shlex.quote(tmp)}; exit $_r)"
                )
            else:
                target = f"(cd {shlex.quote(info['RDIR'])} && rz -b -y -q{esc_s} 2>/dev/null)"
            log(f"Sending {local_name} [{fmt_size(size)}] -> {rfinal} @ {active} baud")
            t0 = time.monotonic()
            h_rc, t_rc = run_session(ser, False, args.baud, active, host_cmd, target, args.timeout)
            elapsed = max(time.monotonic() - t0, 1e-3)
            check_rc(h_rc, t_rc)
            label = "Sent"
        else:
            host_cmd = ["rz", "-b", "-y", *esc]
            target = f"sz -b -q{esc_s} {shlex.quote(rfinal)} 2>/dev/null"
            with tempfile.TemporaryDirectory(prefix=".zm_", dir=os.path.dirname(dest_path)) as tmp:
                log(f"Receiving {rfinal} -> {dest_path} @ {active} baud")
                t0 = time.monotonic()
                h_rc, t_rc = run_session(ser, True, args.baud, active, host_cmd, target, args.timeout, host_cwd=tmp)
                elapsed = max(time.monotonic() - t0, 1e-3)
                check_rc(h_rc, t_rc)
                files = [f for f in os.listdir(tmp) if os.path.isfile(os.path.join(tmp, f))]
                if len(files) != 1:
                    raise RuntimeError(f"Expected 1 received file, found {len(files)}: {files}")
                os.replace(os.path.join(tmp, files[0]), dest_path)
            local_path, size, label = dest_path, os.path.getsize(dest_path), "Received"

        msg = f"{label} {fmt_size(size)} in {elapsed:.2f}s ({size / 1024.0 / elapsed:.1f} KiB/s @ {active} baud)"
        if verify:
            msg += f" | SHA-256 OK ({verify_sha256(ser, rfinal, local_path)[:12]}...)"
        log(msg)
    return 0


def main():
    p = argparse.ArgumentParser(description="Serial ZMODEM send/receive helper")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, src_opt, dst_opt in (
        ("send", "--local-file", "--remote-path"),
        ("recv", "--remote-file", "--local-path"),
    ):
        sp = sub.add_parser(name)
        sp.add_argument("--dev", required=True)
        sp.add_argument("--baud", type=int, default=115200)
        sp.add_argument("--max-baud", type=int, default=4000000)
        sp.add_argument("--no-auto-baud", dest="auto_baud", action="store_false")
        sp.add_argument("--timeout", type=float, default=60.0)
        sp.add_argument("--escape", action="store_true")
        sp.add_argument("--no-verify", action="store_true")
        sp.add_argument(src_opt, required=True)
        sp.add_argument(dst_opt, default="")
        sp.set_defaults(auto_baud=True)
    args = p.parse_args()
    try:
        return transfer(args, args.cmd)
    except KeyboardInterrupt:
        log("Aborted by user.")
        return 130
    except Exception as e:
        sys.stderr.write(f"ERROR: {e}\n")
        return 1


if __name__ == "__main__":
    sys.exit(main())
