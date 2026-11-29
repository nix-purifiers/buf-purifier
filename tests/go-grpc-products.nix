# SPDX-License-Identifier: MIT
{ pkgs, projector }:
let
  locked = builtins.fromJSON (builtins.readFile ./go-grpc/runtime-lock.json);
  runtime =
    pkgs.runCommand "buf-go-grpc-runtime-proxy" { passthru.catalog = "${runtime}/.catalog"; }
      ''
        mkdir -p "$out"
        cp ${
          pkgs.writeText "go-grpc-native-catalog.json" (
            builtins.toJSON {
              format = "go";
              modules = map (item: { inherit (item) path version; }) locked;
            }
          )
        } "$out/.catalog"
        ${pkgs.lib.concatMapStringsSep "\n" (
          item:
          pkgs.lib.concatStringsSep "\n" (
            pkgs.lib.mapAttrsToList (
              extension: hash:
              let
                file = "${item.path}/@v/${item.version}.${extension}";
                archive = pkgs.fetchurl {
                  url = "https://proxy.golang.org/${file}";
                  sha256 = hash;
                };
              in
              ''install -Dm444 ${archive} "$out/${file}"''
            ) item.files
          )
        ) locked}
      '';
  built = pkgs.buf-purifier.buildBufProject {
    src = ../examples/go-grpc;
    goProjector = projector;
    goPackage = {
      modulePath = "example.test/grpcproof";
      entrypoints = [ "proof/v1/record.proto" ];
      grpc = true;
    };
    goDependencies = [ (runtime // { projections.go = runtime; }) ];
  };
  repository = built.projections.go;
in
pkgs.runCommand "buf-go-grpc-native-consumer"
  {
    nativeBuildInputs = [
      pkgs.go
      pkgs.jq
    ];
  }
  ''
    export HOME="$TMPDIR/home" GOCACHE="$TMPDIR/cache" GOPATH="$TMPDIR/go"
    export GOTOOLCHAIN=local GOWORK=off GOPROXY=file://${repository},off GOSUMDB=off CGO_ENABLED=0
    mkdir -p "$HOME" "$out" consumer
    cd consumer
    cp ${./go-grpc/consumer.go} main.go
    go mod init example.test/grpc-consumer
    version=$(jq -er '.modules[] | select(.path == "example.test/grpcproof").version' ${repository.catalog})
    go get "example.test/grpcproof/lib@$version"
    go run . > "$out/receipt"
    grep -Fx 42 "$out/receipt"
    jq -r '.[] | "\(.path) \(.version) \(.sum)", "\(.path) \(.version)/go.mod \(.goModSum)"' ${./go-grpc/runtime-lock.json} |
      while read -r line; do grep -Fx "$line" go.sum; done
    for archive in ${runtime}/*; do
      diff -r "$archive" "${repository}/$(basename "$archive")"
    done
    cp go.mod go.sum "$out/"
  ''
