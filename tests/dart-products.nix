# SPDX-License-Identifier: MIT
{ pkgs, pubProjector }:
let
  pub = pkgs.callPackage (pubProjector + "/pkgs/build-pub-project") {
    inherit (pkgs.buf-purifier) purifier;
  };
  plugin = (pub { src = ./dart-generator; }).packages.protoc-gen-dart;
  version = "6.1.0";
  archive = pkgs.fetchurl {
    url = "https://pub.dev/api/archives/protobuf-${version}.tar.gz";
    sha256 = "13b6717366aa7ec3792dd62c19c7d33a785708224365f2db23c5ca01f1c1a0f2";
  };
  runtime = pkgs.runCommand "dart-protobuf-${version}-source" { } ''
    mkdir -p "$out"
    tar -xf ${archive} -C "$out"
  '';
  args = {
    src = ../examples/csharp;
    schemaEntrypoints = [ "proof/v1/answer.proto" ];
  };
  built = pkgs.buf-purifier.buildBufProject (
    args
    // {
      dartPackage = {
        name = "proof_schemas";
        version = "1.0.0";
      };
      dartPlugin = plugin;
      dartRuntime = {
        inherit version;
        source = runtime;
      };
    }
  );
  projection = built.projections.pub;
  consumer = pub {
    src = ./dart-consumer;
    pathSources = projection.pathSources;
    testCommand = ''
      image=${built.packages.project}/image.binpb
      protoc=${pkgs.protobuf}/bin/protoc
      echo 'value { number: 43 } observed { seconds: 123 }' |
        "$protoc" --descriptor_set_in="$image" --encode=proof.v1.Answer proof/v1/answer.proto > input.bin
      dart run bin/consume.dart input.bin output.bin
      "$protoc" --descriptor_set_in="$image" --decode=proof.v1.Answer proof/v1/answer.proto < output.bin > decoded
      grep -Fx '  number: 42' decoded
      grep -Fx '  seconds: 123' decoded
      mkdir unpacked
      tar -xf ${projection.sourceArchive} -C unpacked
      diff -r unpacked ${projection.source}
    '';
  };
in
assert
  (pkgs.buf-purifier.buildBufProject args).packages.project.drvPath == built.packages.project.drvPath;
consumer.tests
