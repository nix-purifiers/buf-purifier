# SPDX-License-Identifier: MIT
{ pkgs }:
let
  built = import ./java-grpc/project.nix { inherit pkgs; };
  views = built.projections.java-grpc;
in
pkgs.runCommand "buf-java-grpc-native-consumers"
  {
    nativeBuildInputs = [
      pkgs.jdk25
      pkgs.gradle_8
      pkgs.jq
      pkgs.python3
    ];
  }
  ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME" "$out"
    python3 ${./java-grpc/consume.py} ${views.maven} ${views.ivy} ${views.maven.catalog} \
      ${built.packages.java-grpc-bindings} ${built.packages.java-bindings} ${built.packages.java-runtime} \
      ${./java-grpc/Consumer.java} "$out"
  ''
