# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  protobuf,
  python3,
}:
{
  producer,
  schemaEntrypoints,
  dartPackage,
  dartPlugin,
  dartRuntime,
}:
let
  valid =
    builtins.isAttrs dartPackage
    &&
      builtins.attrNames dartPackage == [
        "name"
        "version"
      ]
    && builtins.match "[a-z][a-z0-9_]*" dartPackage.name != null
    && dartPackage.name != "protobuf"
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" dartPackage.version != null
    && builtins.isAttrs dartRuntime
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" dartRuntime.version != null
    && lib.isDerivation dartPlugin
    && lib.isDerivation dartRuntime.source
    && schemaEntrypoints != [ ];
  python = python3.withPackages (ps: [
    ps.protobuf
    ps.pyyaml
  ]);
  product =
    runCommand "buf-generated-dart-package"
      {
        nativeBuildInputs = [ python ];
        spec = builtins.toJSON {
          inherit producer schemaEntrypoints;
          package = dartPackage;
          runtime = {
            inherit (dartRuntime) version;
            source = toString dartRuntime.source;
          };
          compiler = "${protobuf}/bin/protoc";
          plugin = "${dartPlugin}/bin/protoc-gen-dart";
        };
        passAsFile = [ "spec" ];
      }
      ''
        python ${./build.py} "$specPath" "$out"
        tar --sort=name --mtime=@1 --owner=0 --group=0 --numeric-owner \
          -C "$out/package" -cf - . | gzip -n > "$out/source.tar.gz"
      '';
in
assert
  valid
  || throw "buf-purifier: Dart needs package metadata, schema entrypoints, a native plugin, and pinned protobuf runtime";
product
// {
  projections.pub = {
    producer = product;
    outPath = "${product}/package";
    source = "${product}/package";
    pathSources = [
      {
        src = product;
        root = "package";
      }
    ];
    sourceArchive = "${product}/source.tar.gz";
    catalog = "${product}/catalog.json";
  };
}
