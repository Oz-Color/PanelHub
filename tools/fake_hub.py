"""Fake Tangent Hub: listens where Tangent Hub does and logs everything an app sends.

Quit Tangent Hub first (it owns the port), then:  .venv/bin/python fake_hub.py
Start Livegrade / Silverstack / Resolve / Daylight and enable Tangent panels in it.
Every frame is logged raw (hex) plus a best-effort decode, into logs/<time>.log.
"""
import atexit, datetime, pathlib, socket, struct, subprocess, sys

PORT = 64246
# shortcut: message IDs and panel type IDs are from memory of the Tangent Hub API doc;
# the raw hex log is the source of truth, fix these names once we have real captures.
APP_TO_HUB = {
    0x81: "ApplicationDefinition", 0x82: "ParameterValue", 0x83: "MenuString",
    0x84: "AllChange", 0x85: "ModeValue", 0x86: "DisplayText",
    0x87: "UnmanagedPanelCapabilitiesRequest", 0x88: "UnmanagedDisplayWrite",
    0x89: "RenameControl", 0x8A: "HighlightControl", 0x8B: "IndicateControl",
    0x8C: "PanelConnectionStatesRequest",
}
FAKE_PANELS = [(0x0C, 1), (0x0D, 2), (0x0E, 3), (0x0F, 4)]  # Element Tk, Mf, Kb, Bt (guessed type IDs)


def read_exact(conn, n):
    buf = b""
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("app disconnected")
        buf += chunk
    return buf


def send(conn, *ints):
    payload = b"".join(struct.pack(">I", i) for i in ints)
    conn.sendall(struct.pack(">I", len(payload)) + payload)


def decode(payload):
    """Split a payload into readable fields: ints, floats and length-prefixed strings."""
    if len(payload) < 4:
        return "(short frame)"
    cmd = struct.unpack(">I", payload[:4])[0]
    name = APP_TO_HUB.get(cmd, f"Unknown 0x{cmd:02X}")
    fields, i = [], 4
    while i + 4 <= len(payload):
        n = struct.unpack(">I", payload[i:i + 4])[0]
        s = payload[i + 4:i + 4 + n]
        # treat as string when the length fits and the bytes are printable
        if 0 < n <= len(payload) - i - 4 and all(32 <= b < 127 for b in s):
            fields.append(repr(s.decode()))
            i += 4 + n
        else:
            f = struct.unpack(">f", payload[i:i + 4])[0]
            fields.append(f"{n} (f={f:.4g})" if n > 0xFFFF else str(n))
            i += 4
    if i < len(payload):
        fields.append("+" + payload[i:].hex())
    return f"{name}: " + ", ".join(fields)


def main():
    logdir = pathlib.Path(__file__).parent / "logs"
    logdir.mkdir(exist_ok=True)
    logfile = (logdir / f"{datetime.datetime.now():%Y%m%d-%H%M%S}.log").open("w")

    def log(line):
        print(line)
        logfile.write(line + "\n")
        logfile.flush()

    srv = socket.socket()
    # no SO_REUSEADDR: on macOS it lets us bind beside the real Hub and silently steal its apps
    try:
        srv.bind(("", PORT))
    except OSError:
        sys.exit(f"Port {PORT} is busy: quit Tangent Hub first.")
    srv.listen()
    # Pomfort apps scan for a process named TangentHub before connecting: run a placeholder.
    decoy = subprocess.Popen([str(pathlib.Path(__file__).parent / "decoy" / "TangentHub")])
    atexit.register(decoy.terminate)
    log(f"Fake Hub listening on {PORT}. Log: {logfile.name}")
    while True:
        conn, addr = srv.accept()
        log(f"--- app connected from {addr}")
        # Real Hub speaks first: InitiateComms(protocolRev, numPanels, [type, id]...)
        send(conn, 0x01, 5, len(FAKE_PANELS), *[x for p in FAKE_PANELS for x in p])
        try:
            while True:
                n = struct.unpack(">I", read_exact(conn, 4))[0]
                payload = read_exact(conn, n)
                log(f"{datetime.datetime.now():%H:%M:%S.%f} {decode(payload)}")
                log(f"    raw {payload.hex()}")
        except ConnectionError as e:
            log(f"--- {e}")
        conn.close()


if __name__ == "__main__":
    main()
