"""Capture the integration flow on a dedicated, idle Android emulator."""
from pathlib import Path
import os
import re
import subprocess
import sys
import time

os.chdir(Path(__file__).resolve().parents[1])
device = sys.argv[1]
if not re.fullmatch(r"emulator-\d+", device):
    raise SystemExit("Use a dedicated emulator, e.g. emulator-5554")
ev = Path("docs/release/evidence/android")
ev.mkdir(parents=True, exist_ok=True)
package = "com.xdjfx.lite"


def adb(*args):
    return subprocess.check_output(["adb", "-s", device, *args], timeout=12)


def in_app(*args):
    return adb("exec-out", "run-as", package, *args)


if adb("shell", "getprop", "ro.kernel.qemu").strip() != b"1":
    raise SystemExit("Expected an Android emulator")
if adb("shell", "pm", "list", "packages", package).strip() and "--replace-test-install" not in sys.argv:
    raise SystemExit("Use an empty emulator or --replace-test-install for your previous test installation")

command = ["fvm", "flutter", "test", "--no-pub", "-d", device, "-r", "expanded",
           "integration_test/repair_test.dart"]
captured = set()
with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                      bufsize=1, text=True) as task, (ev / "interaction.log").open("w") as log:
    for line in task.stdout:
        if "VM service" in line or "Observatory" in line:
            continue
        print(line, end="", flush=True)
        print(line, file=log, end="", flush=True)
        match = re.search(r"XJDFX-PREVIEW ([a-z-]+)", line)
        if not match:
            continue
        name = match[1]
        signal = "xjdfx-preview-" + name
        time.sleep(0.18)
        paths = in_app("find", "cache", "code_cache", "-name", signal).decode().splitlines()
        path = next((p for p in paths if p in ("cache/" + signal, "code_cache/" + signal)), None)
        if path is None:
            print("Missing", signal, paths[:2])
            continue
        data = adb("exec-out", "screencap", "-p")
        if not data.startswith(b"\x89PNG"):
            raise ValueError("No screenshot")
        (ev / (name + ".png")).write_bytes(data)
        captured.add(name)
        if name == "export":
            for ext, magic in [("png", b"\x89PNG"), ("pdf", b"%PDF")]:
                sample = str(Path(path).parent / ("xjdfx-sample." + ext))
                binary = in_app("cat", sample)
                if not binary.startswith(magic):
                    raise ValueError("Missing " + ext)
                (ev / ("handover." + ext)).write_bytes(binary)
                in_app("rm", "-f", sample)
        in_app("rm", "-f", path)
    rc = task.wait()
if rc or len(captured) != 16:
    raise SystemExit(f"Test exit {rc}, {len(captured)} scenes captured. Check interaction.log")
