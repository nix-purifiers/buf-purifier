"""Compile native Buf Java output with its compiler-matched SDK runtime."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

import yaml


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def command(out, label, args):
    argv = [str(arg) for arg in args]
    result = subprocess.run(argv, text=True, capture_output=True)
    (out / "proof" / (label + ".command.json")).write_text(json.dumps({"argv": argv, "exit": result.returncode}, indent=2) + "\n")
    (out / "proof" / (label + ".stdout")).write_text(result.stdout)
    (out / "proof" / (label + ".stderr")).write_text(result.stderr)
    if result.returncode:
        raise ValueError(label + " failed: " + result.stdout + result.stderr)
    return result.stdout.strip()


def publish(out, group, artifact, version, jar, dependencies=()):
    # The shared adapter retains native Ivy and projects its representable
    # dependency graph into Maven, with one identity for both views.
    directory = out / "repository" / group / artifact / version
    (directory / "ivys").mkdir(parents=True)
    (directory / "jars").mkdir()
    root = ET.Element("ivy-module", version="2.0")
    ET.SubElement(root, "info", organisation=group, module=artifact, revision=version)
    ET.SubElement(ET.SubElement(root, "configurations"), "conf", name="default", visibility="public")
    ET.SubElement(ET.SubElement(root, "publications"), "artifact", name=artifact, type="jar", ext="jar", conf="default")
    if dependencies:
        graph = ET.SubElement(root, "dependencies")
        for dep_group, name, revision in dependencies:
            ET.SubElement(graph, "dependency", org=dep_group, name=name, rev=revision, conf="default->default")
    ET.ElementTree(root).write(directory / "ivys/ivy.xml", encoding="utf-8", xml_declaration=True)
    shutil.copyfile(jar, directory / "jars" / (artifact + ".jar"))


def compile_jar(out, sources, javac, jar, version, classpath=None, extra_files=None, module=None):
    classes = Path("classes")
    classes.mkdir()
    Path("sources.txt").write_text("\n".join('"' + str(p).replace('\\', '\\\\').replace('"', '\\"') + '"' for p in sorted(sources)) + "\n")
    args = [javac, "--release", "17", "-d", classes]
    if classpath:
        args += ["-cp", classpath]
    args += ["@sources.txt"]
    command(out, "javac", args)
    shutil.copyfile("sources.txt", out / "proof/javac-sources.txt")
    for relative, source in (extra_files or {}).items():
        destination = classes / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    manifest = "Manifest-Version: 1.0\nImplementation-Version: " + version + "\n"
    if module:
        manifest += "Automatic-Module-Name: " + module + "\n"
    Path("MANIFEST.MF").write_text(manifest + "\n")
    target = out / "bindings.jar"
    command(out, "jar", [jar, "--create", "--date=1980-01-01T00:00:02Z", "--file", target, "--manifest", "MANIFEST.MF", "-C", classes, "."])
    with zipfile.ZipFile(target) as archive:
        compiled = {name: hashlib.sha256(archive.read(name)).hexdigest() for name in sorted(archive.namelist()) if name.endswith(".class")}
        assert compiled
        assert all(int.from_bytes(archive.read(name)[6:8], "big") == 61 for name in compiled)
    return target, compiled


def runtime(out, source, protoc, javac, jar):
    versions = json.loads((source / "version.json").read_text())
    assert len(versions) == 1
    version = next(iter(versions.values()))
    actual = command(out, "protoc-version", [protoc, "--version"])
    assert actual == "libprotoc " + version["protoc_version"]
    java_version = version["languages"]["java"]
    text = (source / "java/core/src/main/java/com/google/protobuf/RuntimeVersion.java").read_text()
    constants = [re.search("OSS_" + part + r" = (\d+);", text).group(1) for part in ("MAJOR", "MINOR", "PATCH")]
    assert ".".join(constants) == java_version
    generated = out / "generated"
    generated.mkdir()
    protos = ["any", "api", "compiler/plugin", "descriptor", "duration", "empty", "field_mask", "java_features", "source_context", "struct", "timestamp", "type", "wrappers"]
    command(out, "protoc-runtime", [protoc, "-I" + str(source / "src"), "-I" + str(source / "java/core/src/main/resources"), "--java_out=" + str(generated), *["google/protobuf/" + name + ".proto" for name in protos]])
    sources = sorted((source / "java/core/src/main/java").glob("com/google/protobuf/*.java")) + sorted(generated.rglob("*.java"))
    proto_files = {}
    for name in protos:
        relative = "google/protobuf/" + name + ".proto"
        candidates = [source / "src" / relative, source / "java/core/src/main/resources" / relative]
        proto_files[relative] = next(p for p in candidates if p.is_file())
    target, compiled = compile_jar(out, sources, javac, jar, java_version,
                                   extra_files={"META-INF/LICENSE": source / "LICENSE", **proto_files},
                                   module="com.google.protobuf")
    shutil.copyfile(target, out / "protobuf-java.jar")
    publish(out, "com.google.protobuf", "protobuf-java", java_version, target)
    return {"kind": "compiler-matched-protobuf-java-runtime", "version": java_version, "protobufSource": str(source),
            "protoc": {"path": str(protoc), "version": actual}, "sourceVersionSha256": sha(source / "version.json"),
            "sourceFiles": {str(p): sha(p) for p in sorted(sources)},
            "runtimeProtoFiles": {str(p): sha(p) for p in sorted(proto_files.values())},
            "classes": compiled, "jarSha256": sha(target)}


def bindings(out, producer, runtime, spec_file, javac, jar):
    spec = json.loads(spec_file.read_text())
    config = producer / "source/buf.gen.yaml"
    plugins = yaml.safe_load(config.read_text())["plugins"]
    matches = [p for p in plugins if p.get("protoc_builtin") == "java" and p.get("out") == spec["sourceDirectory"]]
    if len(matches) != 1:
        raise ValueError("selected directory must belong to one native protoc_builtin: java output")
    root = (producer / spec["sourceDirectory"]).resolve(strict=True)
    if not root.is_relative_to(producer) or any(p.is_symlink() for p in root.rglob("*")):
        raise ValueError("generated Java output escapes its native producer")
    sources = sorted(root.rglob("*.java"))
    if not sources:
        raise ValueError("native Java output has no Java sources")
    model = json.loads((runtime / "proof/model.json").read_text())
    if (producer / "native-protoc-version.txt").read_text().strip() != model["protoc"]["version"]:
        raise ValueError("native Buf Java compiler disagrees with SDK runtime compiler")
    selected, duplicates = [], []
    for source in sources:
        relative = source.relative_to(root)
        sdk = runtime / "generated" / relative
        if sdk.exists():
            if source.read_bytes() != sdk.read_bytes():
                raise ValueError("generated SDK Java type disagrees with compiler-owned runtime: " + str(relative))
            duplicates.append({"native": str(source), "sdk": str(sdk), "sha256": sha(source)})
        else:
            if str(relative.with_suffix(".class")) in model["classes"]:
                raise ValueError("generated Java type collides with SDK runtime: " + str(relative))
            selected.append(source)
    if not selected:
        raise ValueError("selection contains only SDK runtime Java types")
    target, compiled = compile_jar(out, selected, javac, jar, spec["version"], runtime / "protobuf-java.jar")
    publish(out, spec["groupId"], spec["artifactId"], spec["version"], target, [("com.google.protobuf", "protobuf-java", model["version"])])
    return {"kind": "native-buf-generated-java", "selection": spec, "nativeProducer": str(producer),
            "nativeConfigSha256": sha(config), "nativeImageSha256": sha(producer / "image.binpb"),
            "nativeProtocVersion": (producer / "native-protoc-version.txt").read_text().strip(),
            "nativeBufVersion": (producer / "native-buf-version.txt").read_text().strip(),
            "runtime": str(runtime), "runtimeJarSha256": model["jarSha256"],
            "nativeSources": {str(p.relative_to(root)): sha(p) for p in sources},
            "sdkDuplicates": duplicates, "classes": compiled, "jarSha256": sha(target)}


def grpc(out, spec_file):
    spec = json.loads(spec_file.read_text())
    options = spec["options"]
    producer = Path(spec["producer"])
    messages = Path(spec["javaBindings"])
    runtime = Path(spec["javaRuntime"])
    repository = Path(spec["grpcRuntime"]).resolve(strict=True)
    graph = json.loads((repository / "purifier-runtime-modules.json").read_text())["modules"]
    selected = {}
    for module in graph:
        coordinates = tuple(module[key] for key in ("group", "name", "version"))
        if not all(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", value) for value in coordinates):
            raise ValueError("invalid Java gRPC runtime coordinate")
        group, name, version = coordinates
        if (group, name) in selected or (group, name) == ("com.google.protobuf", "protobuf-java"):
            raise ValueError("Java gRPC closure repeats a module or supplies the compiler-owned Protobuf runtime")
        path = repository / group.replace(".", "/") / name / version / f"{name}-{version}.jar"
        if not path.resolve(strict=True).is_relative_to(repository) or not path.is_file():
            raise ValueError("Java gRPC runtime JAR escapes its locked repository")
        selected[group, name] = (version, path)
    grpc_coordinates = [("io.grpc", name, spec["pluginVersion"]) for name in ("grpc-api", "grpc-protobuf", "grpc-stub")]
    for group, name, version in grpc_coordinates:
        if (group, name) not in selected or selected[group, name][0] != version:
            raise ValueError("Java gRPC runtime does not match the selected generator: " + name)

    schemas = (producer / "schemas").resolve(strict=True)
    for entry in options["entrypoints"]:
        path = Path(entry)
        if path.is_absolute() or path.as_posix() != entry or not (schemas / path).resolve(strict=True).is_relative_to(schemas):
            raise ValueError("Java gRPC schema entrypoint escapes the captured schema tree")
    image = producer / "image.binpb"
    generated = out / "generated"
    generated.mkdir()
    command(out, "protoc-grpc", [
        spec["compiler"], "--descriptor_set_in=" + str(image),
        "--plugin=protoc-gen-grpc-java=" + spec["plugin"],
        "--grpc-java_out=@generated=omit:" + str(generated), *options["entrypoints"],
    ])
    sources = sorted(generated.rglob("*.java"))
    if not sources:
        raise ValueError("native Java gRPC generator produced no service stubs")
    classpath = [messages / "bindings.jar", runtime / "protobuf-java.jar", *(path for _, path in selected.values())]
    target, compiled = compile_jar(out, sources, spec["javac"], spec["jar"], options["version"],
                                   ":".join(map(str, classpath)))
    message_coordinates = tuple(spec["javaPackage"][key] for key in ("groupId", "artifactId", "version"))
    protobuf_version = json.loads((runtime / "proof/model.json").read_text())["version"]
    publish(out, options["groupId"], options["artifactId"], options["version"], target, [
        message_coordinates, ("com.google.protobuf", "protobuf-java", protobuf_version), *grpc_coordinates,
    ])
    return {"kind": "native-buf-generated-java-grpc", "nativeImageSha256": sha(image),
            "pluginVersion": spec["pluginVersion"], "classpath": {str(path): sha(path) for path in classpath},
            "generatedSources": {str(path.relative_to(generated)): sha(path) for path in sources},
            "classes": compiled, "jarSha256": sha(target)}


def kotlin_grpc(out, spec_file):
    spec = json.loads(spec_file.read_text())
    options = spec["options"]
    java_options = spec["javaGrpcPackage"]
    image = Path(spec["producer"]) / "image.binpb"
    stubs = Path(spec["javaStubs"])
    model = json.loads((stubs / "proof/model.json").read_text())
    if model["nativeImageSha256"] != sha(image):
        raise ValueError("Kotlin and Java gRPC stubs need the same Buf descriptor")

    runtime = Path(spec["javaGrpcRuntime"])
    modules = {
        (item["group"], item["name"]): item["version"]
        for item in json.loads((runtime / "purifier-runtime-modules.json").read_text())["modules"]
    }
    required = [
        ("io.grpc", "grpc-kotlin-stub"),
        ("io.grpc", "grpc-stub"),
        ("org.jetbrains.kotlin", "kotlin-stdlib"),
        ("org.jetbrains.kotlinx", "kotlinx-coroutines-core-jvm"),
    ]
    if modules.get(required[0]) != spec["pluginVersion"] or any(key not in modules for key in required):
        raise ValueError("Kotlin gRPC requires generator-matched grpc-kotlin-stub, coroutines and Kotlin stdlib")
    if modules[("org.jetbrains.kotlin", "kotlin-stdlib")] != spec["kotlinVersion"]:
        raise ValueError("Kotlin gRPC stdlib must match the selected Kotlin compiler")
    java_coordinate = tuple(java_options[key] for key in ("groupId", "artifactId", "version"))
    message_identity = tuple(spec["javaPackage"][key] for key in ("groupId", "artifactId"))
    identity = options["groupId"], options["artifactId"]
    if identity in {*modules, java_coordinate[:2], message_identity, ("com.google.protobuf", "protobuf-java")}:
        raise ValueError("Kotlin gRPC bindings coordinates collide with another publication")

    generated = out / "generated"
    generated.mkdir()
    command(out, "protoc-grpckt", [
        spec["protoc"], "--descriptor_set_in=" + str(image),
        "--plugin=protoc-gen-grpckt=" + spec["plugin"],
        "--grpckt_out=" + str(generated), *java_options["entrypoints"],
    ])
    sources = sorted(generated.rglob("*.kt"))
    if not sources:
        raise ValueError("native Kotlin gRPC generator produced no service stubs")

    classpath = [stubs / "bindings.jar", *map(Path, model["classpath"])]
    classes = Path("classes")
    classes.mkdir()
    command(out, "kotlinc", [
        spec["kotlinc"], "-no-stdlib", "-no-reflect", "-jvm-target", "17",
        "-module-name", options["artifactId"], "-cp", ":".join(map(str, classpath)),
        "-d", classes, *sources,
    ])
    compiled = sorted(path.relative_to(classes).as_posix() for path in classes.rglob("*.class"))
    if not compiled:
        raise ValueError("Kotlin gRPC compiler produced no classes")
    for dependency in classpath:
        with zipfile.ZipFile(dependency) as archive:
            if set(compiled).intersection(archive.namelist()):
                raise ValueError(f"generated Kotlin gRPC class shadows a class from {dependency}")
    target = out / "bindings.jar"
    command(out, "jar", [spec["jar"], "--create", "--date=1980-01-01T00:00:02Z",
                         "--file", target, "-C", classes, "."])
    publish(out, *identity, options["version"], target,
            [java_coordinate, *((*key, modules[key]) for key in required)])
    return {
        "kind": "native-buf-generated-kotlin-grpc", "nativeImageSha256": sha(image),
        "pluginVersion": spec["pluginVersion"], "classpath": {str(path): sha(path) for path in classpath},
        "generatedSources": {str(path.relative_to(generated)): sha(path) for path in sources},
        "classes": compiled, "jarSha256": sha(target),
    }


if __name__ == "__main__":
    try:
        mode, output, *args = sys.argv[1:]
        out = Path(output)
        (out / "proof").mkdir(parents=True)
        paths = list(map(Path, args))
        if mode == "grpc":
            model = grpc(out, *paths)
        elif mode == "kotlin-grpc":
            model = kotlin_grpc(out, *paths)
        else:
            model = runtime(out, *paths) if mode == "runtime" else bindings(out, *paths)
            model["javac"] = {"path": args[-2], "version": command(out, "javac-version", [paths[-2], "-version"])}
        (out / "proof/model.json").write_text(json.dumps(model, sort_keys=True, indent=2) + "\n")
    except (ValueError, OSError, AssertionError, KeyError) as error:
        raise SystemExit("buf-purifier: javaPackage: " + str(error))
