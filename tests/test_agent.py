import http.server
import json
import os
import sys
import threading
import unittest
from pathlib import Path
from unittest import mock

os.environ.update(AWS_REGION="r", QUEUE_URL="q", IDLE_PARAMETER="p")
sys.path.insert(0, str(Path(__file__).parents[1] / "src/server"))
import jenkins_agent as agent  # noqa: E402

LIMIT = 1800
MESSAGE = {
    "Body": json.dumps({"delivery": "d", "payload": {"ref": "main"}}),
    "ReceiptHandle": "h",
}


class FakeJenkins(http.server.BaseHTTPRequestHandler):
    status = 200
    received = []

    def do_GET(self):
        self.send_response(200)
        self.end_headers()

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.received.append((self.path, self.headers["X-GitHub-Event"], body))
        self.send_response(self.status)
        self.end_headers()

    def log_message(self, *_args):
        pass


class AgentTest(unittest.TestCase):
    def setUp(self):
        FakeJenkins.status = 200
        FakeJenkins.received.clear()
        server = http.server.HTTPServer(("127.0.0.1", 0), FakeJenkins)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

        self.messages, self.deleted = [], []
        self.clock = mock.Mock(monotonic=mock.Mock(return_value=0))
        self.building = mock.Mock(return_value=False)
        self.browser = mock.Mock(return_value=False)
        patcher = mock.patch.multiple(
            agent, JENKINS=f"http://127.0.0.1:{server.server_port}", aws=self.aws,
            time=self.clock, building=self.building, browser_open=self.browser,
            log=mock.Mock(),
        )
        patcher.start()
        self.addCleanup(patcher.stop)

    def aws(self, _service, action, *_args):
        if action == "receive-message":
            found, self.messages = self.messages, []
            return {"Messages": found}
        self.deleted.append(action)
        return {}

    def step_at(self, now):
        self.clock.monotonic.return_value = now
        return agent.step(0, LIMIT)

    def test_powers_off_only_after_the_limit(self):
        self.assertEqual(self.step_at(LIMIT - 1), 0)
        self.assertIsNone(self.step_at(LIMIT))

    def test_build_or_browser_keeps_it_on(self):
        for sign in (self.building, self.browser):
            sign.return_value = True
            self.assertEqual(self.step_at(LIMIT), LIMIT)
            sign.return_value = False

    def test_push_is_delivered_and_resets_the_timer(self):
        self.messages = [MESSAGE]
        self.assertEqual(self.step_at(LIMIT), LIMIT)
        self.assertEqual(FakeJenkins.received, [("/github-webhook/", "push", {"ref": "main"})])
        self.assertEqual(self.deleted, ["delete-message"])

    def test_refused_push_stays_in_the_queue(self):
        FakeJenkins.status = 500
        self.messages = [MESSAGE]
        self.step_at(1)
        self.assertEqual(self.deleted, [])

    def test_aws_error_does_not_stop_the_power_off(self):
        with mock.patch.object(agent, "aws", side_effect=RuntimeError("down")):
            self.assertIsNone(self.step_at(LIMIT))


if __name__ == "__main__":
    unittest.main()
