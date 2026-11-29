# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  python3,
  swiftPackages,
  protobuf,
  zip,
}:
{
  producer,
  schemaEntrypoints,
  swiftPackage,
  swiftRuntime,
}:
let
  valid =
    builtins.isAttrs swiftPackage
    && builtins.attrNames swiftPackage == [ "name" ]
    && builtins.isString swiftPackage.name
    && builtins.match "[A-Za-z][A-Za-z0-9_]*" swiftPackage.name != null
    && swiftPackage.name != "SwiftProtobuf"
    && schemaEntrypoints != [ ]
    && builtins.all builtins.isString schemaEntrypoints
    && builtins.isAttrs swiftRuntime
    &&
      builtins.attrNames swiftRuntime == [
        "source"
        "version"
      ]
    && lib.isDerivation swiftRuntime.source
    && builtins.isString swiftRuntime.version
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" swiftRuntime.version != null;
  generator = swiftPackages.stdenv.mkDerivation {
    pname = "buf-swift-protobuf-plugin";
    inherit (swiftRuntime) version;
    src = swiftRuntime.source;
    nativeBuildInputs = [
      swiftPackages.swift
      swiftPackages.swiftpm
    ];
    dontConfigure = true;
    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/home" XDG_CACHE_HOME="$TMPDIR/cache"
      mkdir -p "$HOME" "$XDG_CACHE_HOME"
      swift build --product protoc-gen-swift --jobs "$NIX_BUILD_CORES"
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      install -m755 .build/debug/protoc-gen-swift "$out/bin/"
      runHook postInstall
    '';
  };
  python = python3.withPackages (ps: [ ps.protobuf ]);
  product =
    runCommand "buf-generated-swift-package"
      {
        nativeBuildInputs = [
          python
          zip
        ];
        spec = builtins.toJSON {
          inherit producer;
          package = swiftPackage;
          entrypoints = schemaEntrypoints;
          runtimeVersion = swiftRuntime.version;
          sdkSource = toString swiftRuntime.source;
          protoc = "${protobuf}/bin/protoc";
          plugin = "${generator}/bin/protoc-gen-swift";
        };
        passAsFile = [ "spec" ];
      }
      ''
        python ${./build.py} "$specPath" "$out"
        name=${lib.escapeShellArg swiftPackage.name}
        mkdir release
        cp -r "$out/package" "release/$name"
        cd release
        find "$name" -exec touch -h -d @1 {} +
        find "$name" -print | LC_ALL=C sort | zip -qX "$out/source.zip" -@
      '';
  local = "${product}/local/${swiftPackage.name}";
in
assert
  valid
  || throw "buf-purifier: Swift needs a package name, schema entrypoints, and a pinned SwiftProtobuf source and version";
product
// {
  projections.swiftpm = {
    producer = product;
    outPath = local;
    source = local;
    portableSource = "${product}/package";
    sourceArchive = "${product}/source.zip";
    catalog = "${product}/catalog.json";
    runtime = swiftRuntime.source;
  };
}
