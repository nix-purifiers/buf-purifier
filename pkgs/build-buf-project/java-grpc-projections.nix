# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  writeShellScript,
  python,
  protobuf,
  protoc-gen-grpc-java,
  jdk25,
  purifier,
  stdenv,
}:
{
  producer,
  java,
  javaPackage,
  javaGrpcPackage,
  javaGrpcRuntime,
}:
let
  options = javaGrpcPackage;
  valid =
    builtins.isAttrs options
    &&
      builtins.attrNames options == [
        "artifactId"
        "entrypoints"
        "groupId"
        "version"
      ]
    &&
      builtins.all
        (value: builtins.isString value && builtins.match "[A-Za-z0-9_][A-Za-z0-9_.-]*" value != null)
        [
          options.groupId
          options.artifactId
          options.version
        ]
    &&
      [
        options.groupId
        options.artifactId
      ] != [
        javaPackage.groupId
        javaPackage.artifactId
      ]
    && builtins.isList options.entrypoints
    && options.entrypoints != [ ]
    && lib.unique options.entrypoints == options.entrypoints
    && builtins.all (value: builtins.isString value && lib.hasSuffix ".proto" value) options.entrypoints
    && lib.isDerivation javaGrpcRuntime;
  # Keep the upstream executable intact. Rewriting the ELF of this pin
  # crashes before it accepts the CodeGeneratorRequest.
  unmodified = runCommand "grpc-java-generator-${protoc-gen-grpc-java.version}" { } ''
    install -Dm755 ${protoc-gen-grpc-java.src} "$out/bin/protoc-gen-grpc-java"
  '';
  plugin = writeShellScript "buf-protoc-gen-grpc-java" ''
    exec ${stdenv.cc.bintools.dynamicLinker} \
      --library-path ${
        lib.makeLibraryPath [
          stdenv.cc.cc.lib
          stdenv.cc.libc
        ]
      } \
      ${unmodified}/bin/protoc-gen-grpc-java "$@"
  '';
  bindings =
    runCommand "buf-generated-java-grpc-bindings"
      {
        nativeBuildInputs = [ python ];
        spec = builtins.toJSON {
          inherit
            options
            javaPackage
            producer
            plugin
            ;
          javaBindings = java.bindings;
          javaRuntime = java.runtimePackage;
          grpcRuntime = javaGrpcRuntime;
          pluginVersion = protoc-gen-grpc-java.version;
          compiler = "${protobuf}/bin/protoc";
          javac = "${jdk25}/bin/javac";
          jar = "${jdk25}/bin/jar";
        };
        passAsFile = [ "spec" ];
      }
      ''
        python ${./java-output.py} grpc "$out" "$specPath"
      '';
  projections = purifier.jvmProjections {
    producer = bindings;
    repository = "${bindings}/repository";
    runtimeRepository = javaGrpcRuntime;
    dependencies = [ (java.bindings // { inherit (java) projections; }) ];
    formats = [
      "maven"
      "ivy"
    ];
    inherit runCommand;
    python3 = python;
    name = "buf-generated-java-grpc-projection";
  };
in
assert
  valid
  || throw "buf-purifier: javaGrpcPackage needs distinct JVM coordinates, schema entrypoints and a locked Java gRPC runtime repository";
bindings
// {
  inherit projections;
  validated = true;
}
