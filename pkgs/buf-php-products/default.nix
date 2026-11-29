# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  python,
  php,
  protobuf,
  purifier,
}:
{ producer, phpPackage }:
let
  composer = php.packages.composer;
  toolchain = runCommand "buf-php-runtime-identity" {
    inherit composer python;
    sdk = protobuf.src;
    packer = ./build.py;
  } "touch $out";
  inputs = runCommand "buf-php-package-identity" {
    inherit producer toolchain;
    coordinates = builtins.toJSON options;
  } "touch $out";
  options = phpPackage;
  valid =
    builtins.isAttrs options
    &&
      builtins.attrNames options == [
        "name"
        "sourceDirectory"
        "version"
      ]
    && builtins.isString options.name
    && builtins.match "[a-z0-9][a-z0-9_.-]*/[a-z0-9][a-z0-9_.-]*" options.name != null
    && options.name != "google/protobuf"
    && builtins.isString options.version
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" options.version != null
    && builtins.isString options.sourceDirectory
    && builtins.match "gen(/[A-Za-z0-9_-]+)+" options.sourceDirectory != null;
  product =
    runCommand "buf-generated-php-packages"
      {
        nativeBuildInputs = [
          python
          composer
        ];
        spec = builtins.toJSON {
          inherit producer;
          package = options;
          sdkSource = toString protobuf.src;
          protoc = "${protobuf}/bin/protoc";
          composer = "${composer}/bin/composer";
          runtimeIdentity = (purifier.inputIdentity toolchain).hash;
          packageIdentity = (purifier.inputIdentity inputs).hash;
        };
        passAsFile = [ "spec" ];
      }
      ''
        export HOME="$TMPDIR/home" COMPOSER_HOME="$TMPDIR/composer-home"
        export COMPOSER_CACHE_DIR="$TMPDIR/composer-cache" COMPOSER_DISABLE_NETWORK=1
        mkdir -p "$HOME" "$COMPOSER_HOME" "$COMPOSER_CACHE_DIR"
        python ${./build.py} "$specPath" "$out"
      '';
in
assert
  valid
  || throw "buf-purifier: phpPackage requires explicit Composer coordinates and a native output directory under gen/";
product
// {
  projections.composer = {
    producer = product;
    outPath = "${product}/repository";
    repository = "${product}/repository";
    catalog = "${product}/catalog.json";
  };
}
