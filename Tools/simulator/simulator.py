#!/usr/bin/env python3
"""Niko Home Control Hobby API simulator.

Lets you develop the app without touching the real controller. Runs an MQTT
broker-side client against a local Mosquitto instance and emulates the Hobby
API control service: answers `devices.list`, applies `devices.control`, and
publishes `devices.status` events.

Setup (macOS):
    brew install mosquitto
    ./make-certs.sh                     # self-signed TLS cert for localhost
    mosquitto -c mosquitto.conf         # broker on :8884, TLS, auth hobby/test-token
    pip3 install paho-mqtt && ./simulator.py

Then onboard the app with host `<your Mac's LAN IP>` and token `test-token`.
"""
import json
import ssl

import paho.mqtt.client as mqtt

HOST, PORT = "localhost", 8884
USERNAME, PASSWORD = "hobby", "test-token"

LIGHTS = {
    "11111111-0000-0000-0000-000000000001": {
        "Name": "Kitchen ceiling", "Model": "light", "Location": "Kitchen",
        "Properties": {"Status": "Off"},
    },
    "11111111-0000-0000-0000-000000000002": {
        "Name": "Dining table", "Model": "dimmer", "Location": "Kitchen",
        "Properties": {"Status": "On", "Brightness": "80", "Aligned": "True"},
    },
    "11111111-0000-0000-0000-000000000003": {
        "Name": "Sofa lamp", "Model": "dimmer", "Location": "Living room",
        "Properties": {"Status": "Off", "Brightness": "40", "Aligned": "True"},
    },
    "11111111-0000-0000-0000-000000000004": {
        "Name": "Hallway", "Model": "light", "Location": "Hallway",
        "Properties": {"Status": "On"},
    },
}


def device_message(uuid, light):
    return {
        "Uuid": uuid,
        "Name": light["Name"],
        "Model": light["Model"],
        "Type": "action",
        "Technology": "nikohomecontrol",
        "Identifier": uuid,
        "Online": "True",
        "Traits": [],
        "Properties": [{k: v} for k, v in light["Properties"].items()],
        "Parameters": [
            {"LocationId": "loc-" + light["Location"].lower().replace(" ", "-")},
            {"LocationName": light["Location"]},
            {"LocationIcon": "general"},
        ],
    }


def on_connect(client, userdata, flags, reason_code, properties=None):
    print(f"simulator connected: {reason_code}")
    client.subscribe("hobby/control/devices/cmd")


def on_message(client, userdata, msg):
    try:
        payload = json.loads(msg.payload)
    except ValueError:
        publish_error(client, "?", "INVALID_JSON_STRING", "Method is not correctly formatted")
        return
    method = payload.get("Method")
    print(f"< {method}")

    if method == "devices.list":
        response = {
            "Method": "devices.list",
            "Params": [{"Devices": [device_message(u, l) for u, l in LIGHTS.items()]}],
        }
        client.publish("hobby/control/devices/rsp", json.dumps(response))
    elif method == "devices.control":
        changed = []
        for param in payload.get("Params", []):
            for device in param.get("Devices", []):
                uuid = device.get("Uuid")
                light = LIGHTS.get(uuid)
                if light is None:
                    publish_error(client, method, "INTERNAL_ERROR",
                                  f"No device found with uuid = '{uuid}'")
                    continue
                applied = {}
                for prop in device.get("Properties", []):
                    for key, value in prop.items():
                        if key in ("Status", "Brightness"):
                            light["Properties"][key] = value
                            applied[key] = value
                if applied:
                    changed.append({"Uuid": uuid,
                                    "Properties": [{k: v} for k, v in applied.items()]})
        if changed:
            event = {"Method": "devices.status", "Params": [{"Devices": changed}]}
            client.publish("hobby/control/devices/evt", json.dumps(event))
            print(f"> devices.status {changed}")
    else:
        publish_error(client, method, "UNKNOWN_METHOD",
                      f"Method '{method}' not supported for topic '{msg.topic}'")


def publish_error(client, method, code, message):
    client.publish("hobby/control/devices/err", json.dumps({
        "Method": method, "ErrCode": code, "ErrMessage": message,
    }))


def main():
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="nhc-simulator")
    client.username_pw_set(USERNAME, PASSWORD)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    client.tls_set_context(context)
    client.on_connect = on_connect
    client.on_message = on_message
    client.connect(HOST, PORT)
    print(f"Hobby API simulator on {HOST}:{PORT} — {len(LIGHTS)} lights")
    client.loop_forever()


if __name__ == "__main__":
    main()
