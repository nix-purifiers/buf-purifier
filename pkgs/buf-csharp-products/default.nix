# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  python,
  protobuf,
  grpc,
  dotnetCorePackages,
}:
{
  producer,
  csharpPackage,
  csharpRuntime,
  csharpGrpcRuntime ? null,
}:
let
  options = csharpPackage;
  services = options ? grpcEntrypoints;
  validated =
    builtins.isAttrs options
    && builtins.all (
      key:
      builtins.elem key [
        "grpcEntrypoints"
        "name"
        "sourceDirectory"
        "version"
      ]
    ) (builtins.attrNames options)
    && builtins.isString options.name
    && builtins.match "[A-Za-z0-9][A-Za-z0-9_.-]*" options.name != null
    && lib.toLower options.name != "google.protobuf"
    && builtins.isString options.version
    && builtins.match "(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)" options.version != null
    && builtins.isString options.sourceDirectory
    && builtins.match "gen(/[A-Za-z0-9_-]+)+" options.sourceDirectory != null
    && lib.isDerivation csharpRuntime
    && (
      !services
      || (
        lib.isDerivation csharpGrpcRuntime
        && lib.toLower options.name != "grpc.core.api"
        && builtins.isList options.grpcEntrypoints
        && options.grpcEntrypoints != [ ]
        && lib.unique options.grpcEntrypoints == options.grpcEntrypoints
        && builtins.all (
          entry: builtins.isString entry && lib.hasSuffix ".proto" entry
        ) options.grpcEntrypoints
      )
    );
  product =
    runCommand "buf-csharp-bindings"
      {
        nativeBuildInputs = [ python ];
        spec = builtins.toJSON (
          {
            producer = toString producer;
            package = options;
            runtime = toString csharpRuntime;
            sdkSource = toString protobuf.src;
            protoc = "${protobuf}/bin/protoc";
            dotnet = "${dotnetCorePackages.sdk_10_0}/bin/dotnet";
          }
          // lib.optionalAttrs services {
            grpcPlugin = "${lib.getBin grpc}/bin/grpc_csharp_plugin";
            grpcRuntime = toString csharpGrpcRuntime;
          }
        );
        passAsFile = [ "spec" ];
      }
      ''
        export HOME="$TMPDIR/home" DOTNET_CLI_HOME="$TMPDIR/home"
        export DOTNET_NOLOGO=1 DOTNET_CLI_TELEMETRY_OPTOUT=1 NuGetAudit=false
        export NUGET_PACKAGES="$TMPDIR/nuget-packages" NUGET_HTTP_CACHE_PATH="$TMPDIR/nuget-http-cache"
        mkdir -p "$HOME"
        python ${./package.py} "$specPath" "$out"
      '';
in
assert
  validated
  || throw "buf-purifier: csharpPackage needs NuGet coordinates, a gen/ directory, and a pinned Google.Protobuf archive";
{
  inherit validated;
  package = product // {
    projections.nuget = {
      producer = product;
      repository = "${product}/feed";
      catalog = "${product}/catalog.json";
      package = "${product}/feed/${options.name}.${options.version}.nupkg";
      targetFramework = "net10.0";
    };
  };
}
