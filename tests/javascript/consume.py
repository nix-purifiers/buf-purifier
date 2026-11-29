# SPDX-License-Identifier: MIT
import functools
import hashlib
import http.server
import json
import subprocess
import sys
import tempfile
import threading
from pathlib import Path


def java(archive, resource, payload):
    subprocess.run(
        ["java", "ResourceConsumer.java", str(archive), resource, hashlib.sha256(payload).hexdigest()],
        check=True,
        timeout=30,
    )


def browser(script, expected):
    with tempfile.TemporaryDirectory(prefix="buf-browser-") as directory:
        root = Path(directory)
        (root / "schemas.mjs").symlink_to(script)
        (root / "index.html").write_text("""
<!doctype html>
<p id="wire"></p>
<script type="module">
import { AnswerSchema, create, fromBinary, toBinary } from "./schemas.mjs";
const bytes = toBinary(AnswerSchema, create(AnswerSchema, {
  common: { value: 42 },
  timestamp: { seconds: 1n }
}));
const message = fromBinary(AnswerSchema, bytes);
if (message.common.value !== 42 || message.timestamp.seconds !== 1n) throw Error("round trip");
document.querySelector("#wire").textContent = [...bytes].map(b => b.toString(16).padStart(2, "0")).join("");
</script>
""")
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=root)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                result = subprocess.run(
                    [
                        "chromium", "--headless", "--no-sandbox", "--disable-gpu",
                        "--disable-dev-shm-usage", "--disable-background-networking",
                        "--no-first-run", "--virtual-time-budget=3000", "--dump-dom",
                        f"--user-data-dir={root / 'profile'}",
                        f"http://127.0.0.1:{server.server_port}/",
                    ],
                    check=True, capture_output=True, text=True, timeout=45,
                )
                assert f'<p id="wire">{expected}</p>' in result.stdout, result.stdout
            finally:
                server.shutdown()
                thread.join()


versions = []
for index, spec in enumerate(json.loads(Path(sys.argv[1]).read_text())):
    root = Path(f"consumer-{index}")
    root.mkdir()
    (root / "package.json").write_text('{"name":"native-consumer","version":"1.0.0","private":true}\n')
    catalog = json.loads(Path(spec["npmCatalog"]).read_text())["modules"]
    modules = {module["name"]: module for module in catalog}
    assert set(modules) == {"proof-bindings", "@bufbuild/protobuf"}
    assert modules["@bufbuild/protobuf"]["sourceVersion"] == "2.12.0"
    paths = {name: Path(spec["npm"]) / module["archive"] for name, module in modules.items()}
    subprocess.run(
        ["npm", "install", "--offline", "--ignore-scripts", "--no-audit", "--no-fund", *map(str, paths.values())],
        cwd=root, check=True,
    )
    installed = json.loads((root / "package-lock.json").read_text())["packages"]
    for name, module in modules.items():
        node = installed["node_modules/" + name]
        assert node["version"] == module["version"]
        assert node["integrity"] == module["integrity"]
        assert node["resolved"].startswith("file:")
        assert (root / node["resolved"][5:]).resolve() == paths[name]
    producer = Path(spec["package"])
    for path in (producer / "package/generated").rglob("*"):
        if path.is_file():
            relative = path.relative_to(producer / "package")
            assert (root / "node_modules/proof-bindings" / relative).read_bytes() == path.read_bytes()
    (root / "check.mjs").write_text("""
import { AnswerSchema } from "proof-bindings";
import { create, fromBinary, toBinary } from "@bufbuild/protobuf";
const message = create(AnswerSchema, { common: { value: 42 }, timestamp: { seconds: 1n } });
const bytes = toBinary(AnswerSchema, message);
const actual = fromBinary(AnswerSchema, bytes);
if (actual.common.value !== 42 || actual.timestamp.seconds !== 1n) throw Error("round trip");
if (Buffer.from(bytes).toString("hex") !== process.argv[2]) throw Error("wire bytes");
""")
    subprocess.run(["node", "check.mjs", spec["wire"]], cwd=root, check=True)
    (root / "types.mts").write_text("""
import { AnswerSchema, type Answer } from "proof-bindings";
import { create } from "@bufbuild/protobuf";
const answer: Answer = create(AnswerSchema, { common: { value: 42 }, timestamp: { seconds: 1n } });
const value: number | undefined = answer.common?.value;
""")
    subprocess.run(
        ["tsc", "--strict", "--noEmit", "--target", "ES2022", "--module", "NodeNext", "types.mts"],
        cwd=root, check=True,
    )
    script = Path(spec["web"]) / "schemas.mjs"
    payload = (producer / "browser/schemas.mjs").read_bytes()
    assert script.read_bytes() == payload
    java(spec["resourceJar"], "schemas.mjs", payload)
    module, = json.loads(Path(spec["mavenCatalog"]).read_text())["modules"]
    version = module["version"]
    archive = Path(spec["maven"]) / f"org/webjars/protobuf/proof-bindings/{version}/proof-bindings-{version}.jar"
    java(archive, "META-INF/resources/webjars/proof-bindings/1.0.0/schemas.mjs", payload)
    browser(script, spec["wire"])
    versions.append({"npm": modules["proof-bindings"]["version"], "maven": version, "wire": spec["wire"]})

assert versions[0]["npm"] != versions[1]["npm"]
assert versions[0]["maven"] != versions[1]["maven"]
Path(sys.argv[2]).write_text(json.dumps(versions) + "\n")
