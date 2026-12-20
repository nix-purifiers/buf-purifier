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
  dartGrpcRuntime,
}:
let
  grpc = dartPackage.grpc or false;
  validRuntime =
    runtime:
    builtins.isAttrs runtime
    && builtins.isString (runtime.version or null)
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" runtime.version != null
    && lib.isDerivation (runtime.source or null);
  valid =
    builtins.isAttrs dartPackage
    &&
      builtins.attrNames (removeAttrs dartPackage [ "grpc" ]) == [
        "name"
        "version"
      ]
    && builtins.isBool grpc
    && builtins.match "[a-z][a-z0-9_]*" dartPackage.name != null
    && dartPackage.name != "protobuf"
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" dartPackage.version != null
    && validRuntime dartRuntime
    && (!grpc || (dartPackage.name != "grpc" && validRuntime dartGrpcRuntime))
    && lib.isDerivation dartPlugin
    && schemaEntrypoints != [ ];
  python = python3.withPackages (ps: [
    ps.protobuf
    ps.pyyaml
  ]);
  product =
    runCommand "buf-generated-dart-package"
      {
        nativeBuildInputs = [ python ];
        spec = builtins.toJSON (
          {
            inherit producer schemaEntrypoints;
            package = removeAttrs dartPackage [ "grpc" ];
            runtime = {
              inherit (dartRuntime) version;
              source = toString dartRuntime.source;
            };
            compiler = "${protobuf}/bin/protoc";
            plugin = "${dartPlugin}/bin/protoc-gen-dart";
          }
          // lib.optionalAttrs grpc { grpcRuntime = dartGrpcRuntime; }
        );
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
