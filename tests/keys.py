#!/usr/bin/env python3
"""keys.py - type at a QEMU guest, as a person at the keyboard would

A test helper for tests/grdos.sh, never part of VFD.

    keys.py MONITOR-SOCKET DEBUGCON-FILE SCRIPT OUTDIR

Talks to QEMU's monitor (QMP) on a Unix socket, and follows SCRIPT, a
line at a time:

    wait MARKER    wait for the line MARKER on the debug port (the guest
                   writes it to port E9h: QEMU's -debugcon)
    key K ...      press each key (QEMU's sendkey names: ctrl-alt-f12,
                   down, ret, esc, x)
    down K ...     each key goes down (QEMU's qcodes: ctrl, alt, f12);
                   a key already down goes down again, as a key held
                   down repeats
    up K ...       each key comes up
    until TEXT     wait until the text screen (B800:0000, 80x25) shows
                   TEXT
    gone TEXT      wait until the text screen no longer shows TEXT
    at ADDRESS     read the text screen at this hex address from now on
                   (default b8000; b0000 for mode 7, b8000 + a page's
                   start for another page)
    screen NAME    write the text screen to OUTDIR/NAME, a line a row:
                   "S|" when the row has a cell in attribute 70h (the
                   chooser's selected line), else " |", then the text
                   (CP437's lines and arrows as + = | ^ v)
    sleep SECONDS
    monitor CMD    one of QEMU's human monitor commands, as "change fd0
                   PATH raw" to put another disk in a floppy drive

Writes OUTDIR/keys.ok when the script is done; on a timeout it writes
the reason to OUTDIR/keys.err.  Exits when QEMU does.
"""

import json
import os
import re
import socket
import sys
import time

TIMEOUT = 60


class Monitor:
    """QEMU's machine protocol (QMP), with the human monitor's commands
    sent through it (human-monitor-command): each answer arrives whole,
    as one JSON object, never mixed with an echo or a prompt."""

    def __init__(self, path):
        end = time.time() + TIMEOUT
        while True:
            try:
                self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.s.connect(path)
                break
            except OSError:
                if time.time() > end:
                    raise
                time.sleep(0.1)
        self.f = self.s.makefile("rb")
        self.reply()                    # the greeting
        self.send({"execute": "qmp_capabilities"})

    def reply(self):
        while True:
            line = self.f.readline()
            if not line:
                raise EOFError("QEMU closed the monitor")
            msg = json.loads(line)
            if "event" not in msg:
                return msg

    def send(self, msg):
        self.s.sendall(json.dumps(msg).encode() + b"\n")
        r = self.reply()
        if "error" in r:
            raise OSError(str(r["error"]))
        return r.get("return")

    def cmd(self, text):
        return self.send({"execute": "human-monitor-command",
                          "arguments": {"command-line": text}})


BOX = {0xC9: "+", 0xBB: "+", 0xC8: "+", 0xBC: "+", 0xCD: "=", 0xBA: "|",
       0x18: "^", 0x19: "v"}


BASE = [0xb8000]


def screen(mon):
    out = mon.cmd("xp /2000hx 0x%x" % BASE[0])
    cells = []
    for line in out.splitlines():
        m = re.match(r"^\s*[0-9a-f]+:((?:\s+0x[0-9a-f]+)+)\s*$", line)
        if m:
            cells += [int(w, 16) for w in m.group(1).split()]
    rows = []
    for r in range(25):
        row = cells[r * 80:(r + 1) * 80]
        text = "".join(BOX.get(c & 0xFF, chr(c & 0xFF) if 32 <= (c & 0xFF) < 127 else ".")
                       for c in row)
        sel = "S" if any(c >> 8 == 0x70 for c in row) else " "
        rows.append(sel + "|" + text)
    return rows


def main():
    sock, dbg, script, outdir = sys.argv[1:5]
    mon = Monitor(sock)
    pos = 0
    for line in open(script):
        words = line.split()
        if not words or words[0].startswith("#"):
            continue
        op, args = words[0], words[1:]
        end = time.time() + TIMEOUT
        if op == "wait":
            while True:
                try:
                    with open(dbg, "rb") as f:
                        f.seek(pos)
                        data = f.read()
                except FileNotFoundError:
                    data = b""
                lines = data.split(b"\n")
                found = False
                at = pos
                for ln in lines[:-1]:
                    at += len(ln) + 1
                    if ln.decode("latin-1").strip() == args[0]:
                        pos = at
                        found = True
                        break
                if found:
                    break
                if time.time() > end:
                    fail(outdir, "no marker " + args[0])
                time.sleep(0.1)
        elif op == "key":
            for k in args:
                mon.cmd("sendkey " + k)
                time.sleep(0.3)
        elif op in ("down", "up"):
            for k in args:
                mon.send({"execute": "input-send-event", "arguments": {"events": [
                    {"type": "key", "data": {"down": op == "down",
                                             "key": {"type": "qcode", "data": k}}}]}})
                time.sleep(0.1)
        elif op == "until":
            text = " ".join(args)
            while not any(text in r for r in screen(mon)):
                if time.time() > end:
                    fail(outdir, "never on the screen: " + text)
                time.sleep(0.2)
        elif op == "gone":
            text = " ".join(args)
            while any(text in r for r in screen(mon)):
                if time.time() > end:
                    fail(outdir, "still on the screen: " + text)
                time.sleep(0.2)
        elif op == "screen":
            with open(os.path.join(outdir, args[0]), "w") as f:
                f.write("\n".join(screen(mon)) + "\n")
        elif op == "at":
            BASE[0] = int(args[0], 16)
        elif op == "sleep":
            time.sleep(float(args[0]))
        elif op == "monitor":
            out = mon.cmd(" ".join(args))
            if out and out.strip():
                fail(outdir, "monitor: " + out.strip())
        else:
            fail(outdir, "unknown: " + line)
    open(os.path.join(outdir, "keys.ok"), "w").close()


def fail(outdir, why):
    with open(os.path.join(outdir, "keys.err"), "w") as f:
        f.write(why + "\n")
    sys.exit(1)


try:
    main()
except (EOFError, ConnectionError, OSError) as e:
    fail(sys.argv[4], "monitor: %s" % e)
