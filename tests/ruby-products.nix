# SPDX-License-Identifier: MIT
{ pkgs }:
let
  arm = pkgs.stdenv.hostPlatform.isAarch64;
  platform = if arm then "aarch64-linux-gnu" else "x86_64-linux-gnu";
  runtime = pkgs.fetchurl {
    url = "https://rubygems.org/downloads/google-protobuf-4.36.2-${platform}.gem";
    hash =
      if arm then
        "sha256-wyeexuqln27WJ27aKjPP+0MGRxGDq3mjMuaYuFZPUWk="
      else
        "sha256-0lqCCHPkI/HSCa6MZypKKLAZ4kKd69CQHSZnCgtOFNs=";
  };
  args = {
    src = ../examples/ruby;
    schemaEntrypoints = [ "proof/v1/answer.proto" ];
  };
  built = pkgs.buf-purifier.buildBufProject (
    args
    // {
      rubyPackage = {
        name = "proof-buf-ruby";
        version = "1.0.0";
        sourceDirectory = "gen/ruby";
      };
      rubyRuntime = runtime;
      rubyDependencies = [
        (pkgs.fetchurl {
          url = "https://rubygems.org/downloads/rake-13.3.0.gem";
          hash = "sha256-lvUJLXhv9BLGL95295PMBUG9hNLrV5yqUpqooFmTRJM=";
        })
        (pkgs.fetchurl {
          url = "https://rubygems.org/downloads/bigdecimal-4.1.3.gem";
          hash = "sha256-Yevh5eVZvcPMbywO5/QnMh/IOPWWEcKUNW6wTW4hz2Y=";
        })
      ];
    }
  );
  repository = built.projections.rubygems;
in
assert
  (pkgs.buf-purifier.buildBufProject args).packages.project.drvPath == built.packages.project.drvPath;
pkgs.runCommand "buf-ruby-native-consumer"
  {
    nativeBuildInputs = [
      pkgs.ruby
      pkgs.python3
      pkgs.stdenv.cc
      pkgs.gnumake
      pkgs.protobuf
      pkgs.jq
    ];
  }
  ''
    export HOME="$TMPDIR/home" GEM_HOME="$TMPDIR/gems" GEM_PATH="$TMPDIR/gems"
    mkdir -p "$HOME" "$out"
    version=$(jq -er '.packages[]|select(.name == "proof-buf-ruby")|.version' ${repository.catalog})
    python ${./ruby/install.py} ${repository} "$version"
    sdk=${pkgs.protobuf}
    schemas=${built.packages.project}/schemas
    schema="$schemas/proof/v1/answer.proto"
    echo 'value { number: 43 } observed { seconds: 123 }' | protoc -I"$schemas" -I"$sdk/include" \
      --encode=proof.v1.Answer "$schema" > native.bin
    ruby -e 'gem "proof-buf-ruby", "= #{ARGV.shift}"; load ARGV.shift' "$version" ${./ruby/Consumer.rb} native.bin ruby.bin > "$out/receipt"
    protoc -I"$schemas" -I"$sdk/include" --decode=proof.v1.Answer "$schema" < ruby.bin > decoded
    grep -Fx '  number: 42' decoded
    grep -Fx '  seconds: 123' decoded
    cat decoded >> "$out/receipt"
    archive=$(jq -er '.packages[]|select(.name == "proof-buf-ruby")|.archive' ${repository.catalog})
    cmp "${repository}/$archive" "$GEM_HOME/cache/$(basename "$archive")"
    installed="$GEM_HOME/gems/proof-buf-ruby-$version/lib"
    diff -r ${built.packages.project}/gen/ruby "$installed"
    runtimeRoot=$(ruby -rgoogle/protobuf -e '
      spec = Gem.loaded_specs.fetch("google-protobuf")
      extension = $LOADED_FEATURES.find { |path| path.end_with?("protobuf_c.so") }
      abort "runtime extension has a foreign origin" unless extension&.start_with?(spec.full_gem_path + "/")
      puts spec.full_gem_path
    ')
    gem unpack ${runtime} --target upstream
    diff -r upstream/*/lib "$runtimeRoot/lib"
  ''
