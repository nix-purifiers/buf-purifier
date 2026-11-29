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
in
{
  inherit
    pub
    plugin
    version
    archive
    runtime
    ;
}
