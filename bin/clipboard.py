#!/usr/bin/env python3
"""Puts files on the clipboard: clipboard.py FILE...

wl-copy offers one kind of content. Programs that take files want a URI list,
but Claude Code's Ctrl+V reads the plain text and only recognizes paths in it,
so this offers both. Speaks just enough of the Wayland wire protocol for the
data-control extension. Returns once the files are on the clipboard and leaves
a small process behind to serve them until something else is copied.
"""
import os
import socket
import struct
import sys
import urllib.parse

MANAGERS = (b"ext_data_control_manager_v1", b"zwlr_data_control_manager_v1")
DISPLAY, REGISTRY, SYNC, SEAT, MANAGER, SOURCE, DEVICE, SYNC2 = range(1, 9)


def request(sock, obj, opcode, payload=b""):
    sock.sendall(struct.pack("=II", obj, (8 + len(payload)) << 16 | opcode) + payload)


def string(value):
    value += b"\0"
    return struct.pack("=I", len(value)) + value + b"\0" * (-len(value) % 4)


class Events:
    def __init__(self, sock):
        self.sock, self.buffer, self.fds = sock, b"", []

    def next(self):
        while True:
            if len(self.buffer) >= 8:
                obj, word = struct.unpack_from("=II", self.buffer)
                size = word >> 16
                if size < 8:
                    raise OSError("bad message")
                if len(self.buffer) >= size:
                    body, self.buffer = self.buffer[8:size], self.buffer[size:]
                    return obj, word & 0xFFFF, body
            data, fds, _, _ = socket.recv_fds(self.sock, 65536, 16)
            if not data:
                raise OSError("compositor went away")
            self.buffer += data
            self.fds += fds


def main(paths):
    paths = [os.path.abspath(path) for path in paths]
    text = "\n".join(paths).encode()
    uris = "".join("file://" + urllib.parse.quote(path) + "\r\n" for path in paths).encode()
    content = {b"text/uri-list": uris}
    for mime in (b"text/plain;charset=utf-8", b"text/plain", b"UTF8_STRING", b"STRING", b"TEXT"):
        content[mime] = text

    name = os.environ.get("WAYLAND_DISPLAY", "wayland-0")
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(5)
    sock.connect(name if name.startswith("/") else os.path.join(os.environ["XDG_RUNTIME_DIR"], name))
    events = Events(sock)
    request(sock, DISPLAY, 1, struct.pack("=I", REGISTRY))
    request(sock, DISPLAY, 0, struct.pack("=I", SYNC))
    found = {}
    while True:
        obj, opcode, body = events.next()
        if obj == SYNC:
            break
        if obj == REGISTRY and opcode == 0:
            number, length = struct.unpack_from("=II", body)
            found.setdefault(body[8:8 + length - 1], number)
    manager = next((m for m in MANAGERS if m in found), None)
    if manager is None or b"wl_seat" not in found:
        raise OSError("the compositor has no clipboard control")

    for interface, new_id in ((b"wl_seat", SEAT), (manager, MANAGER)):
        request(sock, REGISTRY, 0, struct.pack("=I", found[interface]) + string(interface) + struct.pack("=II", 1, new_id))
    request(sock, MANAGER, 0, struct.pack("=I", SOURCE))
    for mime in content:
        request(sock, SOURCE, 0, string(mime))
    request(sock, MANAGER, 1, struct.pack("=II", DEVICE, SEAT))
    request(sock, DEVICE, 0, struct.pack("=I", SOURCE))
    request(sock, DISPLAY, 0, struct.pack("=I", SYNC2))

    synced = False
    while True:
        obj, opcode, body = events.next()
        if obj == DISPLAY and opcode == 0:
            raise OSError("the compositor refused: " + repr(body))
        if obj == SYNC2 and not synced:
            # The files are on the clipboard: let the caller go on.
            synced = True
            if os.fork():
                os._exit(0)
            os.setsid()
            null = os.open(os.devnull, os.O_RDWR)
            for stream in (0, 1, 2):
                os.dup2(null, stream)
            sock.settimeout(None)
        elif obj == SOURCE and opcode == 0:
            length = struct.unpack_from("=I", body)[0]
            with os.fdopen(events.fds.pop(0), "wb") as pipe:
                try:
                    pipe.write(content.get(body[4:4 + length - 1], b""))
                    pipe.flush()
                except OSError:
                    pass
        elif obj == SOURCE and opcode == 1:
            return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, KeyError) as error:
        sys.exit("clipboard: %s" % error)
