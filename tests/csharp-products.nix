# SPDX-License-Identifier: MIT
{ pkgs }:
let
  runtime = pkgs.fetchurl {
    url = "https://api.nuget.org/v3-flatcontainer/google.protobuf/3.36.2/google.protobuf.3.36.2.nupkg";
    hash = "sha256-EYJZDbF1+QV3B4V6HfSLIXIm0HMnFs01P6SqRoPTjcs=";
  };
  args = {
    src = ../examples/csharp;
    schemaEntrypoints = [ "proof/v1/answer.proto" ];
  };
  built = pkgs.buf-purifier.buildBufProject (
    args
    // {
      csharpRuntime = runtime;
      csharpPackage = {
        name = "Proof.Buf.Schemas";
        version = "1.0.0";
        sourceDirectory = "gen/csharp";
      };
    }
  );
  repository = built.projections.nuget;
in
assert
  (pkgs.buf-purifier.buildBufProject args).packages.project.drvPath == built.packages.project.drvPath;
pkgs.runCommand "buf-csharp-native-consumer"
  {
    nativeBuildInputs = [
      pkgs.protobuf
      pkgs.dotnetCorePackages.sdk_10_0
      pkgs.jq
    ];
  }
  ''
    export HOME="$TMPDIR/home" DOTNET_CLI_HOME="$TMPDIR/home"
    export DOTNET_NOLOGO=1 DOTNET_CLI_TELEMETRY_OPTOUT=1 NuGetAudit=false
    export NUGET_PACKAGES="$TMPDIR/nuget-packages" NUGET_HTTP_CACHE_PATH="$TMPDIR/nuget-http-cache"
    mkdir -p "$HOME" "$out"
    cp -r ${./csharp} consumer
    chmod -R u+w consumer
    cd consumer
    dotnet restore Consumer.csproj --source ${repository.repository} --disable-build-servers
    dotnet build Consumer.csproj --no-restore --disable-build-servers
    cmp ${repository.package} "$NUGET_PACKAGES/proof.buf.schemas/1.0.0/proof.buf.schemas.1.0.0.nupkg"
    cmp ${runtime} "$NUGET_PACKAGES/google.protobuf/3.36.2/google.protobuf.3.36.2.nupkg"
    for generated in ${built.packages.project}/gen/csharp/*.cs; do
      name=$(basename "$generated")
      expected=$(jq -er --arg name "$name" '.sourceHashes[$name]' ${repository.catalog})
      test "$(sha256sum "$generated" | cut -d ' ' -f 1)" = "$expected"
    done
    sdk=${pkgs.protobuf}
    schemas=${built.packages.project}/schemas
    echo 'value { number: 43 } observed { seconds: 123 }' | \
      protoc -I"$schemas" -I"$sdk/include" --encode=proof.v1.Answer "$schemas/proof/v1/answer.proto" > native.bin
    dotnet bin/Debug/net10.0/Consumer.dll native.bin csharp.bin > "$out/receipt"
    protoc -I"$schemas" -I"$sdk/include" --decode=proof.v1.Answer "$schemas/proof/v1/answer.proto" < csharp.bin > decoded
    grep -Fx '  number: 42' decoded
    grep -Fx '  seconds: 123' decoded
    cat decoded >> "$out/receipt"
  ''
