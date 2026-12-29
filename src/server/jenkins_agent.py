#!/usr/bin/python3
"""Runs on the Jenkins server.

1. Takes pushes from SQS and gives them to Jenkins on localhost.
2. Powers the server off when nobody has used it for IDLE minutes.

"Used" means: a build is running or waiting, a push arrived, or somebody
has Jenkins open in a browser.
"""
import json
import os
import subprocess
import time
import urllib.request

REGION = os.environ["AWS_REGION"]
QUEUE_URL = os.environ["QUEUE_URL"]
IDLE_PARAMETER = os.environ["IDLE_PARAMETER"]
STATUS_FILE = "/var/lib/jenkins/busy-status"
JENKINS = "http://127.0.0.1:8080"


def log(text):
    print(text, flush=True)


def aws(*args):
    out = subprocess.run(
        ["aws", *args, "--region", REGION, "--output", "json"],
        check=True, capture_output=True, text=True, timeout=60,
    ).stdout
    return json.loads(out) if out.strip() else {}


def idle_limit():
    try:
        value = aws("ssm", "get-parameter", "--name", IDLE_PARAMETER)
        return int(value["Parameter"]["Value"]) * 60
    except Exception as err:
        log(f"cannot read idle setting, using 30 minutes: {err}")
        return 30 * 60


def building():
    """busy_status.groovy writes this file every 10 seconds."""
    try:
        if time.time() - os.path.getmtime(STATUS_FILE) > 120:
            return False  # Jenkins is down or stuck
        with open(STATUS_FILE) as f:
            return f.read().strip() == "busy"
    except FileNotFoundError:
        return False


def browser_open():
    out = subprocess.run(
        ["ss", "-Htn", "state", "established", "sport = :8080"],
        check=True, capture_output=True, text=True, timeout=10,
    ).stdout
    return bool(out.strip())


def jenkins_ready():
    try:
        with urllib.request.urlopen(JENKINS + "/login", timeout=5) as res:
            return res.status == 200
    except OSError:
        return False


def deliver(body):
    message = json.loads(body)
    request = urllib.request.Request(
        JENKINS + "/github-webhook/",
        data=json.dumps(message["payload"]).encode(),
        headers={
            "Content-Type": "application/json",
            "X-GitHub-Event": "push",
            "X-GitHub-Delivery": message["delivery"],
        },
    )
    with urllib.request.urlopen(request, timeout=30):
        pass


def take_pushes(wait):
    """Returns True if at least one push was given to Jenkins."""
    if not jenkins_ready():
        time.sleep(wait)
        return False
    found = aws(
        "sqs", "receive-message", "--queue-url", QUEUE_URL,
        "--max-number-of-messages", "10", "--wait-time-seconds", str(wait),
    ).get("Messages", [])
    done = False
    for msg in found:
        try:
            deliver(msg["Body"])
        except Exception as err:
            # Stays in the queue: retried after 60 s, set aside after 5 tries.
            log(f"Jenkins did not accept a push: {err}")
            continue
        aws("sqs", "delete-message", "--queue-url", QUEUE_URL,
            "--receipt-handle", msg["ReceiptHandle"])
        log("push delivered to Jenkins")
        done = True
    return done


def step(last_used, limit):
    """One round. Returns the new last-used time, or None to power off."""
    try:
        if building() or browser_open():
            last_used = time.monotonic()
        if take_pushes(10):
            last_used = time.monotonic()
    except Exception as err:
        log(f"error, will retry: {err}")
        time.sleep(10)
    if time.monotonic() - last_used >= limit:
        return None
    return last_used


def main():
    limit = idle_limit()
    log(f"will power off after {limit // 60} idle minutes")
    last_used = time.monotonic()
    while last_used is not None:
        last_used = step(last_used, limit)
    log("idle, powering off")
    subprocess.run(["systemctl", "poweroff"], check=True)


if __name__ == "__main__":
    main()
