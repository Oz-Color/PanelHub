"""Name every control on the Micro Color Panel, saved to controls.json.

Run:  .venv/bin/python map_controls.py
Touch a control (press a button, turn a knob, roll a trackball or turn its ring),
type the name printed on the panel, press Enter. Already named controls are skipped,
so you can stop any time (type q) and run it again later to carry on.
Empty name = skip this one for now.
"""
import json, pathlib, time
from panel import Panel

FILE = pathlib.Path(__file__).parent / "controls.json"


def drain(p):
    """Throw away reports queued while the user was typing (keeps button state in sync)."""
    end = time.monotonic() + 0.3
    while time.monotonic() < end:
        r = p.dev.read(65)
        if r:
            list(p.decode(bytes(r)))
        else:
            time.sleep(0.005)


def main():
    names = json.loads(FILE.read_text()) if FILE.exists() else {}
    p = Panel()
    print(f"Panel on. {len(names)} controls already named. Touch a control (q to quit).")
    try:
        for ev in p.events():
            kind, idx = ev[0], ev[1]
            if kind == "button" and not ev[2]:
                continue  # releases
            if kind == "ball":
                kind = "ring" if ev[4] and not (ev[2] or ev[3]) else "ball"
            if kind == "unknown":
                print("unrecognised report:", ev)
                continue
            key = f"{kind} {idx}"
            if key in names:
                continue
            name = input(f"{key}: name? ").strip()
            if name.lower() == "q":
                break
            if name:
                names[key] = name
                FILE.write_text(json.dumps(names, indent=2, sort_keys=True))
                print(f"  saved ({len(names)} named)")
            drain(p)
    except KeyboardInterrupt:
        pass
    finally:
        p.close()
    print(f"{len(names)} controls in {FILE.name}")


if __name__ == "__main__":
    import signal
    from panel import _interrupt
    signal.signal(signal.SIGTERM, _interrupt)  # a plain kill also hands the panel back idle
    main()
