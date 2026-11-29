# SPDX-License-Identifier: MIT
"""Package native Buf Kotlin DSL output against the matching Java artifact."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile

import yaml


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def publish(out, coordinate, jar, dependencies=()):
    group, name, version = coordinate
    directory = out / "repository" / group / name / version
    (directory / "ivys").mkdir(parents=True)
    (directory / "jars").mkdir()
    model = ET.Element("ivy-module", version="2.0")
    ET.SubElement(model, "info", organisation=group, module=name, revision=version)
    ET.SubElement(ET.SubElement(model, "configurations"), "conf", name="default", visibility="public")
    ET.SubElement(ET.SubElement(model, "publications"), "artifact", name=name, type="jar", ext="jar", conf="default")
    if dependencies:
        graph = ET.SubElement(model, "dependencies")
        for org, package, revision in dependencies:
            ET.SubElement(graph, "dependency", org=org, name=package, rev=revision, conf="default->default")
    ET.ElementTree(model).write(directory / "ivys/ivy.xml", encoding="utf-8", xml_declaration=True)
    shutil.copyfile(jar, directory / "jars" / f"{name}.jar")


def build(spec, out):
    producer = Path(spec["producer"])
    options = spec["package"]
    java = Path(spec["javaBindings"])
    java_model = json.loads((java / "proof/model.json").read_text())
    if java_model["nativeProducer"] != str(producer):
        raise ValueError("Kotlin and Java bindings must come from the same Buf invocation")
    runtime = Path(spec["javaRuntime"])
    runtime_model = json.loads((runtime / "proof/model.json").read_text())
    runtime_version = runtime_model["version"]
    selected = Path(options["sourceDirectory"])
    plugins = yaml.safe_load((producer / "source/buf.gen.yaml").read_text())["plugins"]
    contributors = [
        row for row in plugins
        if Path(row["out"]).is_relative_to(selected) or selected.is_relative_to(Path(row["out"]))
    ]
    if len(contributors) != 1 or contributors[0].get("protoc_builtin") != "kotlin" or Path(contributors[0]["out"]) != selected:
        raise ValueError("sourceDirectory must be exclusive to a native protoc_builtin: kotlin output")
    if contributors[0].get("include_wkt"):
        raise ValueError("use the SDK runtime for well-known Kotlin types")
    sources = (producer / selected).resolve(strict=True)
    if not sources.is_relative_to(producer) or any(p.is_symlink() for p in sources.rglob("*")):
        raise ValueError("generated Kotlin output escapes its Buf producer")
    paths = sorted(sources.rglob("*.kt"))
    if not paths:
        raise ValueError("native Kotlin output has no Kotlin sources")

    kotlin_runtime = Path(spec["protobufKotlinJar"])
    pom = ET.parse(spec["protobufKotlinPom"]).getroot()
    if (pom.findtext("{*}artifactId"), pom.findtext("{*}parent/{*}version")) != ("protobuf-kotlin", runtime_version):
        raise ValueError("Kotlin runtime POM differs from the selected Protobuf compiler SDK")
    with ZipFile(kotlin_runtime) as archive:
        manifest = archive.read("META-INF/MANIFEST.MF").decode().splitlines()
        if f"Bundle-Version: {runtime_version}" not in manifest:
            raise ValueError("Kotlin runtime JAR differs from the selected Protobuf compiler SDK")
    proto_java = ("com.google.protobuf", "protobuf-java", runtime_version)
    proto_kotlin = ("com.google.protobuf", "protobuf-kotlin", runtime_version)
    stdlib = ("org.jetbrains.kotlin", "kotlin-stdlib", spec["kotlinVersion"])
    annotations = ("org.jetbrains", "annotations", "13.0")
    selection = java_model["selection"]
    java_coordinate = tuple(selection[k] for k in ("groupId", "artifactId", "version"))
    jar_coordinate = tuple(options[k] for k in ("groupId", "artifactId", "version"))
    if jar_coordinate[:2] in {item[:2] for item in (java_coordinate, proto_java, proto_kotlin, stdlib, annotations)}:
        raise ValueError("Kotlin bindings coordinates collide with another publication")
    stdlib_jar = Path(spec["stdlibJar"])
    annotations_jar = Path(spec["annotationsJar"])
    classpath = [java / "bindings.jar", runtime / "protobuf-java.jar", kotlin_runtime, stdlib_jar, annotations_jar]
    classes = Path("classes")
    classes.mkdir()
    subprocess.run(
        [spec["kotlinc"], "-no-stdlib", "-no-reflect", "-jvm-target", "17",
         "-module-name", options["artifactId"], "-cp", os.pathsep.join(map(str, classpath)),
         "-d", str(classes), *map(str, paths)],
        check=True,
    )
    owned = {p.relative_to(classes).as_posix() for p in classes.rglob("*.class")}
    if not owned:
        raise ValueError("Kotlin compiler produced no classes")
    for jar in classpath:
        with ZipFile(jar) as other:
            if owned.intersection(other.namelist()):
                raise ValueError(f"generated Kotlin class shadows a class from {jar}")

    out.mkdir()
    jar = out / "bindings.jar"
    subprocess.run(
        [spec["jar"], "--create", "--date=1980-01-01T00:00:02Z", "--file", str(jar), "-C", str(classes), "."],
        check=True,
    )
    publish(out, proto_kotlin, kotlin_runtime, (proto_java, stdlib))
    publish(out, stdlib, stdlib_jar, (annotations,))
    publish(out, annotations, annotations_jar)
    publish(out, jar_coordinate, jar, (java_coordinate, proto_kotlin))
    (out / "proof.json").write_text(json.dumps({
        "nativeProducer": str(producer),
        "sourceHashes": {str(p.relative_to(sources)): digest(p) for p in paths},
        "protoc": runtime_model["protoc"],
        "package": options,
        "jarSha256": digest(jar),
        "runtimeArchiveHashes": {archive.name: digest(archive) for archive in classpath[1:]},
        "runtimePomSha256": digest(Path(spec["protobufKotlinPom"])),
    }, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    build(json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]))
