# SPDX-License-Identifier: MIT
"""Build a Dart package from the original Buf descriptor image."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import subprocess
import sys

from google.protobuf.descriptor_pb2 import FileDescriptorSet
import yaml


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build(spec, output):
    producer = Path(spec["producer"])
    image = producer / "image.binpb"
    descriptors = FileDescriptorSet.FromString(image.read_bytes()).file
    graph = {descriptor.name: descriptor for descriptor in descriptors}
    if len(graph) != len(descriptors):
        raise ValueError("the Buf image repeats a schema")
    source_root = (producer / "schemas").resolve(strict=True)
    runtime = Path(spec["runtime"]["source"])
    manifest = yaml.safe_load((runtime / "pubspec.yaml").read_text())
    if manifest["name"] != "protobuf" or str(manifest["version"]) != spec["runtime"]["version"]:
        raise ValueError("unexpected Dart protobuf runtime identity")

    compiler_headers = Path(spec["compiler"]).parent.parent / "include"
    pending = list(spec["schemaEntrypoints"])
    sources, well_known = {}, {}
    while pending:
        name = pending.pop()
        if name in sources or name in well_known:
            continue
        logical = PurePosixPath(name)
        if (logical.is_absolute() or ".." in logical.parts
                or logical.as_posix() != name or logical.suffix != ".proto"):
            raise ValueError(f"invalid Buf schema path: {name}")
        if name not in graph:
            raise ValueError(f"missing Buf descriptor: {name}")
        pending.extend(graph[name].dependency)
        bundled = runtime / "lib/well_known_types" / logical.with_suffix(".pb.dart")
        if name.startswith("google/protobuf/") and bundled.is_file():
            captured = source_root / name
            if captured.is_file() and sha256(captured) != sha256(compiler_headers / name):
                raise ValueError(f"captured schema shadows the protobuf SDK: {name}")
            well_known[name] = sha256(bundled)
            continue
        source = (source_root / logical).resolve(strict=True)
        if not source.is_relative_to(source_root) or not source.is_file():
            raise ValueError(f"schema escapes the native Buf export: {name}")
        sources[name] = sha256(source)
    if not sources:
        raise ValueError("no owned Dart schemas selected")

    grpc = spec.get("grpcRuntime")
    dependencies = {"protobuf": spec["runtime"]["version"]}
    if grpc:
        grpc_manifest = yaml.safe_load((Path(grpc["source"]) / "pubspec.yaml").read_text())
        if grpc_manifest["name"] != "grpc" or str(grpc_manifest["version"]) != grpc["version"]:
            raise ValueError("unexpected Dart gRPC runtime identity")
        if not any(graph[name].service for name in sources):
            raise ValueError("Dart gRPC needs at least one service in the selected schema graph")
        dependencies["grpc"] = grpc["version"]

    package = output / "package"
    generated = package / "lib"
    generated.mkdir(parents=True)
    subprocess.run([
        spec["compiler"], f"--descriptor_set_in={image}",
        f"--plugin=protoc-gen-dart={spec['plugin']}", f"--dart_out={'grpc:' if grpc else ''}{generated}",
        *sorted(sources),
    ], check=True)
    for name in sources:
        if not (generated / PurePosixPath(name).with_suffix(".pb.dart")).is_file():
            raise ValueError(f"missing native Dart output: {name}")
        if grpc and graph[name].service and not (generated / PurePosixPath(name).with_suffix(".pbgrpc.dart")).is_file():
            raise ValueError(f"missing native Dart gRPC output: {name}")

    (package / "pubspec.yaml").write_text(yaml.safe_dump({
        **spec["package"],
        "environment": {"sdk": manifest["environment"]["sdk"]},
        "dependencies": dependencies,
    }, sort_keys=False))
    (output / "catalog.json").write_text(json.dumps({
        "format": "pub",
        "imageSha256": sha256(image),
        "schemas": sources,
        "wellKnownRuntimeFiles": well_known,
        "runtimeVersion": spec["runtime"]["version"],
        **({"grpcRuntimeVersion": grpc["version"]} if grpc else {}),
        "generated": {file.relative_to(generated).as_posix(): sha256(file)
                      for file in sorted(generated.rglob("*.dart"))},
    }, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    build(json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]))
