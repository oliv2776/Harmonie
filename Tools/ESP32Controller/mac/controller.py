#!/usr/bin/env python3
"""Serial console for the Harmonie ESP32 IR/RF controller."""
import argparse
import pathlib
import re
import sys
import time

try:
    import serial
except ImportError:
    print("Install dependency: python3 -m pip install pyserial")
    sys.exit(2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, help="macOS serial port, e.g. /dev/cu.usbserial-XXXX")
    parser.add_argument("--baud", type=int, default=115200)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--listen-ir", action="store_true")
    modes.add_argument("--send-raw", metavar="FILE", help="Text file containing comma/space/newline separated microsecond durations")
    modes.add_argument("--rf-listen", nargs=2, metavar=("CHANNEL", "ADDRESS"))
    modes.add_argument("--rf-sniff-pair", nargs="?", const=150, type=int, metavar="DWELL_MS",
                       help="Balaye l'adresse d'appairage Harmony sur les 12 canaux (télécommande en mode appairage)")
    modes.add_argument("--ping", action="store_true")
    parser.add_argument("--khz", type=int, default=38)
    args = parser.parse_args()

    with serial.Serial(args.port, args.baud, timeout=1, write_timeout=3) as port:
        time.sleep(1.8)
        port.reset_input_buffer()
        if args.listen_ir:
            command = "IR_LISTEN"
        elif args.send_raw:
            raw = pathlib.Path(args.send_raw).read_text(encoding="utf-8")
            values = [int(x) for x in re.findall(r"\d+", raw)]
            if len(values) < 2 or len(values) > 240 or any(v < 1 or v > 65535 for v in values):
                raise ValueError("The raw file must contain 2–240 durations between 1 and 65535 microseconds.")
            if not 20 <= args.khz <= 60:
                raise ValueError("--khz must be between 20 and 60.")
            command = "IR_SEND_RAW," + str(args.khz) + "," + ",".join(map(str, values))
        elif args.rf_listen:
            channel, address = args.rf_listen
            command = f"RF_LISTEN,{int(channel)},{address}"
        elif args.rf_sniff_pair is not None:
            command = f"RF_SNIFF_PAIR,{args.rf_sniff_pair}"
        else:
            command = "PING"

        port.write((command + "\n").encode("ascii"))
        port.flush()
        print(f"> {command if len(command) < 140 else command[:137] + '...'}")
        if args.send_raw or args.ping:
            deadline = time.time() + 5
            while time.time() < deadline:
                line = port.readline().decode("utf-8", errors="replace").strip()
                if line:
                    print(line)
            return

        print("Listening. Ctrl+C to stop.")
        try:
            while True:
                line = port.readline().decode("utf-8", errors="replace").strip()
                if line:
                    print(line)
        except KeyboardInterrupt:
            stop = "IR_STOP" if args.listen_ir else "RF_STOP"
            port.write((stop + "\n").encode("ascii"))
            port.flush()
            print(f"\n> {stop}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, serial.SerialException) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(1)
