#!/usr/bin/env python3
# Prints the OBS recording state (off, recording, paused) one per line on change.
# Reads commands on stdin: start, stop, toggle (pause or resume).
# Talks to obs-websocket (protocol v5); start launches OBS in the tray if it is not running.
import base64
import hashlib
import json
import os
import subprocess
import sys
import threading
import time

from websockets.sync.client import connect

CONFIG = os.path.expanduser(
    "~/.var/app/com.obsproject.Studio/config/obs-studio/plugin_config/obs-websocket/config.json"
)
OUTPUTS_EVENTS = 1 << 6
STATES = {
    "OBS_WEBSOCKET_OUTPUT_STARTED": "recording",
    "OBS_WEBSOCKET_OUTPUT_RESUMED": "recording",
    "OBS_WEBSOCKET_OUTPUT_PAUSED": "paused",
    "OBS_WEBSOCKET_OUTPUT_STOPPED": "off",
}

ws = None
last = None


def say(state):
    global last
    if state != last:
        last = state
        print(state, flush=True)


def b64sha(text):
    return base64.b64encode(hashlib.sha256(text.encode()).digest()).decode()


def request(kind):
    return json.dumps({"op": 6, "d": {"requestType": kind, "requestId": kind}})


REQUESTS = {"start": "StartRecord", "stop": "StopRecord", "toggle": "ToggleRecordPause"}
OBS = ["flatpak", "run", "com.obsproject.Studio",
       "--startrecording", "--minimize-to-tray", "--disable-shutdown-check"]


def read_commands():
    launched = 0.0
    for line in sys.stdin:
        cmd = line.strip()
        if ws and cmd in REQUESTS:
            try:
                ws.send(request(REQUESTS[cmd]))
            except Exception:
                pass
        elif cmd == "start" and time.time() - launched > 20:  # OBS takes a while to come up
            launched = time.time()
            subprocess.Popen(OBS, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True)
    os._exit(0)  # the shell went away


def session():
    global ws
    with open(CONFIG) as f:
        cfg = json.load(f)
    with connect(f"ws://127.0.0.1:{cfg['server_port']}", open_timeout=2) as conn:
        hello = json.loads(conn.recv())["d"]
        identify = {"rpcVersion": 1, "eventSubscriptions": OUTPUTS_EVENTS}
        auth = hello.get("authentication")
        if auth:
            secret = b64sha(cfg["server_password"] + auth["salt"])
            identify["authentication"] = b64sha(secret + auth["challenge"])
        conn.send(json.dumps({"op": 1, "d": identify}))
        conn.recv()  # Identified; a bad password closes the socket here
        ws = conn
        conn.send(request("GetRecordStatus"))
        for raw in conn:
            msg = json.loads(raw)
            d = msg["d"]
            if msg["op"] == 7 and d["requestType"] == "GetRecordStatus":
                data = d.get("responseData", {})
                say("paused" if data.get("outputPaused") else "recording" if data.get("outputActive") else "off")
            elif msg["op"] == 5 and d["eventType"] == "RecordStateChanged":
                state = STATES.get(d["eventData"]["outputState"])
                if state:
                    say(state)


threading.Thread(target=read_commands, daemon=True).start()
say("off")
while True:
    try:
        session()
    except Exception:
        pass
    ws = None
    say("off")
    time.sleep(3)  # OBS closed or websocket off; retry
