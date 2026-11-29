# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  python,
  purifier,
  kotlin,
  jdk25,
}:
{
  producer,
  java,
  kotlinPackage,
  kotlinRuntime,
}:
let
  coordinate = s: builtins.isString s && builtins.match "[A-Za-z0-9_][A-Za-z0-9_.-]*" s != null;
  validated =
    builtins.isAttrs kotlinPackage
    &&
      builtins.attrNames kotlinPackage == [
        "artifactId"
        "groupId"
        "sourceDirectory"
        "version"
      ]
    && builtins.all coordinate [
      kotlinPackage.artifactId
      kotlinPackage.groupId
      kotlinPackage.version
    ]
    && builtins.isString kotlinPackage.sourceDirectory
    && builtins.match "gen(/[A-Za-z0-9_-]+)+" kotlinPackage.sourceDirectory != null
    && builtins.isAttrs kotlinRuntime
    &&
      builtins.attrNames kotlinRuntime == [
        "jar"
        "pom"
      ]
    && builtins.all lib.isDerivation (builtins.attrValues kotlinRuntime);
  bindings =
    runCommand "buf-generated-kotlin-bindings"
      {
        nativeBuildInputs = [
          python
          kotlin
          jdk25
        ];
        spec = builtins.toJSON {
          producer = toString producer;
          package = kotlinPackage;
          javaBindings = toString java.bindings;
          javaRuntime = toString java.runtimePackage;
          protobufKotlinJar = toString kotlinRuntime.jar;
          protobufKotlinPom = toString kotlinRuntime.pom;
          stdlibJar = "${kotlin}/lib/kotlin-stdlib.jar";
          annotationsJar = "${kotlin}/lib/annotations-13.0.jar";
          kotlinVersion = kotlin.version;
          kotlinc = "${kotlin}/bin/kotlinc";
          jar = "${jdk25}/bin/jar";
        };
        passAsFile = [ "spec" ];
      }
      ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        python ${./build.py} "$specPath" "$out"
      '';
  projections = purifier.jvmProjections {
    producer = bindings;
    repository = "${bindings}/repository";
    dependencies = [ (java.bindings // { inherit (java) projections; }) ];
    formats = [
      "maven"
      "ivy"
    ];
    inherit runCommand;
    python3 = python;
  };
in
assert
  validated
  || throw "buf-purifier: kotlinPackage needs Maven coordinates, a gen/ directory, and pinned Kotlin Protobuf JAR and POM";
{
  inherit validated bindings projections;
}
