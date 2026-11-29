# SPDX-License-Identifier: MIT
"""Use native Buf and Protobuf-ES to publish a JavaScript bindings package."""

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path


def write_json(path, value):
    path.write_text(json.dumps(value, sort_keys=True, indent=2) + "\n")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


spec = json.loads(Path(sys.argv[1]).read_text())
out = Path(sys.argv[2])
options = spec["options"]
runtime_name = "@bufbuild/protobuf"
runtime_archive = Path(spec["runtimeArchive"])
with tarfile.open(runtime_archive, "r:gz") as archive:
    runtime = json.load(archive.extractfile("package/package.json"))
generator = subprocess.check_output([spec["generator"], "--version"], text=True).strip()
version = re.fullmatch(r"protoc-gen-es v([0-9]+\.[0-9]+\.[0-9]+)", generator)
if version is None or runtime["name"] != runtime_name or runtime["version"] != version[1]:
    raise SystemExit("buf-purifier: the Protobuf-ES generator and runtime archive versions differ")
if runtime.get("dependencies"):
    raise SystemExit("buf-purifier: the Protobuf-ES runtime archive must be self-contained")

package = out / "package"
package.mkdir(parents=True)
template = {
    "version": "v2",
    "plugins": [{
        "local": spec["generator"],
        "out": str(package / "generated"),
        "opt": ["target=js+dts", "import_extension=js"],
    }],
}
subprocess.run(
    [spec["compiler"], "generate", spec["image"], "--template", json.dumps(template)],
    check=True,
)
entrypoint = "generated/" + options["entrypoint"]
for suffix in (".js", ".d.ts"):
    if not (package / (entrypoint + suffix)).is_file():
        raise SystemExit("buf-purifier: requested JavaScript module absent from generated bindings: " + entrypoint)
export = "export * from './" + entrypoint + ".js';\n"
(package / "index.js").write_text(export)
(package / "index.d.ts").write_text(export)
manifest = {
    "name": options["name"],
    "version": options["version"],
    "type": "module",
    "exports": {
        ".": {"types": "./index.d.ts", "import": "./index.js"},
        "./generated/*": "./generated/*",
    },
    "files": ["generated", "index.js", "index.d.ts"],
    "dependencies": {runtime_name: runtime["version"]},
}
write_json(package / "package.json", manifest)
subprocess.run(
    ["npm", "install", "--offline", "--ignore-scripts", "--no-save", "--no-package-lock",
     "--no-audit", "--no-fund", str(runtime_archive)],
    cwd=package, check=True,
)
installed_runtime = package / "node_modules" / runtime_name
if json.loads((installed_runtime / "package.json").read_text()) != runtime:
    raise SystemExit("buf-purifier: npm selected a different Protobuf-ES runtime")

(out / "browser").mkdir()
(package / "browser-entry.js").write_text(
    'export * from "./index.js";\n'
    'export { create, fromBinary, toBinary } from "@bufbuild/protobuf";\n'
)
metafile = out / "browser-metafile.json"
subprocess.run(
    [spec["bundler"], "browser-entry.js", "--bundle", "--platform=browser", "--format=esm",
     "--outfile=" + str(out / "browser/schemas.mjs"), "--metafile=" + str(metafile)],
    cwd=package, check=True,
)
inputs = json.loads(metafile.read_text())["inputs"]
input_hashes = {}
for name in inputs:
    path = (package / name).resolve(strict=True)
    if not path.is_relative_to(package):
        raise SystemExit("buf-purifier: browser bundle input escapes the installed package: " + name)
    input_hashes[name] = digest(path)
if not any((package / name).resolve().is_relative_to(installed_runtime) for name in inputs):
    raise SystemExit("buf-purifier: browser bundle did not use the selected Protobuf-ES runtime")

archives = out / "packed"
archives.mkdir()
packed, = json.loads(subprocess.check_output(
    ["npm", "pack", "--offline", "--ignore-scripts", "--json", "--pack-destination", str(archives)],
    cwd=package, text=True,
))
archive_name = options["name"].removeprefix("@").replace("/", "__") + ".tgz"
shutil.copyfile(archives / packed["filename"], archives / archive_name)
own = out / "native-packages.json"
write_json(own, [{"name": options["name"], "version": options["version"], "dir": ""}])
subprocess.run(
    ["node", spec["capture"], str(package), str(archives), str(out / "native-capture"), str(own)],
    check=True,
)
shutil.rmtree(package / "node_modules")
(package / "browser-entry.js").unlink()
write_json(out / "javascript-products.json", {
    "generator": generator,
    "imageSHA256": digest(Path(spec["image"])),
    "archiveSHA256": digest(runtime_archive),
    "browserInputs": input_hashes,
})
