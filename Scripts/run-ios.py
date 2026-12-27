"""Build, install and launch Zephyr from the current worktree."""

import json
import re
import subprocess
import sys
from pathlib import Path


def run(*args):
    subprocess.run(args, check=True)


def read_json(*args):
    return json.loads(subprocess.check_output(args))


def simulator_id():
    runtimes = read_json("xcrun", "simctl", "list", "devices", "available", "-j")["devices"]
    devices = [(runtime, d) for runtime, group in runtimes.items() if ".iOS-" in runtime
               for d in group if d["name"].startswith("iPhone") and "Duo" not in d["name"]]
    if not devices:
        sys.exit("No standard iPhone simulator available. Specify SIM=UDID to override.")

    def priority(item):
        runtime, device = item
        standard = bool(re.fullmatch(r"iPhone \d+", device["name"]))
        version = tuple(map(int, re.findall(r"\d+", runtime.split(".iOS-")[1])))
        return standard, version, device["state"] == "Booted"

    return max(devices, key=priority)[1]["udid"]


def device_id():
    devices = [d for d in read_json("xcrun", "xcdevice", "list")
               if d["platform"] == "com.apple.platform.iphoneos" and d["available"]
               and not d["simulator"]]
    if not devices:
        sys.exit("Connect and unlock a paired iPhone or iPad, or specify DEVICE=UDID.")
    if len(devices) > 1:
        for device in devices:
            print(device["name"], device["identifier"])
        sys.exit("Choose one with make ios-device DEVICE=UDID.")
    return devices[0]["identifier"]


def open_viewer(target):
    # Opening DeviceHub alone shows the device list, not the selected screen.
    developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
    hub = developer.parent / "Applications/DeviceHub.app"
    if hub.is_dir():
        run("open", "-a", hub, f"devices://device/open?id={target}")
    else:
        run("open", "-a", "Simulator", "--args", "-CurrentDeviceUDID", target)


def main(mode, identifier):
    simulator = mode == "simulator"
    target = identifier or (simulator_id() if simulator else device_id())
    platform = "iOS Simulator" if simulator else "iOS"
    build = ["xcodebuild", "-project", "Zephyr.xcodeproj", "-scheme", "Zephyr",
             "-destination", f"platform={platform},id={target}"]
    if not simulator:
        build.append("-allowProvisioningUpdates")
    run(*build, "-quiet", "build")
    settings = next(t["buildSettings"] for t in read_json(*build, "-showBuildSettings", "-json")
                    if t["target"] == "Zephyr")
    app = Path(settings["TARGET_BUILD_DIR"]) / settings["FULL_PRODUCT_NAME"]
    bundle = settings["PRODUCT_BUNDLE_IDENTIFIER"]
    if simulator:
        run("xcrun", "simctl", "bootstatus", target, "-b")
        open_viewer(target)
        run("xcrun", "simctl", "install", target, app)
        run("xcrun", "simctl", "launch", "--terminate-running-process", target, bundle)
    else:
        run("xcrun", "devicectl", "device", "install", "app", "--device", target, app)
        run("xcrun", "devicectl", "device", "process", "launch", "--device", target,
            "--terminate-existing", bundle)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
