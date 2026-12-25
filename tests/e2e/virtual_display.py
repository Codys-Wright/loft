"""A display that can be unplugged: asks the session's KWin for a virtual one
and keeps it until this process ends (KWin removes it with the connection).

    virtual_display.py NAME WIDTH HEIGHT

Speaks the Wayland wire protocol itself (zkde_screencast_unstable_v1); KWin
offers that to anyone only with KWIN_WAYLAND_NO_PERMISSION_CHECKS=1.
"""

import os
import socket
import struct
import sys

IFACE = "zkde_screencast_unstable_v1"
name, width, height = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])


def string(s: str) -> bytes:
    raw = s.encode() + b"\0"
    return struct.pack("<I", len(raw)) + raw + b"\0" * (-len(raw) % 4)


def request(obj: int, opcode: int, args: bytes) -> bytes:
    return struct.pack("<II", obj, (8 + len(args)) << 16 | opcode) + args


def events(sock):
    buf = b""
    while chunk := sock.recv(65536):
        buf += chunk
        while len(buf) >= 8:
            obj, word = struct.unpack_from("<II", buf)
            size = word >> 16
            if len(buf) < size:
                break
            yield obj, word & 0xFFFF, buf[8:size]
            buf = buf[size:]


REGISTRY, SYNC, CAST, STREAM = 2, 3, 4, 5
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))
sock.sendall(request(1, 1, struct.pack("<I", REGISTRY)) + request(1, 0, struct.pack("<I", SYNC)))
bound = False
print(os.getpid(), flush=True)
for obj, op, body in events(sock):
    if obj == 1 and op == 0:
        sys.exit(f"wayland error: {body[12:].decode(errors='replace')}")
    if obj == REGISTRY and op == 0:
        number, length = struct.unpack_from("<II", body)
        if body[8 : 8 + length - 1].decode() == IFACE:
            sock.sendall(request(REGISTRY, 0, struct.pack("<I", number) + string(IFACE) + struct.pack("<II", 2, CAST)))
            # stream_virtual_output(stream, name, width, height, scale 1.0, pointer hidden)
            sock.sendall(request(CAST, 3, struct.pack("<I", STREAM) + string(name) + struct.pack("<iiiI", width, height, 256, 1)))
            bound = True
    if obj == SYNC and not bound:
        sys.exit(f"KWin does not offer {IFACE}")
    if obj == STREAM:
        print({0: "closed", 1: "created", 2: "failed"}.get(op, op), body[4:].decode(errors="replace") if op == 2 else "", flush=True)
