# SPDX-License-Identifier: MIT
"""Pack Buf's native C# output alongside the matching released runtime."""

import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZipInfo

import yaml


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def metadata(package):
    with ZipFile(package) as archive:
        manifest, = [name for name in archive.namelist() if name.endswith(".nuspec")]
        return ET.fromstring(archive.read(manifest)).find("{*}metadata")


def normalize(source, target):
    # dotnet pack timestamps vary. Leave upstream, potentially signed archives untouched.
    with ZipFile(source) as original, ZipFile(target, "w") as normalized:
        if ".signature.p7s" in original.namelist():
            raise ValueError("refusing to rewrite a signed NuGet archive")
        for entry in original.infolist():
            fixed = ZipInfo(entry.filename)
            fixed.compress_type = entry.compress_type
            fixed.external_attr = entry.external_attr
            fixed.create_system = entry.create_system
            normalized.writestr(fixed, original.read(entry))


def pack(spec, output):
    producer = Path(spec["producer"])
    options = spec["package"]
    selected = options["sourceDirectory"]
    config = yaml.safe_load((producer / "source/buf.gen.yaml").read_text())
    # Buf accepts both "gen/csharp" and "./gen/csharp" for the same directory.
    roots = [(Path(plugin["out"]), plugin) for plugin in config["plugins"]]
    directory = Path(selected)
    contributors = [plugin for root, plugin in roots if root.is_relative_to(directory) or directory.is_relative_to(root)]
    if len(contributors) != 1 or contributors[0]["protoc_builtin"] != "csharp" or Path(contributors[0]["out"]) != directory:
        raise ValueError("sourceDirectory must be the exclusive output of a native protoc_builtin: csharp plugin")
    source = producer / directory
    sources = sorted(source.rglob("*.cs"))
    if not sources or any(not file.resolve(strict=True).is_relative_to(source) for file in sources):
        raise ValueError("selected native C# directory has no owned sources")

    runtime = Path(spec["runtime"])
    runtime_meta = metadata(runtime)
    runtime_id = runtime_meta.findtext("{*}id")
    runtime_version = runtime_meta.findtext("{*}version")
    runtime_source = Path(spec["sdkSource"]) / "csharp/src/Google.Protobuf/Google.Protobuf.csproj"
    expected = ET.parse(runtime_source).findtext(".//VersionPrefix")
    compiler = subprocess.check_output([spec["protoc"], "--version"], text=True).strip()
    if runtime_id != "Google.Protobuf" or runtime_version != expected or compiler != "libprotoc " + expected.removeprefix("3."):
        raise ValueError("Google.Protobuf runtime does not match the selected protoc and SDK source")
    target = "net10.0"
    feed = output / "feed"
    feed.mkdir(parents=True)
    runtime_copy = feed / f"{runtime_id}.{runtime_version}.nupkg"
    shutil.copyfile(runtime, runtime_copy)
    dependencies = {runtime_id: runtime_version}
    packaged = [runtime_copy]

    project = Path("bindings").resolve()
    for file in sources:
        dest = project / file.relative_to(source)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(file, dest)
    stubs = {}
    if "grpcPlugin" in spec:
        grpc_runtime = Path(spec["grpcRuntime"])
        grpc_meta = metadata(grpc_runtime)
        grpc_id = grpc_meta.findtext("{*}id")
        grpc_version = grpc_meta.findtext("{*}version")
        if grpc_id != "Grpc.Core.Api" or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", grpc_version):
            raise ValueError("expected an explicit stable Grpc.Core.Api archive")
        grpc_copy = feed / f"{grpc_id}.{grpc_version}.nupkg"
        shutil.copyfile(grpc_runtime, grpc_copy)
        dependencies[grpc_id] = grpc_version
        packaged.append(grpc_copy)
        schemas = (producer / "schemas").resolve(strict=True)
        for entry in options["grpcEntrypoints"]:
            relative = Path(entry)
            path = (schemas / relative).resolve(strict=True)
            if relative.is_absolute() or relative.as_posix() != entry or not path.is_relative_to(schemas) or not path.is_file():
                raise ValueError("C# gRPC entrypoint must belong to the captured schema tree")
        generated = output / "grpc-generated"
        generated.mkdir()
        subprocess.run([spec["protoc"], "--descriptor_set_in=" + str(producer / "image.binpb"),
                        "--plugin=protoc-gen-grpc=" + spec["grpcPlugin"],
                        "--grpc_out=" + str(generated), *options["grpcEntrypoints"]], check=True)
        for file in sorted(generated.glob("*.cs")):
            destination = project / file.name
            if destination.exists():
                raise ValueError("native C# message and service files collide: " + file.name)
            shutil.copyfile(file, destination)
            stubs[file.name] = digest(file)
        if not stubs:
            raise ValueError("selected schema entrypoints emitted no C# gRPC stubs")
    csproj = ET.Element("Project", Sdk="Microsoft.NET.Sdk")
    attributes = ET.SubElement(csproj, "PropertyGroup")
    for key, value in (
        ("TargetFramework", target), ("PackageId", options["name"]), ("Version", options["version"]),
    ):
        ET.SubElement(attributes, key).text = value
    references = ET.SubElement(csproj, "ItemGroup")
    for package_id, version in dependencies.items():
        ET.SubElement(references, "PackageReference", Include=package_id, Version=f"[{version}]")
    project_file = project / "Bindings.csproj"
    ET.ElementTree(csproj).write(project_file, encoding="UTF-8", xml_declaration=True)

    dotnet = spec["dotnet"]
    flags = ["--disable-build-servers", "-p:NuGetAudit=false", "-p:ContinuousIntegrationBuild=true",
             f"-p:PathMap={Path.cwd()}=/build"]
    subprocess.run([dotnet, "restore", str(project_file), "--source", str(feed), *flags], check=True)
    packed = Path.cwd() / "packed"
    subprocess.run(
        [dotnet, "pack", str(project_file), "-c", "Release", "--no-restore", "-o", str(packed), *flags],
        check=True,
    )
    archive, = packed.glob("*.nupkg")
    published = metadata(archive)
    if published.findtext("{*}id") != options["name"] or published.findtext("{*}version") != options["version"]:
        raise ValueError("native NuGet package differs from selected coordinates")
    published_dependencies = {d.get("id"): d.get("version") for d in published.findall(".//{*}dependency")}
    if published_dependencies != {package_id: f"[{version}]" for package_id, version in dependencies.items()}:
        raise ValueError("native NuGet package lost its exact runtime dependency")
    normalized = feed / archive.name
    normalize(archive, normalized)
    model = {
        "targetFramework": target,
        "compiler": compiler,
        "sourceDirectory": selected,
        "sourceHashes": {file.relative_to(source).as_posix(): digest(file) for file in sources},
        "runtime": runtime_copy.name,
        "bindings": normalized.name,
        "packages": {file.name: digest(file) for file in (*packaged, normalized)},
    }
    if stubs:
        model["grpc"] = {"plugin": spec["grpcPlugin"], "generatedHashes": stubs,
                         "runtime": grpc_copy.name}
    (output / "catalog.json").write_text(json.dumps(model, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    pack(json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]))
