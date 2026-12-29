import hashlib
import hmac
import json
import os
import sys
import types
import unittest
from pathlib import Path
from unittest import mock


class ClientError(Exception):
    def __init__(self, code):
        super().__init__(code)
        self.response = {"Error": {"Code": code}}


# The Lambda runtime provides boto3. Here a stand-in is enough.
aws = mock.MagicMock()
exceptions = types.ModuleType("botocore.exceptions")
exceptions.ClientError = ClientError
sys.modules["boto3"] = types.SimpleNamespace(client=lambda _name: aws)
sys.modules["botocore"] = types.ModuleType("botocore")
sys.modules["botocore.exceptions"] = exceptions
os.environ.update(INSTANCE_ID="i-1", QUEUE_URL="q", WEBHOOK_SECRET="hook", WAKE_SECRET="wake")
sys.path.insert(0, str(Path(__file__).parents[1] / "src/lambda"))
import wake  # noqa: E402

PUSH = {"ref": "refs/heads/main", "commits": [1], "repository": {"url": "u"}}
STOPPED = {"detail-type": "EC2 Instance State-change Notification"}


def webhook(payload, kind="push", signature=None):
    body = json.dumps(payload)
    good = hmac.new(b"hook", body.encode(), hashlib.sha256).hexdigest()
    return {
        "rawPath": "/github-webhook",
        "body": body,
        "headers": {
            "x-github-event": kind,
            "content-type": "application/json",
            "x-hub-signature-256": signature or f"sha256={good}",
        },
    }


class LambdaTest(unittest.TestCase):
    def setUp(self):
        aws.reset_mock(side_effect=True, return_value=True)

    def call(self, event):
        return wake.handler(event, None)["statusCode"]

    def test_push_is_queued_then_server_starts(self):
        self.assertEqual(self.call(webhook(PUSH)), 202)
        self.assertEqual([c[0] for c in aws.method_calls], ["send_message", "start_instances"])
        body = json.loads(aws.send_message.call_args.kwargs["MessageBody"])
        self.assertEqual(body["payload"], PUSH)

    def test_bad_signature_does_nothing(self):
        self.assertEqual(self.call(webhook(PUSH, signature="sha256=x")), 401)
        self.assertEqual(aws.method_calls, [])

    def test_other_events_do_nothing(self):
        self.assertEqual(self.call(webhook({}, "ping")), 200)
        self.assertEqual(self.call(webhook({}, "issues")), 202)
        self.assertEqual(aws.method_calls, [])

    def test_large_push_is_trimmed(self):
        self.call(webhook({**PUSH, "commits": ["x" * 300_000]}))
        self.assertLess(len(aws.send_message.call_args.kwargs["MessageBody"]), 1000)

    def test_push_while_stopping_is_accepted(self):
        aws.start_instances.side_effect = ClientError("IncorrectInstanceState")
        self.assertEqual(self.call(webhook(PUSH)), 202)

    def test_stopped_event_restarts_only_when_a_push_waits(self):
        for count, starts in (("0", 0), ("1", 1)):
            aws.reset_mock()
            aws.get_queue_attributes.return_value = {"Attributes": {"a": count}}
            wake.handler(STOPPED, None)
            self.assertEqual(aws.start_instances.call_count, starts)

    def test_wake_needs_the_secret(self):
        self.assertEqual(self.call({"rawPath": "/wake", "headers": {}}), 401)
        aws.start_instances.assert_not_called()
        event = {"rawPath": "/wake", "headers": {"x-wake-secret": "wake"}}
        self.assertEqual(self.call(event), 202)
        aws.start_instances.assert_called_once()


if __name__ == "__main__":
    unittest.main()
