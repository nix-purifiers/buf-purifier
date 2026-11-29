# SPDX-License-Identifier: MIT
{ pkgs }:
let
  lock = builtins.fromJSON (builtins.readFile ./java-grpc/runtime-lock.json);
  runtime = pkgs.runCommand "buf-java-grpc-runtime-repository" { } ''
    mkdir -p "$out"
    cp ${
      pkgs.writeText "grpc-java-native-modules.json" (builtins.toJSON { inherit (lock) modules; })
    } "$out/purifier-runtime-modules.json"
    ${pkgs.lib.concatStringsSep "\n" (
      pkgs.lib.mapAttrsToList (
        path: hash:
        let
          source = pkgs.fetchurl {
            url = "https://repo.maven.apache.org/maven2/${path}";
            sha256 = hash;
          };
        in
        ''install -Dm444 ${source} "$out/${path}"''
      ) lock.files
    )}
  '';
  built = pkgs.buf-purifier.buildBufProject {
    src = ../examples/java-grpc;
    javaPackage = {
      groupId = "org.example";
      artifactId = "grpc-messages";
      version = "1.0.0";
      sourceDirectory = "gen/java";
    };
    javaGrpcPackage = {
      groupId = "org.example";
      artifactId = "grpc-stubs";
      version = "1.0.0";
      entrypoints = [ "proof/v1/record.proto" ];
    };
    javaGrpcRuntime = runtime;
  };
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
