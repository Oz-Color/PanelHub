"""Decode a tcpdump capture of Tangent Hub traffic (port 64246 on lo0) into readable messages.

Usage:  python3 tools/read_capture.py ~/Desktop/element.pcap
Prints Hub->app and app->Hub messages in time order, with parameter names from Livegrade's controls.xml.
"""
import struct, sys, xml.etree.ElementTree as ET

PORT = 64246
CONTROLS = ("/Applications/Livegrade.app/Contents/Frameworks/PomfortTangentWaveHIDDriver.framework/"
            "Resources/definitions/livegrade/controls.xml")
HUB = {0x01: "InitiateComms", 0x02: "ParameterChange", 0x03: "ParameterReset", 0x04: "ParameterValueRequest",
       0x05: "MenuChange", 0x06: "MenuReset", 0x08: "ActionOn", 0x09: "ModeChange", 0x0A: "Transport",
       0x0B: "ActionOff", 0x30: "UnmanagedPanelCapabilities", 0x31: "UnmanagedButtonDown",
       0x32: "UnmanagedButtonUp", 0x33: "UnmanagedEncoderChange", 0x34: "UnmanagedDisplayRefresh",
       0x35: "PanelConnectionState"}
APP = {0x81: "ApplicationDefinition", 0x82: "ParameterValue", 0x83: "MenuString", 0x84: "AllChange",
       0x85: "ModeValue", 0x86: "DisplayText", 0xA0: "UnmanagedPanelCapabilitiesRequest",
       0xA1: "UnmanagedDisplayWrite", 0xA2: "RenameControl", 0xA3: "HighlightControl", 0xA4: "IndicateControl",
       0xA5: "PanelConnectionStatesRequest"}
PANELS = {0x0A: "Wave", 0x0C: "Element-Tk", 0x0D: "Element-Mf", 0x0E: "Element-Kb", 0x0F: "Element-Bt", 0x11: "Ripple"}


def fields(msg):
    """Generic decode: 4-byte words, shown as int, plus any length-prefixed printable strings."""
    out, i = [], 4
    while i + 4 <= len(msg):
        n = struct.unpack(">I", msg[i:i + 4])[0]
        s = msg[i + 4:i + 4 + n]
        if 0 < n <= len(msg) - i - 4 and all(32 <= b < 127 for b in s):
            out.append(repr(s.decode())); i += 4 + n
        else:
            out.append(str(struct.unpack(">i", msg[i:i + 4])[0])); i += 4
    return " ".join(out)


def names():
    try:
        r = ET.parse(CONTROLS).getroot()
    except OSError:
        return {}
    return {int(e.get("id"), 16): e.findtext("Name") for e in r.iter() if e.get("id") and e.findtext("Name")}


def packets(path):
    """Yield (time, src_port, dst_port, tcp payload) from a pcap with loopback (NULL) link type."""
    d = open(path, "rb").read()
    endian = "<" if d[:4] == b"\xd4\xc3\xb2\xa1" else ">"
    link = struct.unpack(endian + "I", d[20:24])[0]
    off = 24
    while off + 16 <= len(d):
        sec, usec, incl, _ = struct.unpack(endian + "IIII", d[off:off + 16])
        pkt = d[off + 16:off + 16 + incl]
        off += 16 + incl
        ip = pkt[4:] if link == 0 else pkt[14:]  # NULL/loopback header is 4 bytes
        if not ip or ip[0] >> 4 != 4:
            continue  # IPv4 only (apps connect to 127.0.0.1)
        ihl = (ip[0] & 15) * 4
        if ip[9] != 6:
            continue
        tcp = ip[ihl:]
        sport, dport = struct.unpack(">HH", tcp[:4])
        payload = tcp[(tcp[12] >> 4) * 4:]
        if payload:
            yield sec + usec / 1e6, sport, dport, payload


def main(path):
    n = names()
    streams = {}  # direction -> buffer
    t0 = None
    for t, sport, dport, payload in packets(path):
        t0 = t0 or t
        to_app = sport == PORT
        key = (sport, dport)
        buf = streams.get(key, b"") + payload
        while len(buf) >= 4:
            ln = struct.unpack(">I", buf[:4])[0]
            if len(buf) < 4 + ln:
                break
            msg, buf = buf[4:4 + ln], buf[4 + ln:]
            cmd = struct.unpack(">I", msg[:4])[0]
            label = (HUB if to_app else APP).get(cmd, f"0x{cmd:02X}")
            detail = ""
            if to_app and cmd == 0x33 and len(msg) >= 16:
                pan, enc, inc = struct.unpack(">IIf", msg[4:16])
                detail = f"panel {pan} encoder {enc} {inc:+.4f}"
            elif to_app and cmd in (0x31, 0x32) and len(msg) >= 12:
                pan, btn = struct.unpack(">II", msg[4:12])
                detail = f"panel {pan} button {btn}"
            elif to_app and cmd == 0x01:
                w = struct.unpack(f">{(len(msg) - 4) // 4}I", msg[4:4 + (len(msg) - 4) // 4 * 4])
                detail = f"rev {w[0]} panels " + ", ".join(f"{PANELS.get(w[2 + 2*k], hex(w[2 + 2*k]))}=id {w[3 + 2*k]}" for k in range(w[1]))
            elif to_app and cmd == 0x0A and len(msg) >= 12:
                detail = "jog %d shuttle %d" % struct.unpack(">ii", msg[4:12])
            elif cmd in (0x02, 0x82) and len(msg) >= 12:
                pid, val = struct.unpack(">If", msg[4:12])
                detail = f"0x{pid:08X} {n.get(pid, '?'):24} {val:+.6f}"
            elif cmd in (0x03, 0x04, 0x08, 0x09, 0x0B) and len(msg) >= 8:
                pid = struct.unpack(">I", msg[4:8])[0]
                detail = f"0x{pid:08X} {n.get(pid, '')}"
            else:
                detail = fields(msg)
            print(f"{t - t0:8.3f} {'hub->app' if to_app else 'app->hub'} {label:22} {detail}")
        streams[key] = buf


if __name__ == "__main__":
    main(sys.argv[1])
