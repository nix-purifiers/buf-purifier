# SPDX-License-Identifier: MIT
{
  pkgs,
  extraLock ? {
    files = { };
    modules = [ ];
  },
  extraOptions ? { },
}:
let
  fetchMaven = import ../maven-central.nix pkgs.fetchurl;
  javaLock = builtins.fromJSON (builtins.readFile ./runtime-lock.json);
  lock = {
    files = javaLock.files // extraLock.files;
    modules = javaLock.modules ++ extraLock.modules;
  };
  runtime = pkgs.runCommand "buf-java-grpc-runtime-repository" { } ''
    mkdir -p "$out"
    cp ${
      pkgs.writeText "grpc-java-native-modules.json" (builtins.toJSON { inherit (lock) modules; })
    } "$out/purifier-runtime-modules.json"
    ${pkgs.lib.concatStringsSep "\n" (
      pkgs.lib.mapAttrsToList (
        path: hash:
        let
          source = fetchMaven path hash;
        in
        ''install -Dm444 ${source} "$out/${path}"''
      ) lock.files
    )}
  '';
  built = pkgs.buf-purifier.buildBufProject (
    {
      src = ../../examples/java-grpc;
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
    }
    // extraOptions
  );
in
built
