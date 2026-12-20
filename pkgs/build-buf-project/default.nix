{
  lib,
  runCommand,
  writeText,
  python,
  purifier,
  nativeFetch,
  fetchgit,
  sdkVersion,
  tool,
  protobuf,
  grpc,
  python3Packages,
  gnutar,
  gzip,
  callPackage,
}@scope:
{
  src,
  lockFile ? src + "/buf-purifier.lock.json",
  fetchers ? { },
  schemaEntrypoints ? [ ],
  pythonPackage ? null,
  javaPackage ? null,
  javaGrpcPackage ? null,
  javaGrpcRuntime ? null,
  kotlinPackage ? null,
  kotlinRuntime ? null,
  kotlinGrpcPackage ? null,
  rubyPackage ? null,
  rubyRuntime ? null,
  rubyDependencies ? [ ],
  goPackage ? null,
  goProjector ? null,
  goDependencies ? [ ],

  cppPackage ? null,
  rustPackage ? null,
  rustProjector ? null,
  javascriptPackage ? null,
  javascriptSdk ? null,
  javascriptWebjar ? null,
  csharpPackage ? null,
  csharpRuntime ? null,
  csharpGrpcRuntime ? null,
  phpPackage ? null,
  swiftPackage ? null,
  swiftRuntime ? null,
  dartPackage ? null,
  dartPlugin ? null,
  dartRuntime ? null,
  dartGrpcRuntime ? null,
  nativeBuildInputs ? [ ],
  doCheck ? false,
  checkCommand ? "",
}:
let
  lock = purifier.checkLock (
    import ../../lib-overlays/default/read-lock.nix { inherit lib; } { inherit src lockFile; }
  );
  prepared = import ./environment.nix scope { inherit lock src fetchers; };
  source = lib.cleanSourceWith {
    inherit src;
    filter =
      path: type:
      !(builtins.elem (baseNameOf path) [
        ".git"
        ".buf-purifier"
        "gen"
        "result"
        "__pycache__"
      ]);
  };
  builtProject =
    runCommand "buf-project"
      {
        nativeBuildInputs = [
          tool
          protobuf
        ]
        ++ nativeBuildInputs;
      }
      ''
        cp -pr ${source} source
        chmod -R u+w source
        cd source
        export BUF_PURIFIER_FROZEN=1 BUF_CACHE_DIR="$TMPDIR/cache"
        mkdir -p "$BUF_CACHE_DIR/v3/modules"
        ${lib.concatMapStrings (e: ''
          mkdir -p "$BUF_CACHE_DIR/v3/modules/$(dirname ${lib.escapeShellArg e.path})"
          ln -s ${prepared.tree}/${e.path} "$BUF_CACHE_DIR/v3/modules/${e.path}"
        '') lock.entries}
        test -e ${prepared.output}/manifest.json
        mkdir -p "$out"
        ${lib.optionalString (javaPackage != null) ''
          test "$(command -v protoc)" = ${protobuf}/bin/protoc
          test "$(command -v buf)" = ${tool}/bin/buf
          protoc --version > "$out/native-protoc-version.txt"
          buf --version > "$out/native-buf-version.txt"
        ''}
        buf build --output "$out/image.binpb"
        buf export . --all --output "$out/schemas"
        buf lint
        if [ -f buf.gen.yaml ]; then
          buf generate --output "$out"
        fi
        ${lib.optionalString doCheck checkCommand}
        mkdir -p "$out/source"
        cp -pr ${source}/. "$out/source/"
      '';
  resourceProjections = purifier.resourceProjections {
    producer = builtProject;
    roots."." = "schemas";
    schema =
      if schemaEntrypoints == [ ] then
        null
      else
        {
          format = "protobuf";
          entrypoints = schemaEntrypoints;
        };
    inherit runCommand;
    python3 = python;
  };
  pythonGrpc = pythonPackage.grpc or false;
  pythonRuntime = [ python3Packages.protobuf ] ++ lib.optional pythonGrpc python3Packages.grpcio;
  pythonRuntimeRepository =
    if !pythonGrpc then
      python3Packages.protobuf.dist
    else
      runCommand "buf-python-grpc-runtime-wheels" { } ''
        mkdir -p "$out"
        ${lib.concatMapStrings (package: ''
          for wheel in ${package.dist}/*.whl; do
            name=$(basename "$wheel")
            if [[ -e "$out/$name" ]]; then
              cmp "$wheel" "$out/$name"
            else
              ln -s "$wheel" "$out/$name"
            fi
          done
        '') (lib.unique (pythonRuntime ++ python3Packages.grpcio.dependencies))}
      '';
  generatedPython = runCommand "buf-generated-python-sources" { nativeBuildInputs = [ protobuf ]; } ''
    mkdir -p "$out"
    cd ${resourceProjections.resources.directory}
    find . -name '*.proto' -print0 | sort -z | xargs -0 protoc -I . --python_out="$out" \
      ${lib.optionalString pythonGrpc "--plugin=protoc-gen-grpc_python=${lib.getBin grpc}/bin/grpc_python_plugin --grpc_python_out=\"$out\""}
    cat > "$out/pyproject.toml" <<'TOML'
    [build-system]
    requires = ["setuptools"]
    build-backend = "setuptools.build_meta"
    [project]
    name = ${builtins.toJSON pythonPackage.name}
    version = ${builtins.toJSON pythonPackage.version}
    dependencies = ${
      builtins.toJSON (map (package: "${package.pname}==${package.version}") pythonRuntime)
    }
    [tool.setuptools.packages.find]
    where = ["."]
    namespaces = true
    TOML
  '';
  pythonBindings = python3Packages.buildPythonPackage {
    pname = pythonPackage.name;
    version = pythonPackage.version;
    src = generatedPython;
    pyproject = true;
    build-system = [ python3Packages.setuptools ];
    dependencies = pythonRuntime;
    doCheck = false;
  };
  projections =
    resourceProjections
    // lib.optionalAttrs (pythonPackage != null) (
      purifier.pythonProjections {
        producer = pythonBindings;
        repository = pythonBindings.dist;
        runtimeRepository = pythonRuntimeRepository;
        inherit runCommand;
        python3 = python;
      }
    )
    // lib.optionalAttrs (javaPackage != null) java.projections
    // lib.optionalAttrs (javaGrpcPackage != null) { java-grpc = javaGrpc.projections; }
    // lib.optionalAttrs (kotlinPackage != null) kotlin.projections
    // lib.optionalAttrs (kotlinGrpcPackage != null) { kotlin-grpc = kotlinGrpc.projections; }
    // lib.optionalAttrs (rubyPackage != null) ruby.projections
    // lib.optionalAttrs (goPackage != null) { go = golang.repository; }
    // lib.optionalAttrs (cppPackage != null) { cpp = cpp.package; }
    // lib.optionalAttrs (rustPackage != null) { cargo = rust.repository; }
    // lib.optionalAttrs (javascriptPackage != null) { javascript = javascript.projections; }
    // lib.optionalAttrs (csharpPackage != null) { nuget = csharp.package.projections.nuget; }
    // lib.optionalAttrs (phpPackage != null) php.projections
    // lib.optionalAttrs (swiftPackage != null) swift.projections
    // lib.optionalAttrs (dartPackage != null) dart.projections;
  golang = callPackage ../buf-go-products { } {
    producer = builtProject;
    inherit goPackage goProjector goDependencies;
  };
  rust = callPackage ../buf-rust-products { } {
    producer = builtProject;
    inherit rustPackage rustProjector;
  };
  cpp = callPackage ../buf-cpp-products { } {
    producer = builtProject;
    inherit cppPackage;
  };
  javascript = callPackage ../buf-javascript-products { } {
    producer = builtProject;
    inherit javascriptPackage javascriptSdk javascriptWebjar;
  };
  java = callPackage ./java-projections.nix { } {
    producer = builtProject;
    inherit javaPackage;
  };
  javaGrpc = callPackage ./java-grpc-projections.nix { } {
    producer = builtProject;
    inherit
      java
      javaPackage
      javaGrpcPackage
      javaGrpcRuntime
      ;
  };
  kotlin = callPackage ../buf-kotlin-products { } {
    producer = builtProject;
    inherit java kotlinPackage kotlinRuntime;
  };
  kotlinGrpc = callPackage ./kotlin-grpc-projections.nix { } {
    producer = builtProject;
    inherit
      javaPackage
      javaGrpc
      javaGrpcPackage
      javaGrpcRuntime
      kotlinGrpcPackage
      ;
  };
  csharp = callPackage ../buf-csharp-products { } {
    producer = builtProject;
    inherit csharpPackage csharpRuntime csharpGrpcRuntime;
  };
  ruby = callPackage ../buf-ruby-products { } {
    producer = builtProject;
    inherit rubyPackage rubyRuntime rubyDependencies;
  };
  php = callPackage ../buf-php-products { } {
    producer = builtProject;
    inherit phpPackage;
  };
  swift = callPackage ../buf-swift-products { } {
    producer = builtProject;
    inherit schemaEntrypoints swiftPackage swiftRuntime;
  };
  dart = callPackage ../buf-dart-products { } {
    producer = builtProject;
    inherit
      schemaEntrypoints
      dartPackage
      dartPlugin
      dartRuntime
      dartGrpcRuntime
      ;
  };
  project = builtProject // {
    inherit projections;
  };
  release =
    runCommand "buf-native-release"
      {
        nativeBuildInputs = [
          gnutar
          gzip
        ];
      }
      ''
        mkdir -p "$out" source/project
        cp -pr ${source}/. source/project/
        chmod -R u+rwX source
        tar --sort=name --mtime=@1 --owner=0 --group=0 --numeric-owner -czf "$out/buf-source.tar.gz" -C source project
      '';
in
assert javaPackage == null || java.validated;
assert
  javaGrpcPackage == null
  || (javaPackage != null && javaGrpc.validated)
  || throw "buf-purifier: Java gRPC stubs require companion javaPackage messages";
assert
  kotlinPackage == null
  || (javaPackage != null && kotlin.validated)
  || throw "buf-purifier: Kotlin bindings require matching javaPackage bindings";
assert
  kotlinGrpcPackage == null
  || (javaGrpcPackage != null && kotlinGrpc.validated)
  || throw "buf-purifier: Kotlin gRPC stubs require companion javaGrpcPackage stubs";
assert goPackage == null || golang.validated;

assert cppPackage == null || cpp.validated;
assert rustPackage == null || rust.validated;
assert javascriptPackage == null || javascript.validated;
assert csharpPackage == null || csharp.validated;
assert
  pythonPackage == null
  || (
    builtins.isAttrs pythonPackage
    && builtins.all (
      key:
      builtins.elem key [
        "grpc"
        "name"
        "version"
      ]
    ) (builtins.attrNames pythonPackage)
    && pythonPackage ? name
    && pythonPackage ? version
    && builtins.isBool pythonGrpc
    && (!pythonGrpc || grpc.version == python3Packages.grpcio.version)
    && builtins.isString pythonPackage.name
    && pythonPackage.name != ""
    && builtins.isString pythonPackage.version
    && pythonPackage.version != ""
  )
  || throw "buf-purifier: pythonPackage requires an explicit distribution name and version";
{
  packages = {
    default = project;
    inherit project;
    environment = prepared.output;
  }
  // lib.optionalAttrs (pythonPackage != null) {
    python-bindings = pythonBindings // {
      projections.python = projections.python;
    };
  }
  // lib.optionalAttrs (javaPackage != null) {
    java-bindings = java.bindings // {
      projections = java.projections;
    };
    java-runtime = java.runtimePackage;
  }
  // lib.optionalAttrs (kotlinPackage != null) {
    kotlin-bindings = kotlin.bindings // {
      inherit (kotlin) projections;
    };
  }
  // lib.optionalAttrs (javaGrpcPackage != null) { java-grpc-bindings = javaGrpc; }
  // lib.optionalAttrs (kotlinGrpcPackage != null) { kotlin-grpc-bindings = kotlinGrpc; }
  // lib.optionalAttrs (goPackage != null) {
    go-bindings = golang.generated // {
      projections.go = golang.repository;
    };
    go-runtime = golang.runtime // {
      projections.go = golang.runtime;
    };
  }
  // lib.optionalAttrs (cppPackage != null) { cpp-bindings = cpp.package; }
  // lib.optionalAttrs (rubyPackage != null) { ruby-bindings = ruby; }
  // lib.optionalAttrs (rustPackage != null) {
    rust-bindings = rust.generated // {
      projections.cargo = rust.repository;
    };
  }
  // lib.optionalAttrs (javascriptPackage != null) {
    javascript-bindings = javascript.package // {
      inherit (javascript) projections;
    };
  }
  // lib.optionalAttrs (csharpPackage != null) { csharp-bindings = csharp.package; }
  // lib.optionalAttrs (phpPackage != null) { php-bindings = php; }
  // lib.optionalAttrs (swiftPackage != null) { swift-bindings = swift; }
  // lib.optionalAttrs (dartPackage != null) { dart-bindings = dart; };
  tests = project;
  inherit release projections;
  fetches = lock.entries;
}
