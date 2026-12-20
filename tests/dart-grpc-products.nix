# SPDX-License-Identifier: MIT
{ pkgs, pubProjector }:
let
  inherit (import ./dart-toolchain.nix { inherit pkgs pubProjector; }) pub;
  built = import ./dart-grpc-project.nix { inherit pkgs pubProjector; };
  projection = built.projections.pub;
  consumer = pub {
    src = ./dart-grpc-consumer;
    pathSources = projection.pathSources;
    testCommand = ''
      image=${built.packages.project}/image.binpb
      protoc=${pkgs.protobuf}/bin/protoc
      printf 'value: 41\n' |
        "$protoc" --descriptor_set_in="$image" --encode=proof.v1.Request proof/v1/record.proto > input.bin
      dart run bin/consume.dart input.bin output.bin
      "$protoc" --descriptor_set_in="$image" --decode=proof.v1.Reply proof/v1/record.proto < output.bin > decoded
      grep -Fx 'answer: 42' decoded
      expected=$(${pkgs.jq}/bin/jq -er '.generated["proof/v1/record.pbgrpc.dart"]' ${projection.catalog})
      printf '%s  %s\n' "$expected" ${projection.source}/lib/proof/v1/record.pbgrpc.dart | sha256sum --check
      mkdir unpacked
      tar -xf ${projection.sourceArchive} -C unpacked
      diff -r unpacked ${projection.source}
    '';
  };
in
consumer.tests
