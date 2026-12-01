#!/usr/bin/env python3
"""Detect an ESP32-family chip, select its PlatformIO target, flash and read diagnostics."""
import argparse
import os
import re
import subprocess
import sys
import time

try:
    import serial
    from serial.tools import list_ports
except ImportError:
    print("Missing dependencies. Install with: python3 -m pip install platformio pyserial esptool")
    sys.exit(2)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CHIP_TARGETS = {
    "ESP32": ("esp32dev", "classic ESP32"),
    "ESP32-S2": ("esp32-s2-saola-1", "ESP32-S2"),
    "ESP32-S3": ("esp32-s3-devkitc-1", "ESP32-S3"),
    "ESP32-C3": ("esp32-c3-devkitm-1", "ESP32-C3"),
    "ESP32-C6": ("esp32-c6-devkitc-1", "ESP32-C6"),
}
USB_UART_IDS = {
    (0x1A86, 0x7523), (0x1A86, 0x5523),  # CH340/CH341
    (0x10C4, 0xEA60),                    # CP210x
    (0x0403, 0x6001),                    # FTDI
    (0x303A, 0x1001),                    # Espressif USB/JTAG
}

def find_ports():
    ports = list(list_ports.comports())
    likely = [p for p in ports if (p.vid, p.pid) in USB_UART_IDS
              or "espressif" in (p.manufacturer or "").lower()
              or "usb" in (p.description or "").lower()
              or "serial" in (p.description or "").lower()]
    return likely or ports

def choose_port(requested):
    if requested:
        return requested
    ports = find_ports()
    if not ports:
        raise RuntimeError("No serial port found. Connect the ESP by a USB data cable.")
    if len(ports) == 1:
        return ports[0].device
    print("Serial ports detected:")
    for i, p in enumerate(ports, 1):
        print(f"  {i}. {p.device} — {p.description}")
    choice = input("Select the ESP port number: ").strip()
    index = int(choice) - 1
    if index < 0 or index >= len(ports):
        raise RuntimeError("Invalid port selection.")
    return ports[index].device

def detect_chip(port):
    """Ask the ROM bootloader for its chip ID; try both esptool CLI spellings."""
    commands = [
        [sys.executable, "-m", "esptool", "--port", port, "--before", "default_reset", "chip_id"],
        [sys.executable, "-m", "esptool", "--port", port, "--before", "default_reset", "chip-id"],
    ]
    output = ""
    for command in commands:
        result = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)
        output += result.stdout
        if result.returncode == 0:
            break
    else:
        raise RuntimeError("Could not identify the ESP chip via its ROM bootloader. "
                           "Check the cable/driver, close serial monitors, then retry.\n" + output[-1800:])
    match = re.search(r"\b(ESP32(?:-S2|-S3|-C3|-C6)?)\b", output, re.IGNORECASE)
    if not match:
        raise RuntimeError("The connected chip is not a supported ESP32-family target. "
                           "Detected output:\n" + output[-1200:])
    chip = match.group(1).upper()
    if chip not in CHIP_TARGETS:
        raise RuntimeError(f"Detected {chip}, but this diagnostic currently has no build target for it.")
    return chip

def wait_for_boot(ser, timeout=30):
    print("Waiting for firmware boot message. If needed, press the board's EN/RESET button.")
    deadline = time.time() + timeout
    while time.time() < deadline:
        line = ser.readline().decode("utf-8", errors="replace").strip()
        if line:
            print(line)
            if '"event":"HARMONIE_DIAG_BOOT"' in line:
                return True
    return False

def main():
    parser = argparse.ArgumentParser(description="Auto-detect and diagnose supported ESP32-family boards")
    parser.add_argument("--port", help="Serial port, e.g. /dev/cu.usbserial-0001")
    parser.add_argument("--no-flash", action="store_true", help="Only connect and read diagnostics")
    args = parser.parse_args()

    port = choose_port(args.port)
    print(f"USB serial port: {port}")
    chip = detect_chip(port)
    env, label = CHIP_TARGETS[chip]
    print(f"Detected chip: {label}; PlatformIO target: {env}")

    if not args.no_flash:
        print("Building firmware...")
        subprocess.run(["pio", "run", "-e", env], cwd=ROOT, check=True)
        print("Flashing firmware...")
        subprocess.run(["pio", "run", "-e", env, "-t", "upload", "--upload-port", port],
                       cwd=ROOT, check=True)
    else:
        print("Flash skipped.")

    print("Opening serial monitor at 115200 baud. Press a remote key when the IR test starts.")
    counts = {"PASS": 0, "FAIL": 0, "NO_SIGNAL": 0}
    try:
        # Keep buffered boot output; user can press EN/RESET if upload reset timing was missed.
        with serial.Serial(port, 115200, timeout=1) as ser:
            if not wait_for_boot(ser):
                print("No boot marker received. Press EN/RESET now; waiting another 15 seconds.")
                if not wait_for_boot(ser, timeout=15):
                    raise RuntimeError("No diagnostic firmware boot message received.")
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
    print("Verify the radio supply is 3.3 V with a multimeter.")
    print("An nRF24 SPI pass does not prove compatibility with Logitech proprietary RF.")

if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, subprocess.CalledProcessError, OSError) as exc:
        print(f"ERROR: {exc}")
        sys.exit(1)
