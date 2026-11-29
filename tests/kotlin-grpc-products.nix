# SPDX-License-Identifier: MIT
{ pkgs }:
let
  built = import ./java-grpc/project.nix {
    inherit pkgs;
    extraLock = builtins.fromJSON (builtins.readFile ./kotlin-grpc/runtime-lock.json);
    extraOptions.kotlinGrpcPackage = {
      groupId = "org.example";
      artifactId = "grpc-coroutines";
      version = "1.0.0";
    };
  };
  views = built.projections.kotlin-grpc;
in
pkgs.runCommand "buf-kotlin-grpc-native-consumers"
  {
    nativeBuildInputs = [
      pkgs.jdk25
      pkgs.gradle_8
      pkgs.kotlin
      pkgs.python3
    ];
  }
  ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME" "$out"
    python3 ${./java-grpc/consume.py} ${views.maven} ${views.ivy} ${views.maven.catalog} \
      ${built.packages.java-grpc-bindings} ${built.packages.java-bindings} ${built.packages.java-runtime} \
      ${./kotlin-grpc/Consumer.kt} "$out" ${built.packages.kotlin-grpc-bindings}
  ''
