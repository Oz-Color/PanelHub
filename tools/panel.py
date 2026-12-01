"""Blackmagic DaVinci Resolve Micro Color Panel (USB vid 0x1EDB pid 0xDA0F) driver.

Protocol, found by experiment (Dec 2026, firmware report 1 = 01155b3bfd020200):
- Feature report 10 = 1 switches the panel on (backlight on, input reports start). Idle = 0.
- Input report 2: 64-bit little-endian button mask, bit set while held.
- Input report 5: 3 trackballs x (X, Y, ring), each int32 LE delta, in steps of 4096.
- Input report 6: 16 x int32 LE knob deltas.
All movement is relative: add up every report, there is no absolute position.

Run directly to print decoded events:  .venv/bin/python panel.py
The panel is opened exclusively: Resolve loses it while this runs.
"""
import struct, sys, time
import hid

VID, PID = 0x1EDB, 0xDA0F
BALL_STEP = 4096


class Panel:
    def __init__(self):
        devs = hid.enumerate(VID, PID)
        if not devs:
            raise IOError("Micro Color Panel not found. Is it switched on and connected over USB?")
        self.dev = hid.device()
        self.dev.open_path(devs[0]["path"])
        self.dev.set_nonblocking(True)
        self.buttons = 0
        self._next_check = 0.0
        self.enable()

    def enable(self):
        self.dev.send_feature_report(b"\x0a\x01")

    def close(self):
        try:
            self.dev.send_feature_report(b"\x0a\x00")  # backlight off, hand the panel back idle
        finally:
            self.dev.close()

    def events(self):
        """Yield ('button', index, pressed) / ('ball', index, dx, dy, dring) / ('knob', index, delta)."""
        while True:
            now = time.monotonic()
            if now > self._next_check:
                # shortcut: we don't know if the panel times out; re-enable if it ever drops to 0
                self._next_check = now + 1
                try:
                    if bytes(self.dev.get_feature_report(10, 2))[1:2] == b"\x00":
                        self.enable()
                except OSError:
                    pass  # feature reads sometimes fail mid-stream; harmless
            r = self.dev.read(65)
            if not r:
                time.sleep(0.002)
                continue
            r = bytes(r)
            yield from self.decode(r)

    def decode(self, r):
        rid = r[0]
        if rid == 2 and len(r) >= 9:
            mask = int.from_bytes(r[1:9], "little")
            changed = mask ^ self.buttons
            self.buttons = mask
            for i in range(64):
                if changed >> i & 1:
                    yield ("button", i, bool(mask >> i & 1))
        elif rid == 5 and len(r) >= 37:
            v = struct.unpack_from("<9i", r, 1)
            for b in range(3):
                dx, dy, dring = (x // BALL_STEP for x in v[b * 3:b * 3 + 3])
                if dx or dy or dring:
                    yield ("ball", b, dx, dy, dring)
        elif rid == 6 and len(r) >= 65:
            for k, d in enumerate(struct.unpack_from("<16i", r, 1)):
                if d:
                    yield ("knob", k, d)
        else:
            yield ("unknown", rid, r.hex())


def _selftest():
    p = Panel.__new__(Panel)
    p.buttons = 0
    assert list(p.decode(bytes.fromhex("020010000000000000"))) == [("button", 12, True)]
    assert list(p.decode(bytes.fromhex("020000000000000000"))) == [("button", 12, False)]
    ball = bytes.fromhex("0500c0ffff" + "00" * 32)  # captured: left ball X = -16384
    assert list(p.decode(ball)) == [("ball", 0, -4, 0, 0)]
    knob = bytes.fromhex("0620c2ffff" + "00" * 60)  # captured: knob 0 = -15840
    assert list(p.decode(knob)) == [("knob", 0, -15840)]


def _interrupt(*_):
    raise KeyboardInterrupt


if __name__ == "__main__":
    import signal
    signal.signal(signal.SIGTERM, _interrupt)  # a plain kill also hands the panel back idle
    _selftest()
    p = Panel()
    print("Panel on. Move controls (Ctrl+C to stop).")
    try:
        for ev in p.events():
            print(*ev)
    except KeyboardInterrupt:
        pass
    finally:
        p.close()
