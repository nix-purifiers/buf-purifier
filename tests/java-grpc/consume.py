# SPDX-License-Identifier: MIT
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

maven, ivy, catalog, stubs, messages, protobuf, consumer, out, *companions = map(Path, sys.argv[1:])
modules = {(m["group"], m["name"]): m["version"] for m in json.loads(catalog.read_text())["modules"]}
expected = [("grpc-stubs", stubs / "bindings.jar"), ("grpc-messages", messages / "bindings.jar"),
            ("protobuf-java", protobuf / "protobuf-java.jar")]
artifact = "grpc-stubs"
if companions:
    artifact = "grpc-coroutines"
    expected.append((artifact, companions[0] / "bindings.jar"))
    model = json.loads((companions[0] / "proof/model.json").read_text())
    runtime = {
        Path(path).name: sha256 for path, sha256 in model["classpath"].items()
        if Path(path).name.startswith(("grpc-kotlin-stub-", "kotlinx-coroutines-core-jvm-", "kotlin-stdlib-"))
    }
coordinates = [
    f"{group}:{name}:{modules[group, name]}"
    for group, name in [("org.example", artifact), ("io.grpc", "grpc-inprocess")]
]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


for layout in ("maven", "ivy"):
    work = Path(layout)
    work.mkdir()
    source = work / ("Consumer.kt" if companions else "Consumer.java")
    shutil.copyfile(consumer, source)
    repos = f"maven {{ url = uri({json.dumps(str(maven))}) }}"
    if layout == "ivy":
        repos = f"""ivy {{
            url = uri({json.dumps(str(ivy))})
            patternLayout {{
                ivy '[organisation]/[module]/[revision]/ivys/ivy.xml'
                artifact '[organisation]/[module]/[revision]/jars/[artifact].[ext]'
            }}
            metadataSources {{ ivyDescriptor() }}
        }}\n""" + repos
    (work / "settings.gradle").write_text("rootProject.name = 'grpc-consumer'\n")
    (work / "build.gradle").write_text(
        f"repositories {{ {repos} }}\nconfigurations {{ proof }}\n"
        + "dependencies {\n" + "".join(f"proof {json.dumps(c)}\n" for c in coordinates) + "}\n"
        + "tasks.register('resolve') { doLast { configurations.proof.files.each { println('JAR\\t' + it.absolutePath) } } }\n"
    )
    result = subprocess.run(["gradle", "--no-daemon", "--offline", "--console=plain", "-g", work / "cache",
                             "-p", work, "resolve"], check=True, text=True, stdout=subprocess.PIPE)
    paths = [Path(line.split("\t", 1)[1]) for line in result.stdout.splitlines() if line.startswith("JAR\t")]
    for prefix, original in expected:
        selected, = [p for p in paths if p.name == prefix + ".jar" or p.name.startswith(prefix + "-")]
        assert digest(selected) == digest(original), (selected, original)
        if layout == "ivy":
            assert selected.is_relative_to(ivy), selected
    if companions:
        assert any(name.startswith("grpc-kotlin-stub-") for name in runtime)
        assert any(name.startswith("kotlinx-coroutines-core-jvm-") for name in runtime)
        assert any(name.startswith("kotlin-stdlib-") for name in runtime)
        for name, hash_value in runtime.items():
            stem = name.removesuffix(".jar")
            selected, = [p for p in paths if p.name == name or p.name.startswith(stem + "-nix-")]
            assert digest(selected) == hash_value, selected
    cp = ":".join(map(str, paths))
    if companions:
        subprocess.run(["kotlinc", "-no-stdlib", "-no-reflect", "-jvm-target", "17",
                        "-cp", cp, "-d", work, source], check=True)
    else:
        subprocess.run(["javac", "--release", "17", "-cp", cp, "-d", work, source], check=True)
    entry = "proof.ConsumerKt" if companions else "proof.Consumer"
    rpc = subprocess.check_output(["java", "-cp", str(work) + ":" + cp, entry], text=True)
    assert rpc.strip() == "42", rpc
    (out / f"{layout}.json").write_text(json.dumps({"rpc": 42, "jars": {str(p): digest(p) for p in paths}},
                                                sort_keys=True, indent=2) + "\n")
