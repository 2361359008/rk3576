#!/usr/bin/env python3
"""
factory_reset_key_monitor.py
Grabs adc-keys device exclusively. Long press (>=5s) triggers factory reset.
"""
import struct
import os
import sys
import time
import subprocess
import fcntl

# ---- config ----
DEVICE = "/dev/input/by-path/platform-adc-keys-event"
KEY_CODE = 115          # KEY_VOLUMEUP
LONG_PRESS_SEC = 5
RESET_SCRIPT = "/usr/local/bin/factory_reset.sh"
LOG_TAG = "factory_reset_monitor"
PRESS_HINT = "请按住5s以上即可进入恢复系统设置"
DESKTOP_USER = "ivicoo"
# ----------------

# input_event: struct { timeval(8+8), __u16 type, __u16 code, __s32 value }
EVENT_FMT = "llHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)

EV_SYN = 0
EV_KEY = 1
KEY_PRESS = 1
KEY_RELEASE = 0

# ioctl for EVIOCGRAB
EVIOCGRAB = 0x40044590

def log(msg):
    print(f"[factory_reset_monitor] {msg}", flush=True)
    subprocess.run(["logger", "-t", LOG_TAG, msg], check=False)

def show_desktop_hint():
    try:
        uid = subprocess.check_output(["id", "-u", DESKTOP_USER], text=True).strip()
    except Exception as e:
        log(f"Desktop hint skipped: cannot resolve user {DESKTOP_USER}: {e}")
        return

    runtime_dir = f"/run/user/{uid}"
    bus_path = f"{runtime_dir}/bus"
    if not os.path.exists(bus_path):
        log(f"Desktop hint skipped: DBus session bus not found: {bus_path}")
        return

    env = {
        **os.environ,
        "DISPLAY": os.environ.get("DISPLAY", ":0"),
        "XDG_RUNTIME_DIR": runtime_dir,
        "DBUS_SESSION_BUS_ADDRESS": f"unix:path={bus_path}",
    }
    try:
        result = subprocess.run(
            [
                "runuser",
                "-u",
                DESKTOP_USER,
                "--",
                "gdbus",
                "call",
                "--session",
                "--dest",
                "org.freedesktop.Notifications",
                "--object-path",
                "/org/freedesktop/Notifications",
                "--method",
                "org.freedesktop.Notifications.Notify",
                "Recovery",
                "0",
                "",
                "恢复系统设置",
                PRESS_HINT,
                "[]",
                "{}",
                "3000",
            ],
            env=env,
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
        )
        notification_id = "".join(ch for ch in result.stdout if ch.isdigit())
        if notification_id:
            subprocess.Popen(
                [
                    "runuser",
                    "-u",
                    DESKTOP_USER,
                    "--",
                    "sh",
                    "-c",
                    f"sleep 3; gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.CloseNotification {notification_id} >/dev/null 2>&1",
                ],
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
    except Exception as e:
        log(f"Desktop hint failed: {e}")

def wait_for_device():
    waited = 0
    while not os.path.exists(DEVICE) and waited < 60:
        log(f"Waiting for {DEVICE}...")
        time.sleep(1)
        waited += 1
    return os.path.exists(DEVICE)

def main():
    if not wait_for_device():
        log(f"Device {DEVICE} not found, exiting.")
        sys.exit(1)

    log(f"Monitoring {DEVICE} (long press {LONG_PRESS_SEC}s = factory reset)")

    fd = open(DEVICE, "rb", buffering=0)
    # Grab device exclusively so desktop doesn't see events
    fcntl.ioctl(fd, EVIOCGRAB, 1)
    log("Device grabbed exclusively.")

    press_time = 0.0

    try:
        while True:
            data = fd.read(EVENT_SIZE)
            if len(data) < EVENT_SIZE:
                continue
            sec, usec, etype, code, value = struct.unpack(EVENT_FMT, data)

            if etype != EV_KEY or code != KEY_CODE:
                continue

            if value == KEY_PRESS:
                press_time = time.time()
                log(f"Key pressed. {PRESS_HINT}")
                show_desktop_hint()

            elif value == KEY_RELEASE and press_time > 0:
                duration = time.time() - press_time
                log(f"Key released after {duration:.2f}s.")
                press_time = 0.0

                if duration >= LONG_PRESS_SEC:
                    log(f"Long press >= {LONG_PRESS_SEC}s confirmed! Triggering factory reset.")
                    fd.close()
                    os.execv("/bin/bash", ["/bin/bash", RESET_SCRIPT])
                else:
                    log(f"Short press ignored. {PRESS_HINT}")
                    show_desktop_hint()

    except KeyboardInterrupt:
        pass
    finally:
        try:
            fcntl.ioctl(fd, EVIOCGRAB, 0)
            fd.close()
        except Exception:
            pass

if __name__ == "__main__":
    main()
