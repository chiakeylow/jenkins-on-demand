"""Check a GitHub push, save it in SQS, then start the Jenkins server."""
import base64
import hashlib
import hmac
import json
import os

import boto3
from botocore.exceptions import ClientError

ec2 = boto3.client("ec2")
sqs = boto3.client("sqs")

INSTANCE_ID = os.environ["INSTANCE_ID"]
QUEUE_URL = os.environ["QUEUE_URL"]
SECRET = os.environ["WEBHOOK_SECRET"].encode()
WAKE_SECRET = os.environ["WAKE_SECRET"].encode()
MAX_BYTES = 240_000  # below the 256 KB queue message limit


def reply(code, text):
    return {"statusCode": code, "body": text}


def start_server():
    try:
        ec2.start_instances(InstanceIds=[INSTANCE_ID])
    except ClientError as err:
        if err.response["Error"]["Code"] != "IncorrectInstanceState":
            raise
        # Still stopping. The "stopped" event runs this Lambda again.
        print("server is still stopping; will start after it has stopped")


def on_stopped():
    attrs = sqs.get_queue_attributes(
        QueueUrl=QUEUE_URL,
        AttributeNames=[
            "ApproximateNumberOfMessages",
            "ApproximateNumberOfMessagesNotVisible",
        ],
    )["Attributes"]
    if sum(int(v) for v in attrs.values()) > 0:
        print("a push is waiting; starting again")
        start_server()


def pack(delivery, payload):
    body = json.dumps({"delivery": delivery, "payload": payload})
    if len(body.encode()) > MAX_BYTES:
        # Jenkins needs the repo and branch, not the list of commits.
        slim = {**payload, "commits": [], "head_commit": None}
        body = json.dumps({"delivery": delivery, "payload": slim})
    return body


def on_webhook(event):
    raw = event.get("body") or ""
    raw = base64.b64decode(raw) if event.get("isBase64Encoded") else raw.encode()
    headers = {k.lower(): v for k, v in event.get("headers", {}).items()}

    good = "sha256=" + hmac.new(SECRET, raw, hashlib.sha256).hexdigest()
    given = headers.get("x-hub-signature-256", "")
    if not hmac.compare_digest(good.encode(), given.encode()):
        return reply(401, "bad signature")

    kind = headers.get("x-github-event")
    if kind == "ping":
        return reply(200, "pong")
    if kind != "push":
        return reply(202, "ignored: not a push")
    if not headers.get("content-type", "").startswith("application/json"):
        return reply(415, "set the webhook content type to application/json")

    # Save first, so the push is not lost if the start fails.
    sqs.send_message(
        QueueUrl=QUEUE_URL,
        MessageBody=pack(headers.get("x-github-delivery", ""), json.loads(raw)),
    )
    start_server()
    return reply(202, "push queued, Jenkins is starting")


def on_wake(event):
    headers = {k.lower(): v for k, v in event.get("headers", {}).items()}
    given = headers.get("x-wake-secret", "")
    if not hmac.compare_digest(WAKE_SECRET, given.encode()):
        return reply(401, "bad secret")
    start_server()
    return reply(202, "starting")


def handler(event, _context):
    if event.get("detail-type") == "EC2 Instance State-change Notification":
        return on_stopped()
    if event.get("rawPath") == "/wake":
        return on_wake(event)
    return on_webhook(event)
