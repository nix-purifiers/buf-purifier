# SPDX-License-Identifier: MIT
{ pkgs }:
let
  make =
    pythonPackage:
    pkgs.buf-purifier.buildBufProject {
      src = ../examples/go-grpc;
      inherit pythonPackage;
    };
  options = {
    name = "proof-grpc-schemas";
    version = "1.0.0";
  };
  plain = make options;
  built = make (options // { grpc = true; });
  projection = built.projections.python;
  python = pkgs.python3.withPackages (packages: [ packages.pip ]);
in
assert plain.packages.project.drvPath == built.packages.project.drvPath;
pkgs.runCommand "buf-python-grpc-native-consumer"
  {
    nativeBuildInputs = [
      python
      pkgs.jq
    ];
  }
  ''
    export HOME="$TMPDIR/home" PIP_DISABLE_PIP_VERSION_CHECK=1
    mkdir -p "$HOME" "$out"
    version=$(jq -er '.modules[] | select(.name == "proof-grpc-schemas").version' ${projection.catalog})
    python -m pip --isolated install --no-index --find-links ${projection} \
      --target installed --report report.json "proof-grpc-schemas==$version"
    PYTHONPATH="$PWD/installed" python -S ${./python-grpc-consumer.py} installed report.json ${projection} "$out"
  ''
