# SPDX-License-Identifier: MIT
{ pkgs }:
let
  archives = pkgs.lib.mapAttrs (
    path: hash:
    pkgs.fetchurl {
      url = "https://api.nuget.org/v3-flatcontainer/${path}";
      inherit hash;
    }
  ) (builtins.fromJSON (builtins.readFile ./csharp-grpc/runtime-lock.json));
  protobuf = pkgs.fetchurl {
    url = "https://api.nuget.org/v3-flatcontainer/google.protobuf/3.36.2/google.protobuf.3.36.2.nupkg";
    hash = "sha256-EYJZDbF1+QV3B4V6HfSLIXIm0HMnFs01P6SqRoPTjcs=";
  };
  built = pkgs.buf-purifier.buildBufProject {
    src = ../examples/csharp-grpc;
    csharpRuntime = protobuf;
    csharpGrpcRuntime = archives."grpc.core.api/2.85.0/grpc.core.api.2.85.0.nupkg";
    csharpPackage = {
      name = "Proof.Buf.Grpc";
      version = "1.0.0";
      sourceDirectory = "gen/csharp";
      grpcEntrypoints = [ "proof/v1/record.proto" ];
    };
  };
  projection = built.projections.nuget;
in
assert
  (pkgs.buf-purifier.buildBufProject { src = ../examples/csharp-grpc; }).packages.project.drvPath
  == built.packages.project.drvPath;
pkgs.runCommand "buf-csharp-grpc-native-consumer"
  {
    nativeBuildInputs = [ pkgs.dotnetCorePackages.sdk_10_0 ];
  }
  ''
    export HOME="$TMPDIR/home" DOTNET_CLI_HOME="$TMPDIR/home"
    export DOTNET_NOLOGO=1 DOTNET_CLI_TELEMETRY_OPTOUT=1 NuGetAudit=false
    export NUGET_PACKAGES="$TMPDIR/nuget-packages" NUGET_HTTP_CACHE_PATH="$TMPDIR/nuget-cache"
    mkdir -p "$HOME" "$out" consumer transport
    cp ${./csharp-grpc/Consumer.csproj} consumer/Consumer.csproj
    cp ${./csharp-grpc/Program.cs} consumer/Program.cs
    ${pkgs.lib.concatStringsSep "\n" (
      pkgs.lib.mapAttrsToList (path: archive: "ln -s ${archive} transport/${baseNameOf path}") (
        builtins.removeAttrs archives [ "grpc.core.api/2.85.0/grpc.core.api.2.85.0.nupkg" ]
      )
    )}
    dotnet restore consumer/Consumer.csproj --source ${projection.repository} --source "$PWD/transport" --disable-build-servers
    dotnet build consumer/Consumer.csproj --no-restore --disable-build-servers
    cmp ${projection.package} "$NUGET_PACKAGES/proof.buf.grpc/1.0.0/proof.buf.grpc.1.0.0.nupkg"
    cmp ${projection.repository}/Grpc.Core.Api.2.85.0.nupkg "$NUGET_PACKAGES/grpc.core.api/2.85.0/grpc.core.api.2.85.0.nupkg"
    cmp ${protobuf} "$NUGET_PACKAGES/google.protobuf/3.36.2/google.protobuf.3.36.2.nupkg"
    dotnet consumer/bin/Debug/net10.0/Consumer.dll > "$out/receipt"
    grep -Fx 42 "$out/receipt"
  ''
