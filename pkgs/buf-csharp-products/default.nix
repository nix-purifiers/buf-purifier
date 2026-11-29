# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  python,
  protobuf,
  dotnetCorePackages,
}:
{
  producer,
  csharpPackage,
  csharpRuntime,
}:
let
  options = csharpPackage;
  validated =
    builtins.isAttrs options
    &&
      builtins.attrNames options == [
        "name"
        "sourceDirectory"
        "version"
      ]
    && builtins.isString options.name
    && builtins.match "[A-Za-z0-9][A-Za-z0-9_.-]*" options.name != null
    && lib.toLower options.name != "google.protobuf"
    && builtins.isString options.version
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" options.version != null
    && builtins.isString options.sourceDirectory
    && builtins.match "gen(/[A-Za-z0-9_-]+)+" options.sourceDirectory != null
    && lib.isDerivation csharpRuntime;
  product =
    runCommand "buf-csharp-bindings"
      {
        nativeBuildInputs = [ python ];
        spec = builtins.toJSON {
          producer = toString producer;
          package = options;
          runtime = toString csharpRuntime;
          sdkSource = toString protobuf.src;
          protoc = "${protobuf}/bin/protoc";
          dotnet = "${dotnetCorePackages.sdk_10_0}/bin/dotnet";
        };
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
