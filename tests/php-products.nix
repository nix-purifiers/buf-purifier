# SPDX-License-Identifier: MIT
{ pkgs }:
let
  args = {
    src = ../examples/php;
    schemaEntrypoints = [ "proof/v1/answer.proto" ];
  };
  built = pkgs.buf-purifier.buildBufProject (
    args
    // {
      phpPackage = {
        name = "proof/buf-php";
        version = "1.0.0";
        sourceDirectory = "gen/php";
      };
    }
  );
  repository = built.projections.composer.repository;
  selected = pkgs.buf-purifier.purifier.projectInputs {
    dependencies = [ built.packages.php-bindings ];
    formats = [ "composer" ];
  };
in
assert
  (pkgs.buf-purifier.buildBufProject args).packages.project.drvPath == built.packages.project.drvPath;
assert toString (builtins.head selected).repository == repository;
pkgs.runCommand "buf-php-native-consumers"
  {
    nativeBuildInputs = [
      pkgs.php.packages.composer
      pkgs.php
      pkgs.protobuf
      pkgs.jq
    ];
  }
  ''
    export HOME="$TMPDIR/home" COMPOSER_HOME="$TMPDIR/composer-home" COMPOSER_DISABLE_NETWORK=1
    export COMPOSER_ROOT_VERSION=1.0.0
    mkdir -p "$HOME" "$out" "$COMPOSER_HOME"
    catalog=${built.projections.composer.catalog}
    version=$(jq -er '.roots[] | select(.name == "proof/buf-php") | .version' "$catalog")
    sdk=${pkgs.protobuf}
    schemas=${built.packages.project}/schemas
    schema="$schemas/proof/v1/answer.proto"
    echo 'value { number: 43 } observed { seconds: 123 }' | protoc -I"$schemas" -I"$sdk/include" \
      --encode=proof.v1.Answer "$schema" > native.bin
    for mode in artifact composer; do
      repo=${repository}
      if test "$mode" = composer; then repo="file://$repo"; fi
      export COMPOSER_CACHE_DIR="$TMPDIR/cache-$mode"
      mkdir "$mode"
      jq -n --arg type "$mode" --arg url "$repo" --arg version "$version" '{
        name:"proof/consumer",
        require:{"proof/buf-php":$version},
        repositories:[{"packagist.org":false},{type:$type,url:$url}]
      }' > "$mode/composer.json"
      cp ${./php/Consumer.php} "$mode/Consumer.php"
      (cd "$mode" && composer install --no-interaction --no-plugins --no-scripts)
      php "$mode/Consumer.php" native.bin "$mode.bin" > "$out/$mode"
      diff -r ${built.packages.project}/gen/php "$mode/vendor/proof/buf-php/src"
      diff -r ${pkgs.protobuf.src}/php/src "$mode/vendor/google/protobuf/src"
      jq -r '.packages[] | [.name,.archive,.checksum] | @tsv' "$catalog" |
        while read -r name archive checksum; do
          test "$(sha256sum "${repository}/$archive" | cut -d ' ' -f 1)" = "$checksum"
          diff -r "$(dirname "$catalog")/sources/''${archive%.zip}" "$mode/vendor/$name"
        done
      protoc -I"$schemas" -I"$sdk/include" --decode=proof.v1.Answer "$schema" < "$mode.bin" > decoded
      grep -Fx '  number: 42' decoded
      grep -Fx '  seconds: 123' decoded
      cat decoded >> "$out/$mode"
    done
  ''
