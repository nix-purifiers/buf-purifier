# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  python,
  protobuf,
  grpc,
  openssl,
  stdenv,
  pkg-config,
  cmake,
}:
{ producer, cppPackage }:
let
  services = cppPackage.grpc or false;
  sdkInputs = [
    protobuf
  ]
  ++ lib.optionals services [
    grpc
    openssl
  ];
  label = s: builtins.isString s && builtins.match "[A-Za-z0-9_][A-Za-z0-9_.+-]*" s != null;
  valid =
    builtins.isAttrs cppPackage
    && builtins.all (
      key:
      builtins.elem key [
        "grpc"
        "name"
        "version"
      ]
    ) (builtins.attrNames cppPackage)
    && cppPackage ? name
    && cppPackage ? version
    && builtins.isBool services
    && label cppPackage.name
    && builtins.isString cppPackage.version
    && builtins.match "[A-Za-z0-9][A-Za-z0-9_.+-]*" cppPackage.version != null;
  package =
    runCommand "buf-${cppPackage.name}-cpp-${cppPackage.version}"
      {
        nativeBuildInputs = [
          python
          stdenv.cc
          pkg-config
          cmake
        ];
        buildInputs = sdkInputs;
        passthru = {
          includeDirectory = "${package}/include";
          pkgConfigDirectory = "${package}/lib/pkgconfig";
          cmakePrefixPath = "${package}";
          abi = "c++";
        };
      }
      ''
        mkdir -p "$out/nix-support"
        echo ${
          lib.concatMapStringsSep " " (dependency: toString (lib.getDev dependency)) sdkInputs
        } > "$out/nix-support/propagated-build-inputs"
        python3 ${./build.py} ${producer} "$out" ${protobuf}/bin/protoc ${protobuf.dev}/include ${lib.escapeShellArg cppPackage.name} ${lib.escapeShellArg cppPackage.version} ${stdenv.cc}/bin/c++ ${stdenv.hostPlatform.extensions.sharedLibrary} ${lib.optionalString services "${lib.getBin grpc}/bin/grpc_cpp_plugin"}
      '';
in
assert lib.assertMsg valid
  "buf-purifier: cppPackage requires a library name, version and optional boolean grpc";
{
  inherit package;
  validated = true;
}
