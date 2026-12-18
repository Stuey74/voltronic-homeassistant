#!/usr/bin/env python3
"""Publish one poll's existing sensor states over a single MQTT connection."""
import json
import os
import sys


def publish_states(config, states, multiple):
    """Use the existing topic namespace, client ID prefix, QoS and retain flag."""
    server = config["server"]
    port = int(config["port"])
    topic = config["topic"]
    device = config["devicename"]
    client = config["clientid"]
    if not all(isinstance(v, str) and v for v in (server, topic, device, client)):
        raise ValueError("Incomplete MQTT configuration")
    if not 1 <= port <= 65535:
        raise ValueError("Invalid MQTT port")

    username = config.get("username") or ""
    password = config.get("password") or ""
    if password and not username:
        raise ValueError("Invalid MQTT credentials")
    auth = {"username": username, "password": password} if username else None

    messages = [
        {"topic": f"{topic}/sensor/{device}_{state['key']}",
         "payload": state["payload"], "qos": 0, "retain": False}
        for state in states
    ]
    if not messages:
        raise ValueError("Empty MQTT batch")
    multiple(messages, hostname=server, port=port,
             client_id=f"{client}-push-{os.getpid()}",
             keepalive=30, auth=auth)


def main():
    try:
        from paho.mqtt.publish import multiple
        with open(sys.argv[1], encoding="utf-8") as config_file:
            config = json.load(config_file)
        publish_states(config, json.load(sys.stdin), multiple)
    except Exception as exc:
        # Do not print exception text: it may contain addresses or credentials.
        print(f"Voltronic MQTT publisher: {type(exc).__name__}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
