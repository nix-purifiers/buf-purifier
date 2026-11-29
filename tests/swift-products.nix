# SPDX-License-Identifier: MIT
{ pkgs }:
let
  args = {
    src = ../examples/csharp;
    schemaEntrypoints = [ "proof/v1/answer.proto" ];
  };
  built = pkgs.buf-purifier.buildBufProject (
    args
    // {
      swiftPackage.name = "ProofSchemas";
      swiftRuntime = {
        version = "1.39.0";
        source = pkgs.fetchFromGitHub {
          owner = "apple";
          repo = "swift-protobuf";
          rev = "3d537cb81aef272a03cb3be815439e9bf0eb3bd3";
          hash = "sha256-BINU2Lu0aUyXDCfXEuI5+iJ9Fo1ReOVNzyJ+SU3vzbw=";
        };
      };
    }
  );
  projection = built.projections.swiftpm;
  selected = pkgs.buf-purifier.purifier.projectInputs {
    dependencies = [ built.packages.swift-bindings ];
    formats = [ "swiftpm" ];
  };
in
assert
  (pkgs.buf-purifier.buildBufProject args).packages.project.drvPath == built.packages.project.drvPath;
assert toString (builtins.head selected).repository == projection.source;
pkgs.swiftPackages.stdenv.mkDerivation {
  name = "buf-swift-native-consumer";
  nativeBuildInputs = [
    pkgs.swiftPackages.swift
    pkgs.swiftPackages.swiftpm
    pkgs.protobuf
    pkgs.unzip
    pkgs.jq
  ];
  dontUnpack = true;
  dontConfigure = true;
  dontInstall = true;
  buildPhase = ''
    export HOME="$TMPDIR/home" XDG_CACHE_HOME="$TMPDIR/cache"
    mkdir -p "$HOME" "$XDG_CACHE_HOME" "$out" Sources/Consumer
    cp ${./swift/Consumer.swift} Sources/Consumer/main.swift
    cat > Package.swift <<'SWIFT'
    // swift-tools-version: 6.2
    import PackageDescription
    let package = Package(
        name: "Consumer",
        dependencies: [.package(path: "${projection.source}")],
        targets: [.executableTarget(
            name: "Consumer",
            dependencies: [.product(name: "ProofSchemas", package: "ProofSchemas")]
        )]
    )
    SWIFT
    unzip -q ${projection.sourceArchive} -d archive
    diff -r ${projection.portableSource} archive/ProofSchemas
    diff -r ${projection.portableSource}/Sources ${projection.source}/Sources
    swift package --package-path archive/ProofSchemas dump-package > "$TMPDIR/portable.json"
    jq -e '[.. | strings] | index("https://github.com/apple/swift-protobuf.git") != null' "$TMPDIR/portable.json"
    swift build --jobs "$NIX_BUILD_CORES"
    image=${built.packages.project}/image.binpb
    echo 'value { number: 43 } observed { seconds: 123 }' | protoc --descriptor_set_in="$image" --encode=proof.v1.Answer proof/v1/answer.proto > native.bin
    .build/debug/Consumer native.bin swift.bin > "$out/receipt"
    protoc --descriptor_set_in="$image" --decode=proof.v1.Answer proof/v1/answer.proto < swift.bin > decoded
    grep -Fx '  number: 42' decoded
    grep -Fx '  seconds: 123' decoded
    cat decoded >> "$out/receipt"
  '';
}
