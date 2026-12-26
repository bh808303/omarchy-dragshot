#!/usr/bin/env python3
"""Sends a real left click at the cursor for every line read on stdin.

While a session is armed the left button is claimed by Dragshot, so a click
that turned out not to be a drag has to be given back. This speaks just enough
of the Wayland wire protocol to do that through zwlr_virtual_pointer_v1; the
compositor then routes it like any other click (menus, bar, popups included).
Prints "ready" once it can click, and exits when stdin closes.
"""
import os
import select
import socket
import struct
import sys
import time

MANAGER = b"zwlr_virtual_pointer_manager_v1"
DISPLAY, REGISTRY, SYNC, MANAGER_ID, POINTER, CREATED = 1, 2, 3, 4, 5, 6
BTN_LEFT = 272


def request(sock, obj, opcode, payload=b""):
    sock.sendall(struct.pack("=II", obj, (8 + len(payload)) << 16 | opcode) + payload)


def wait(sock, callback):
    """Reads events until this sync is answered; returns the manager's number."""
    buffer, manager = b"", None
    while True:
        chunk = sock.recv(65536)
        if not chunk:
            sys.exit("the compositor hung up")
        buffer += chunk
        while len(buffer) >= 8:
            obj, word = struct.unpack_from("=II", buffer)
            size, opcode = word >> 16, word & 0xFFFF
            if size < 8:
                sys.exit("unexpected data from the compositor")
            if len(buffer) < size:
                break
            body, buffer = buffer[8:size], buffer[size:]
            if obj == DISPLAY and opcode == 0:
                sys.exit("the compositor refused a request")
            if obj == REGISTRY and opcode == 0:
                number, length = struct.unpack_from("=II", body)
                if body[8:8 + length - 1] == MANAGER:
                    manager = number
            elif obj == callback:
                return manager


def main():
    name = os.environ.get("WAYLAND_DISPLAY", "wayland-0")
    path = name if name.startswith("/") else os.path.join(os.environ["XDG_RUNTIME_DIR"], name)
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(path)
    request(sock, DISPLAY, 1, struct.pack("=I", REGISTRY))
    request(sock, DISPLAY, 0, struct.pack("=I", SYNC))

    manager = wait(sock, SYNC)
    if manager is None:
        print("no virtual pointer support", file=sys.stderr)
        return 1

    interface = MANAGER + b"\0"
    padded = interface + b"\0" * (-len(interface) % 4)
    request(sock, REGISTRY, 0, struct.pack("=II", manager, len(interface)) + padded
            + struct.pack("=II", 1, MANAGER_ID))
    request(sock, MANAGER_ID, 0, struct.pack("=II", 0, POINTER))
    # Only ready once the compositor has the pointer: it is told apart by name.
    request(sock, DISPLAY, 0, struct.pack("=I", CREATED))
    wait(sock, CREATED)
    print("ready", flush=True)

    while True:
        readable, _, _ = select.select([sock, 0], [], [])
        if sock in readable and not sock.recv(65536):
            return 1
        if 0 in readable:
            data = os.read(0, 4096)
            if not data:
                return 0
            for _ in range(data.count(b"\n")):
                for state in (1, 0):
                    now = time.clock_gettime_ns(time.CLOCK_MONOTONIC) // 1000000 & 0xFFFFFFFF
                    request(sock, POINTER, 2, struct.pack("=III", now, BTN_LEFT, state))
                    request(sock, POINTER, 4)


if __name__ == "__main__":
    sys.exit(main())
