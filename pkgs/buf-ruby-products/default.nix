# SPDX-License-Identifier: MIT
{
  lib,
  runCommand,
  ruby,
  protobuf,
  purifier,
}:
{
  producer,
  rubyPackage,
  rubyRuntime,
  rubyDependencies,
}:
let
  options = rubyPackage;
  valid =
    builtins.isAttrs options
    &&
      builtins.attrNames options == [
        "name"
        "sourceDirectory"
        "version"
      ]
    && builtins.isString options.name
    && builtins.match "[a-z0-9][a-z0-9_-]*" options.name != null
    && options.name != "google-protobuf"
    && builtins.isString options.version
    && builtins.match "[0-9]+[.][0-9]+[.][0-9]+" options.version != null
    && builtins.isString options.sourceDirectory
    && builtins.match "gen(/[A-Za-z0-9_-]+)+" options.sourceDirectory != null
    && lib.isDerivation rubyRuntime
    && builtins.isList rubyDependencies
    && builtins.all lib.isDerivation rubyDependencies;
  generated =
    runCommand "buf-generated-ruby-gem"
      {
        nativeBuildInputs = [ ruby ];
        spec = builtins.toJSON {
          inherit producer;
          package = options;
          protoc = "${protobuf}/bin/protoc";
          sdkSource = toString protobuf.src;
          runtime = toString rubyRuntime;
          dependencies = map toString rubyDependencies;
        };
        passAsFile = [ "spec" ];
      }
      ''
        export HOME="$TMPDIR/home" SOURCE_DATE_EPOCH=1
        mkdir -p "$HOME"
        ruby ${./package.rb} "$specPath" "$out"
      '';
  # The pinned Core's public Ruby helper imports archive paths during evaluation.
  # Give its repository tool the derivation identities directly for built gems.
  tools = builtins.dirOf purifier.rubygemsCodecCompatibility;
  projector = runCommand "buf-rubygems-projector-identity" {
    inherit ruby;
    tool = "${tools}/rubygems_repository.rb";
    codec = purifier.rubygemsCodecCompatibility;
    scheme = "${tools}/rubygems_version_scheme.rb";
    indexer = "${tools}/rubygems_index.rb";
  } "touch $out";
  archives = [
    {
      producer = generated;
      path = "${generated}/${options.name}-${options.version}.gem";
    }
  ]
  ++ map (input: {
    producer = input;
    path = toString input;
  }) ([ rubyRuntime ] ++ rubyDependencies);
  repository =
    runCommand "buf-rubygems-projection"
      {
        outputs = [
          "out"
          "metadata"
        ];
        nativeBuildInputs = [ ruby ];
        spec = builtins.toJSON {
          identity = (purifier.inputIdentity generated).hash;
          projectorIdentity = (purifier.inputIdentity projector).hash;
          roots = [ options.name ];
          archives = map (archive: archive.path) archives;
          archiveIdentities = builtins.listToAttrs (
            map (archive: {
              name = builtins.unsafeDiscardStringContext archive.path;
              value = (purifier.inputIdentity archive.producer).hash;
            }) archives
          );
        };
        passAsFile = [ "spec" ];
        passthru.catalog = "${repository.metadata}/catalog.json";
      }
      ''
        export HOME="$TMPDIR/home" SOURCE_DATE_EPOCH=1
        mkdir -p "$HOME"
        PURIFIER_RUBYGEMS_CODEC_PRELOADED=1 PURIFIER_RUBYGEMS_VERSION_SCHEME_PRELOADED=1 PURIFIER_RUBYGEMS_SEPARATE_INDEX=1 \
          ruby -r ${purifier.rubygemsCodecCompatibility} -r ${tools}/rubygems_version_scheme.rb \
          ${tools}/rubygems_repository.rb "$specPath" "$out" "$metadata/catalog.json"
        ruby ${tools}/rubygems_index.rb "$out" "$metadata/catalog.json"
      '';
in
assert
  valid
  || throw "buf-purifier: rubyPackage needs gem coordinates, a gen/ output, and a pinned Protobuf runtime and dependency archives";
generated // { projections.rubygems = repository; }
