# SPDX-License-Identifier: MIT
{ pkgs, pubProjector }:
let
  inherit (import ./dart-toolchain.nix { inherit pkgs pubProjector; }) plugin version runtime;
  lock = builtins.fromJSON (builtins.readFile ./dart-grpc-consumer/pub-purifier.lock.json);
  grpcVersion = lock.hosted.grpc.version;
  grpcArchive = pkgs.fetchurl {
    url = lock.hosted.grpc.archiveUrl;
    inherit (lock.hosted.grpc) sha256;
  };
  grpcSource = pkgs.runCommand "dart-grpc-${grpcVersion}-source" { } ''
    mkdir -p "$out"
    tar -xf ${grpcArchive} -C "$out"
  '';
  args = {
    src = ../examples/java-grpc;
    schemaEntrypoints = [ "proof/v1/record.proto" ];
  };
  built = pkgs.buf-purifier.buildBufProject (
    args
    // {
      dartPackage = {
        name = "proof_dart_grpc";
        version = "1.0.0";
        grpc = true;
      };
      dartPlugin = plugin;
      dartRuntime = {
        inherit version;
        source = runtime;
      };
      dartGrpcRuntime = {
        version = grpcVersion;
        source = grpcSource;
      };
    }
  );
in
assert
  (pkgs.buf-purifier.buildBufProject args).packages.project.drvPath == built.packages.project.drvPath;
built
