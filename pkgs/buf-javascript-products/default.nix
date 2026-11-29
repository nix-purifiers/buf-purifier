# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  writeText,
  python,
  nodejs,
  nix,
  esbuild,
  tool,
  purifier,
}:
{
  producer,
  javascriptPackage,
  javascriptSdk,
  javascriptWebjar,
}:
let
  options = javascriptPackage;
  valid =
    builtins.isAttrs options
    &&
      builtins.attrNames options == [
        "entrypoint"
        "name"
        "version"
      ]
    && builtins.isString options.entrypoint
    && builtins.match "[A-Za-z0-9_./-]+_pb" options.entrypoint != null
    && lib.all (
      p:
      !builtins.elem p [
        ""
        "."
        ".."
      ]
    ) (lib.splitString "/" options.entrypoint)
    && builtins.isString options.name
    && options.name != "@bufbuild/protobuf"
    && builtins.match "(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*" options.name != null
    && builtins.isString options.version
    && builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+(-[A-Za-z0-9.-]+)?" options.version != null
    && builtins.isAttrs javascriptSdk
    &&
      builtins.attrNames javascriptSdk == [
        "generator"
        "runtimeArchive"
      ];
  spec = writeText "buf-javascript-products.json" (
    builtins.toJSON {
      inherit options;
      inherit (javascriptSdk) generator runtimeArchive;
      compiler = "${tool}/bin/buf";
      image = "${producer}/image.binpb";
      capture = purifier.npmCaptureTool;
      bundler = "${esbuild}/bin/esbuild";
    }
  );
  package =
    runCommand "buf-javascript-bindings"
      {
        nativeBuildInputs = [
          python
          nodejs
        ];
      }
      ''
          export HOME="$TMPDIR/home" npm_config_cache="$TMPDIR/npm-cache"
          export BUF_PURIFIER_FROZEN=1 BUF_CACHE_DIR="$TMPDIR/buf-cache"
          export NPM_PURIFIER_NPM_MODULES=${nodejs}/lib/node_modules/npm/node_modules
          export NPM_PURIFIER_TARGET_NODE=${nodejs}/bin/node
        export NPM_PROJECTION_NIX=${nix}/bin/nix
          mkdir -p "$HOME"
          python ${./generate.py} ${spec} "$out"
      '';
  projections =
    purifier.npmProjections {
      producer = package;
      graph = "${package}/native-capture/graph.json";
      archives = "${package}/native-capture/archives";
      inherit runCommand;
      python3 = python;
    }
    // purifier.resourceProjections {
      producer = package;
      roots."." = "browser";
      inherit runCommand;
      python3 = python;
    }
    // lib.optionalAttrs (javascriptWebjar != null) (
      purifier.webjarProjections (
        javascriptWebjar
        // {
          producer = package;
          assets = "${package}/browser";
          inherit runCommand;
          python3 = python;
        }
      )
    );
in
{
  validated =
    valid
    || throw "buf-purifier: javascriptPackage requires name, version, generated entrypoint and an explicit JavaScript SDK";
  inherit package projections;
}
