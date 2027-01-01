import contextlib
import http.server
import importlib.util
import io
import json
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("indexnow", ROOT / "site/indexnow.py")
indexnow = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(indexnow)


class IndexNowTests(unittest.TestCase):
    def test_slow_response_headers_are_a_transient_failure(self):
        class SlowResponse(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                time.sleep(0.1)
                self.send_response(202)
                self.end_headers()

            def log_message(self, *args):
                pass

        self.assert_transient_response(SlowResponse, response_timeout=0.02)

    def test_connection_closed_before_response_headers_is_a_transient_failure(self):
        class Disconnect(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                self.rfile.read(int(self.headers["Content-Length"]))
                self.close_connection = True

        self.assert_transient_response(Disconnect, response_timeout=2)

    def assert_transient_response(self, handler, response_timeout):
        server = http.server.HTTPServer(("127.0.0.1", 0), handler)
        worker = threading.Thread(target=server.handle_request, daemon=True)
        worker.start()
        original_open = indexnow.urllib.request.urlopen
        output = io.StringIO()
        try:
            with patch.object(indexnow, "ENDPOINT", f"http://127.0.0.1:{server.server_port}/"), \
                    patch.object(indexnow.sys, "argv", ["indexnow.py"]), \
                    patch.object(indexnow.urllib.request, "urlopen",
                                 side_effect=lambda request, timeout: original_open(request, timeout=response_timeout)), \
                    contextlib.redirect_stdout(output):
                self.assertEqual(indexnow.main(), 0)
            self.assertIn("::warning::IndexNow was unreachable", output.getvalue())
        finally:
            worker.join(timeout=2)
            server.server_close()

    def test_dry_run_lists_all_languages_without_a_request(self):
        output = io.StringIO()
        with patch.object(indexnow.sys, "argv", ["indexnow.py", "--dry-run"]), \
                patch.object(indexnow.urllib.request, "urlopen") as request, \
                contextlib.redirect_stdout(output):
            self.assertEqual(indexnow.main(), 0)
        request.assert_not_called()
        self.assertEqual(len(json.loads(output.getvalue())["urlList"]), 4)
