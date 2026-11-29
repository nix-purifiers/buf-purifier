# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  writeShellScript,
  fetchurl,
  python,
  protobuf,
  jdk25,
  kotlin,
  purifier,
}:
{
  producer,
  javaPackage,
  javaGrpc,
  javaGrpcPackage,
  javaGrpcRuntime,
  kotlinGrpcPackage,
}:
let
  options = kotlinGrpcPackage;
  valid =
    builtins.isAttrs options
    &&
      builtins.attrNames options == [
        "artifactId"
        "groupId"
        "version"
      ]
    && builtins.all (
      value: builtins.isString value && builtins.match "[A-Za-z0-9_][A-Za-z0-9_.-]*" value != null
    ) (builtins.attrValues options);
  pluginVersion = "1.4.3";
  pluginArtifact = "io/grpc/protoc-gen-grpc-kotlin/${pluginVersion}/protoc-gen-grpc-kotlin-${pluginVersion}-jdk8.jar";
  pluginJar = fetchurl {
    urls = [
      "https://repo.maven.apache.org/maven2/${pluginArtifact}"
      "https://maven-central.storage-download.googleapis.com/maven2/${pluginArtifact}"
    ];
    hash = "sha256-9Bgn3crsV6FTr+j95M8zu2SWdlxfmJBW/E24kxS0NiE=";
  };
  plugin = writeShellScript "buf-protoc-gen-grpc-kotlin" ''
    exec ${jdk25}/bin/java -jar ${pluginJar} "$@"
  '';
  bindings =
    runCommand "buf-generated-kotlin-grpc-bindings"
      {
        nativeBuildInputs = [
          python
          kotlin
          jdk25
        ];
        spec = builtins.toJSON {
          inherit
            producer
            options
            javaPackage
            javaGrpcPackage
            javaGrpcRuntime
            plugin
            pluginVersion
            ;
          javaStubs = javaGrpc;
          protoc = "${protobuf}/bin/protoc";
          kotlinc = "${kotlin}/bin/kotlinc";
          kotlinVersion = kotlin.version;
          jar = "${jdk25}/bin/jar";
        };
        passAsFile = [ "spec" ];
      }
      ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        python ${./java-output.py} kotlin-grpc "$out" "$specPath"
      '';
  projections = purifier.jvmProjections {
    producer = bindings;
    repository = "${bindings}/repository";
    dependencies = [ javaGrpc ];
    formats = [
      "maven"
      "ivy"
    ];
    inherit runCommand;
    python3 = python;
    name = "buf-generated-kotlin-grpc-projection";
  };
in
assert valid || throw "buf-purifier: kotlinGrpcPackage needs Maven coordinates";
bindings
// {
  inherit projections;
  validated = true;
}
