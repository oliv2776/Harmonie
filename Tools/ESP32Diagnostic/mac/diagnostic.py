#!/usr/bin/env python3
"""Build, flash and collect USB serial diagnostics for Harmonie ESP32."""
import argparse
import glob
import os
import subprocess
import sys
import time

try:
    import serial
    from serial.tools import list_ports
except ImportError:
    print("Missing pyserial. Install with: python3 -m pip install pyserial")
    sys.exit(2)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ENV = "esp32dev"

def find_ports():
    ports = list(list_ports.comports())
    candidates = [p for p in ports if any(x in (p.description or "").lower()
                   for x in ("usb", "serial", "uart", "cp210", "ch340", "silicon", "espressif"))]
    return candidates or ports

def choose_port(requested):
    if requested:
        return requested
    ports = find_ports()
    if not ports:
        raise RuntimeError("No serial port found. Connect the ESP32 with a USB data cable.")
    if len(ports) == 1:
        return ports[0].device
    print("Available serial ports:")
    for i, p in enumerate(ports, 1):
        print(f"  {i}. {p.device} — {p.description}")
    choice = input("Select ESP32 port number: ").strip()
    return ports[int(choice) - 1].device

def main():
    parser = argparse.ArgumentParser(description="Harmonie ESP32: automatic build, flash and USB diagnostics")
    parser.add_argument("--port", help="Serial port, e.g. /dev/cu.usbserial-0001")
    parser.add_argument("--no-flash", action="store_true", help="Only connect and read diagnostics")
    args = parser.parse_args()

    port = choose_port(args.port)
    print(f"\n[1/3] ESP32 port: {port}")

    if not args.no_flash:
        print("[2/3] Building and flashing firmware (PlatformIO)...")
        subprocess.run(["pio", "run", "-e", ENV], cwd=ROOT, check=True)
        subprocess.run(["pio", "run", "-e", ENV, "-t", "upload", "--upload-port", port],
                       cwd=ROOT, check=True)
    else:
        print("[2/3] Flash skipped.")

    print("[3/3] Reading USB serial output at 115200 baud. Press a Logitech remote key when asked.")
    print("Stop with Ctrl+C. Results marked NO_SIGNAL are not electrical failures.")
    time.sleep(1.5)
    counts = {"PASS": 0, "FAIL": 0, "NO_SIGNAL": 0}
    try:
        with serial.Serial(port, 115200, timeout=1) as ser:
            ser.reset_input_buffer()
            deadline = time.time() + 55
            while time.time() < deadline:
                line = ser.readline().decode("utf-8", errors="replace").strip()
                if not line:
                    continue
                print(line)
                for status in counts:
                    if f'"status":"{status}"' in line:
                        counts[status] += 1
                if '"event":"DIAGNOSTICS_DONE"' in line:
                    break
    except KeyboardInterrupt:
        print("\nStopped by user.")
    print("\n===== SUMMARY =====")
    for status, count in counts.items():
        print(f"{status}: {count}")
    print("Note: supply voltage is not measured by this firmware; verify 3.3 V with a multimeter.")
    print("Note: Logitech proprietary RF compatibility is not tested by the nRF24 SPI check.")

if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, subprocess.CalledProcessError, OSError) as exc:
        print(f"ERROR: {exc}")
        sys.exit(1)
