# SPDX-License-Identifier: MIT
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import sys
from urllib.parse import unquote, urlparse

import google.protobuf
import grpc
from proof.v1 import record_pb2, record_pb2_grpc

installed, report, repository, output = map(Path, sys.argv[1:])
installed = installed.resolve()
for module in (grpc, google.protobuf, record_pb2, record_pb2_grpc):
    assert Path(module.__file__).resolve().is_relative_to(installed)


class Record(record_pb2_grpc.RecordServicer):
    def Compute(self, request, context):
        return record_pb2.Reply(answer=request.value + 1)


address = f"unix:{Path.cwd() / 'service.sock'}"
with ThreadPoolExecutor(max_workers=2) as workers:
    server = grpc.server(workers)
    record_pb2_grpc.add_RecordServicer_to_server(Record(), server)
    assert server.add_insecure_port(address)
    server.start()
    try:
        with grpc.insecure_channel(address) as channel:
            result = record_pb2_grpc.RecordStub(channel).Compute(record_pb2.Request(value=41), timeout=5)
            assert result.answer == 42
    finally:
        server.stop(0).wait()

hashes = {}
for item in json.loads(report.read_text())["install"]:
    info = item["download_info"]
    source = Path(unquote(urlparse(info["url"]).path))
    assert source.parent == repository
    sha = hashlib.sha256(source.read_bytes()).hexdigest()
    assert sha == info["archive_info"]["hashes"]["sha256"]
    hashes[item["metadata"]["name"].lower().replace("_", "-")] = sha
assert set(hashes) == {"proof-grpc-schemas", "protobuf", "grpcio", "typing-extensions"}
(output / "receipt.json").write_text(json.dumps({"rpc": 42, "wheels": hashes}, sort_keys=True) + "\n")
