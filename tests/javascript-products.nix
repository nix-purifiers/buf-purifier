# SPDX-License-Identifier: MIT
{ pkgs }:
let
  sdk = pkgs.buildNpmPackage {
    pname = "buf-es-fixture-sdk";
    version = "2.12.0";
    src = ./javascript-sdk;
    npmDepsHash = "sha256-k9quQmOIgM/MBxzSzYUTwg8txs4WSDyzr1jnAW/g3Lc=";
    dontNpmBuild = true;
    nativeBuildInputs = [ pkgs.makeWrapper ];
    installPhase = ''
      mkdir -p "$out/lib" "$out/bin"
      cp -r node_modules "$out/lib/"
      makeWrapper ${pkgs.nodejs}/bin/node "$out/bin/protoc-gen-es" \
        --add-flags "$out/lib/node_modules/@bufbuild/protoc-gen-es/bin/protoc-gen-es"
    '';
  };
  runtimeArchive = pkgs.fetchurl {
    url = "https://registry.npmjs.org/@bufbuild/protobuf/-/protobuf-2.12.0.tgz";
    hash = "sha512-B/XlCaFIP8LOwzo+bz5uFzATYokcwCKQcghqnlfwSmM5eX/qTkvDBnDPs+gXtX/RyjxJ4DRikECcPJbyALA8FA==";
  };
  target =
    src: wire:
    let
      built = pkgs.buf-purifier.buildBufProject {
        inherit src;
        nativeBuildInputs = [ pkgs.protoc-gen-go ];
        javascriptPackage = {
          name = "proof-bindings";
          version = "1.0.0";
          entrypoint = "purifier/proof/v1/answer_pb";
        };
        javascriptSdk = {
          inherit runtimeArchive;
          generator = "${sdk}/bin/protoc-gen-es";
        };
        javascriptWebjar = {
          groupId = "org.webjars.protobuf";
          artifactId = "proof-bindings";
          version = "1.0.0";
        };
      };
      package = built.packages.javascript-bindings;
      inherit (package) projections;
    in
    {
      inherit wire;
      package = toString package;
      npm = toString projections.npm;
      npmCatalog = projections.npm.catalog;
      web = projections.web.documentRoot;
      resourceJar = projections.java-resources.classPath;
      maven = toString projections.maven;
      mavenCatalog = projections.maven.catalog;
    };
in
pkgs.runCommand "buf-javascript-native-consumers"
  {
    nativeBuildInputs = [
      pkgs.nodejs
      pkgs.typescript
      pkgs.python3
      pkgs.jdk21
      pkgs.chromium
    ];
    spec = builtins.toJSON [
      (target ../examples/go-projection "0a02082a12020801")
      (target ../examples/go-projection-v2 "0a02102a12020801")
    ];
    passAsFile = [ "spec" ];
  }
  ''
    export HOME="$TMPDIR/home" npm_config_cache="$TMPDIR/npm-cache"
    export NO_PROXY=127.0.0.1 no_proxy=127.0.0.1
    mkdir -p "$HOME"
    cp ${./javascript/ResourceConsumer.java} ResourceConsumer.java
    python ${./javascript/consume.py} "$specPath" "$out"
  ''
