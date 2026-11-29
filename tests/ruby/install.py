# SPDX-License-Identifier: MIT
"""Exercise the indexed RubyGems repository via the sandbox loopback."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import subprocess
import sys
from threading import Thread

repo, version = sys.argv[1:]
class Repository(SimpleHTTPRequestHandler):
    def log_message(self, *_args):
        pass

with ThreadingHTTPServer(("127.0.0.1", 0), partial(Repository, directory=repo)) as server:
    thread = Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        subprocess.run(
            ["gem", "install", "--no-document", "--clear-sources", "--source",
             f"http://127.0.0.1:{server.server_port}", "--prerelease", "--version",
             version, "proof-buf-ruby"],
            check=True,
        )
    finally:
        server.shutdown()
        thread.join()
