# SPDX-License-Identifier: MIT
"""Create a SwiftPM source package from the native Buf descriptor image."""

import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys

from google.protobuf.descriptor_pb2 import FileDescriptorSet


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def manifest(name, tools, dependency):
    return f"""// swift-tools-version: {tools}
import PackageDescription

let package = Package(
    name: "{name}",
    products: [.library(name: "{name}", targets: ["{name}"])],
    dependencies: [{dependency}],
    targets: [
        .target(name: "{name}", dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")]),
    ]
)
"""


def build(spec, output):
    producer, sdk = Path(spec["producer"]), Path(spec["sdkSource"])
    module, version = spec["package"]["name"], spec["runtimeVersion"]
    actual = subprocess.check_output([spec["plugin"], "--version"], text=True).strip()
    if actual != f"protoc-gen-swift {version}":
        raise ValueError("SwiftProtobuf plugin version differs from the selected runtime")
    sdk_tools = re.match(r"// swift-tools-version:\s*([0-9.]+)", (sdk / "Package.swift").read_text())
    if not sdk_tools:
        raise ValueError("SwiftProtobuf SDK lacks a native package tools version")

    image = producer / "image.binpb"
    graph = FileDescriptorSet.FromString(image.read_bytes())
    descriptors = {file.name: file for file in graph.file}
    if len(descriptors) != len(graph.file):
        raise ValueError("the Buf image repeats a schema")
    schema_root = (producer / "schemas").resolve(strict=True)
    runtime_protos = sdk / "Protos/Sources/SwiftProtobuf"
    compiler_protos = Path(spec["protoc"]).parent.parent / "include"
    pending = list(spec["entrypoints"])
    schema_sources, sdk_sources = {}, {}
    while pending:
        name = pending.pop()
        if name in schema_sources or name in sdk_sources:
            continue
        logical = PurePosixPath(name)
        if logical.is_absolute() or ".." in logical.parts or logical.as_posix() != name:
            raise ValueError(f"invalid native Buf schema path: {name}")
        if name not in descriptors:
            raise ValueError(f"schema omitted from the native Buf image: {name}")
        pending.extend(descriptors[name].dependency)
        runtime = runtime_protos / name
        if runtime.is_file():
            sha = digest(runtime)
            if digest(compiler_protos / name) != sha:
                raise ValueError(f"SwiftProtobuf and compiler SDK schemas differ: {name}")
            captured = schema_root / name
            if captured.is_file() and digest(captured) != sha:
                raise ValueError(f"captured schema shadows the SwiftProtobuf SDK: {name}")
            sdk_sources[name] = sha
            continue
        source = (schema_root / name).resolve(strict=True)
        if not source.is_relative_to(schema_root) or not source.is_file():
            raise ValueError(f"schema escapes the native Buf export: {name}")
        schema_sources[name] = digest(source)
    if not schema_sources:
        raise ValueError("no owned Swift schemas selected")

    package = output / "package"
    generated = package / "Sources" / module
    generated.mkdir(parents=True)
    subprocess.run(
        [spec["protoc"], f"--descriptor_set_in={image}", f'--plugin=protoc-gen-swift={spec["plugin"]}',
         f"--swift_out=Visibility=Public,FileNaming=PathToUnderscores:{generated}", *sorted(schema_sources)],
        check=True,
    )
    files = sorted(generated.rglob("*.pb.swift"))
    if len(files) != len(schema_sources):
        raise ValueError("native Swift output does not match the selected schema graph")
    (package / "Package.swift").write_text(manifest(
        module, sdk_tools[1], f'.package(url: "https://github.com/apple/swift-protobuf.git", exact: "{version}")',
    ))
    local = output / "local" / module
    shutil.copytree(generated, local / "Sources" / module)
    (local / "Package.swift").write_text(manifest(
        module, sdk_tools[1], '.package(path: "../swift-protobuf")',
    ))
    (local.parent / "swift-protobuf").symlink_to(sdk, target_is_directory=True)

    (output / "catalog.json").write_text(json.dumps({
        "format": "swiftpm",
        "module": module,
        "runtimeVersion": version,
        "pluginVersion": actual,
        "compilerVersion": subprocess.check_output([spec["protoc"], "--version"], text=True).strip(),
        "imageSha256": digest(image),
        "schemaHashes": schema_sources,
        "sdkSchemaHashes": sdk_sources,
        "generatedHashes": {file.relative_to(generated).as_posix(): digest(file) for file in files},
    }, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    build(json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]))
