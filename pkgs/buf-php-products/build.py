# SPDX-License-Identifier: MIT
"""Package the selected native Buf PHP output in a Composer artifact feed."""

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
from zipfile import ZipFile, ZipInfo

import yaml


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def metadata(path, data):
    path.write_text(json.dumps(data, sort_keys=True, indent=2) + "\n")


def projected_version(version, identity):
    # Keep each Composer patch component within exact integer precision.
    chunks = [str(int(identity[max(0, end - 13):end], 16)) for end in range(64, 0, -13)]
    return version + "-p" + ".".join(reversed(chunks))


def copy_sources(origin, dest):
    result = {}
    for path in sorted(origin.rglob("*")):
        if path.is_symlink() or not path.resolve(strict=True).is_relative_to(origin):
            raise ValueError(f"PHP source escapes the selected producer: {path}")
        if path.is_file():
            relative = path.relative_to(origin)
            target = dest / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, target)
            result[relative.as_posix()] = digest(path)
    if not result:
        raise ValueError("selected PHP source directory is empty")
    return result


def pack(directory, manifest, dest, composer):
    metadata(directory / "composer.json", manifest)
    raw_dir = directory.with_name(directory.name + "-archive")
    raw_dir.mkdir()
    subprocess.run(
        [composer, "archive", "--format=zip", "--dir", str(raw_dir), "--no-interaction", "--no-plugins", "--no-scripts"],
        cwd=directory, check=True,
    )
    raw, = raw_dir.glob("*.zip")
    target = dest / raw.name
    # Preserve Composer's native entry contents and modes; the ZIP headers
    # otherwise inherit checkout or builder timestamps.
    with ZipFile(raw) as original, ZipFile(target, "w") as normalized:
        for entry in sorted(original.infolist(), key=lambda item: item.filename):
            fixed = ZipInfo(entry.filename, date_time=(1980, 1, 1, 0, 0, 2))
            fixed.compress_type = entry.compress_type
            fixed.external_attr = entry.external_attr
            fixed.create_system = entry.create_system
            normalized.writestr(fixed, original.read(entry))
    return target


def build(spec, output):
    producer = Path(spec["producer"])
    options = spec["package"]
    directory = Path(options["sourceDirectory"])
    plugins = yaml.safe_load((producer / "source/buf.gen.yaml").read_text())["plugins"]
    contributors = [
        plugin for plugin in plugins
        if Path(plugin["out"]).is_relative_to(directory) or directory.is_relative_to(Path(plugin["out"]))
    ]
    if len(contributors) != 1 or contributors[0].get("protoc_builtin") != "php" or Path(contributors[0]["out"]) != directory:
        raise ValueError("sourceDirectory must be exclusive to a native protoc_builtin: php output")
    if contributors[0].get("include_wkt"):
        raise ValueError("use the SDK runtime for well-known PHP types")
    generated = (producer / directory).resolve(strict=True)
    if not generated.is_relative_to(producer):
        raise ValueError("native PHP output escapes its producer")

    sdk = Path(spec["sdkSource"])
    compiler = subprocess.check_output([spec["protoc"], "--version"], text=True).strip()
    sdk_versions = json.loads((sdk / "version.json").read_text())
    release, = [entry for entry in sdk_versions.values() if "libprotoc " + entry["protoc_version"] == compiler]
    runtime_version = release["languages"]["php"]
    runtime_manifest_path = sdk / "php/composer.json"
    runtime_manifest = json.loads(runtime_manifest_path.read_text())
    if runtime_manifest["name"] != "google/protobuf":
        raise ValueError("the selected SDK does not own google/protobuf")
    if runtime_manifest.get("version", runtime_version) != runtime_version:
        raise ValueError("the selected PHP runtime metadata disagrees with the compiler SDK")
    runtime_manifest["version"] = projected_version(runtime_version, spec["runtimeIdentity"])

    staging = Path("runtime").resolve()
    native_hashes = copy_sources(sdk / "php/src", staging / "src")
    shutil.copyfile(sdk / "LICENSE", staging / "LICENSE")
    package = Path("bindings").resolve()
    generated_hashes = copy_sources(generated, package / "src")
    if set(generated_hashes) & set(native_hashes):
        raise ValueError("generated PHP type shadows a Protobuf runtime type")
    manifest = {
        "name": options["name"],
        "version": projected_version(options["version"], spec["packageIdentity"]),
        "type": "library",
        "require": {"google/protobuf": "=" + runtime_manifest["version"]},
        "autoload": {"psr-4": {"": "src/"}},
    }

    repo = output / "repository"
    repo.mkdir(parents=True)
    runtime_archive = pack(staging, runtime_manifest, repo, spec["composer"])
    binding_archive = pack(package, manifest, repo, spec["composer"])
    packages, catalog = {}, []
    for record, archive, upstream in (
        (runtime_manifest, runtime_archive, runtime_version),
        (manifest, binding_archive, options["version"]),
    ):
        metadata_for_feed = {**record, "dist": {
            "type": "zip",
            "url": archive.as_uri(),
            "shasum": hashlib.sha1(archive.read_bytes()).hexdigest(),
        }}
        packages[record["name"]] = {record["version"]: metadata_for_feed}
        catalog.append({
            "name": record["name"], "version": record["version"], "sourceVersion": upstream,
            "archive": archive.name, "checksum": digest(archive),
        })
        # Keep the same source bytes available to Composer purifier consumers.
        with ZipFile(archive) as packed:
            packed.extractall(output / "sources" / archive.stem)
    metadata(repo / "packages.json", {"packages": packages})
    metadata(output / "catalog.json", {
        "format": "composer",
        "roots": [{"name": manifest["name"], "version": manifest["version"]}],
        "packages": catalog,
    })
    metadata(output / "proof.json", {
        "compiler": compiler,
        "runtimeManifestSha256": digest(runtime_manifest_path),
        "nativeSdkSources": native_hashes,
        "generatedSources": generated_hashes,
        "archiveHashes": {archive.name: digest(archive) for archive in (runtime_archive, binding_archive)},
    })


if __name__ == "__main__":
    build(json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]))
