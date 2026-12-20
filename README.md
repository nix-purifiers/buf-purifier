# buf-purifier

Locked, Nix-resolved Protobuf modules for Buf.

## Quickstart

```sh
nix shell 'github:nix-purifiers/buf-purifier'
buf-purifier lock
buf build
buf lint
buf generate
```

Buf's native resolver writes `buf.lock`. Nix supplies its digest-checked modules
through a private cache whose module sources are readonly. Your workspace remains
mutable, and source edits do not require relocking.

Commit `buf.lock` and `buf-purifier.lock.json`. After changing dependency selection:

```sh
buf-purifier lock --update
```

The wrapper warns and uses ordinary, impure Buf when there is no purifier lock.
Invalid or stale locks fail. Install the integration through your normal Nix
configuration if you want it available beyond the temporary shell.

## Development

```sh
buf format -w
buf-purifier exec -- your-editor
buf-purifier prefetch
```

Buf's language server uses the same locked modules. Dependency cache misses fail
before registry fetching; ordinary root commands retain their network access.
Private writable lock files and tool caches use `XDG_CACHE_HOME`.
The working tree's `.buf-purifier` retains the prepared SDK profile.

The initial integration supports v2 workspaces, public BSR modules with b5 digests, and
`protoc_builtin` generators supplied by the Nix Protobuf compiler. Remote and
external plugins need additional Nix tool providers. Generated output stays in
your normal working-tree directories.

`--input path` tracks extra selection files. Use `--project` and `--lock` for an
external companion; wrappers accept `BUF_PURIFIER_PROJECT` and
`BUF_PURIFIER_LOCK`. Prepared sessions retain their dependency and SDK closures
for garbage collection.

## Publication

```sh
buf-purifier bundle
buf-purifier publish --tag v0.1.0
```

The reproducible source archive contains native Buf configuration and schemas.
Ordinary Buf can consume it. Publication uploads the exact realized archive to
an existing GitHub release.

## Building with Nix

The overlay provides a named builder:

```nix
pkgs.buf-purifier.buildBufProject {
  src = ./.;
}
```

It exposes evaluation-known `packages`, `tests`, `release` and `fetches`. The
project output includes the native descriptor image and generated sources.

## Resource projections

`buildBufProject` exports the workspace and its imported schemas through native
`buf export` into `schemas/`. Both the result and `packages.project` expose
`projections.resources`, `projections.web`, and `projections.java-resources`.
Use `.directory` as a protoc import root, `.documentRoot` for static serving,
and `.classPath` for a Java resource JAR. Native import paths are preserved;
source/configuration files outside the schema export are excluded.

Pass `schemaEntrypoints = [ "proof/v1/proof.proto" ];` to record explicit
Protobuf entrypoints in the catalog. Buf resolves the locked schema dependencies;
the shared resource adapter itself does not infer an import closure. Built-in
Protobuf well-known types still come from the selected compiler/runtime SDK.
The check compiles the exported workspace plus imported protovalidate/Envoy
schemas with ordinary protoc and round-trips generated Python messages using
the same pinned SDK. Generated sources remain native outputs; no installable
language package or runtime-independent binding publication is claimed.

## Generated Python packages

Pass `pythonPackage = { name = "proof-schemas"; version = "1.0.0"; };`
to `buildBufProject` to generate Python bindings for the exported schema tree,
including imported non-well-known schemas. This creates a real wheel with
namespace packages and an exact dependency on the selected SDK's Protobuf
Python runtime. The `projections.python` repository contains the projected wheel
with its immutable Nix version plus the native runtime wheel. Compiler, schema
closure, wheel builder and runtime derivations all participate in its identity.

`packages.python-bindings` is the ordinary Nix Python package; use
`projections.python` with native pip, or its catalog for a downstream purifier.
For example, `python -m pip install --no-index --find-links /nix/store/...-python-projection proof-schemas`
installs the generated package and its supplied runtime without downloads.
The existing resource/Java schema views and native Buf outputs remain available.

Set `pythonPackage.grpc = true` to include gRPC client and server stubs in
the same wheel. The projection supplies the matching `grpcio` runtime and
its wheel dependencies for offline pip installation. The protobuf and gRPC
generators use the captured schema tree and the selected Nix SDK.

The check builds imported protovalidate/Envoy schemas, makes the wheel, and
installs it with ordinary pip despite an available competing Protobuf99 wheel.
It verifies the exact runtime version, installed module/extension origins and
pip's selected wheel URLs/digests, then round-trips a generated message. This
covers the selected pinned Python/compiler/runtime SDK; it does not promise
other Python ABIs, Java bindings, remote generator plugins or arbitrary schema
namespaces that overlap other installed packages.

## Generated Java packages

Configure a native Java generator in `buf.gen.yaml`:

```yaml
version: v2
plugins:
  - protoc_builtin: java
    out: gen/java
```

Then select that output in the named builder:

```nix
pkgs.buf-purifier.buildBufProject {
  src = ./.;
  javaPackage = {
    groupId = "org.example";
    artifactId = "schemas";
    version = "1.0.0";
    sourceDirectory = "gen/java";
  };
}
```

This compiles the Java files emitted by native Buf into a JAR and exports
`projections.maven` and `projections.ivy`. Both views contain the generated
package and its transitive Protobuf Java runtime. Read their immutable,
identity-qualified versions from `projections.maven.catalog`; the package and
the source-built SDK runtime each receive their own Nix identity.

`packages.java-bindings` exposes the compiled package and its projections.
`packages.java-runtime` exposes the compiler-matched SDK runtime and its own
projections. The runtime is built from the same pinned Protobuf source as the
native generator, including its well-known types, schema resources and license.
Its source version, actual compiler version and Java runtime constants must
agree. The pinned JDK compiles Java 17 class files; checks execute the pinned JVM.
No Maven dependency resolution is needed to build these artifacts.

`sourceDirectory` must stay under `gen/` and match a native
`protoc_builtin: java` output. Configure Buf to emit required schema
dependencies; well-known types come from the SDK runtime. Identical generated
SDK types are reused only after checking their source bytes; inconsistent SDK
types and runtime class collisions fail. An empty selection preserves existing
outputs, including the schema resource views and optional Python package.

Native generation, source hashes, class hashes, JAR bytes and SDK provenance are
retained under each producer's `proof/`. Checks resolve both Maven and Ivy with
ordinary offline Gradle, round-trip generated messages across two real schema
revisions, and verify every generated class plus actual runtime class origins.
They reject missing runtime/local classes, a genuinely compiled schema
replacement, an actual older Protobuf runtime, inconsistent compiler SDKs,
incorrect output ownership and SDK class collisions. Fresh native captures and
direct producer/runtime/binding/projection/consumer rebuilds cover replay and
reproducibility.

## Generated Java gRPC packages

Select a companion Java message package and the schema entrypoints that
declare the services.

```nix
javaGrpcPackage = {
  groupId = "org.example";
  artifactId = "grpc-stubs";
  version = "1.0.0";
  entrypoints = [ "proof/v1/record.proto" ];
};
javaGrpcRuntime = lockedGrpcMavenRepository;
```

The runtime repository contains the locked gRPC Maven closure and its
`purifier-runtime-modules.json` module inventory. Its `grpc-api`,
`grpc-protobuf`, and `grpc-stub` versions must match the selected generator.
The companion Java package supplies the compiler-matched Protobuf runtime.
Choose a transport in the downstream application.

`packages.java-grpc-bindings` contains the compiled service stubs.
Use `projections.java-grpc.maven` for Maven resolution or the
`projections.java-grpc.ivy` view with the Maven repository as a fallback
for third-party runtime artifacts.

## Generated Kotlin coroutine gRPC packages

Configure `javaPackage` and `javaGrpcPackage` as above, then add:

```nix
kotlinGrpcPackage = {
  groupId = "org.example";
  artifactId = "schemas-grpc-kotlin";
  version = "1.0.0";
};
```

Extend the locked `javaGrpcRuntime` repository and its module index with
`io.grpc:grpc-kotlin-stub:1.4.3`, the compiler-matched Kotlin stdlib, coroutines core JVM, and
their dependency metadata. The Kotlin plugin runs on the same captured
descriptor and service entrypoints as the Java plugin.

Use `packages.kotlin-grpc-bindings` for the compiled coroutine stubs and
`projections.kotlin-grpc.maven` or `projections.kotlin-grpc.ivy` for offline
dependency resolution. The repositories carry the companion Java messages
and gRPC stubs. Select a gRPC transport in the consuming application.

## Generated Kotlin DSL packages

Configure both `protoc_builtin: java` and `protoc_builtin: kotlin` in
`buf.gen.yaml`, with separate output directories under `gen/`. Select the
Java output with `javaPackage` and the Kotlin output with:

```nix
kotlinPackage = {
  groupId = "org.example";
  artifactId = "schemas-kotlin";
  version = "1.0.0";
  sourceDirectory = "gen/kotlin";
};
kotlinRuntime = {
  jar = lockedProtobufKotlinJar;
  pom = lockedProtobufKotlinPom;
};
```

The Kotlin DSL compiles against the Java bindings from the same Buf build
and the compiler-matched Protobuf runtime. Supply checksum-pinned
`protobuf-kotlin` JAR and POM artifacts. The projection uses the pinned
Kotlin toolchain and its standard library.

`packages.kotlin-bindings` exposes the Kotlin JAR and its provenance record.
The Maven and Ivy views include the Kotlin DSL, generated Java bindings and
runtime dependencies. Use the immutable coordinates in the repository’s
`catalog` for an offline build.

## Generated C# packages

Configure `buf.gen.yaml` to use `protoc_builtin: csharp` with output under
`gen/`, then select that directory in `buildBufProject`:

```nix
csharpPackage = {
  name = "Example.Schemas";
  version = "1.0.0";
  sourceDirectory = "gen/csharp";
};
csharpRuntime = lockedGoogleProtobufNupkg;
```

`csharpRuntime` is a checksum-pinned NuGet archive for the selected SDK’s
`Google.Protobuf` runtime. The builder checks its package identity against
the pinned compiler and SDK source, then packs the generated C# into a
.NET 10 library with an exact runtime dependency. The upstream archive is
copied byte for byte.

`packages.csharp-bindings` contains the feed and its catalog.
`projections.nuget.repository` is an offline source for `dotnet restore`,
containing the generated package and its runtime. Configure Buf to generate
all schema dependencies needed by the library. The runtime supplies standard
Protobuf well-known types.


For gRPC services, add `grpcEntrypoints` to `csharpPackage` and pass a
pinned `Grpc.Core.Api` archive as `csharpGrpcRuntime`. The native plugin
generates client and server stubs from the Buf descriptor image. The same
NuGet package includes the message types and stubs, with its runtime
archives in the projected feed. Applications choose their gRPC transport.

## Generated Ruby gems

Configure native `protoc_builtin: ruby` output under `gen/` in
`buf.gen.yaml`, then select it in `buildBufProject`:

```nix
rubyPackage = {
  name = "example-schemas";
  version = "1.0.0";
  sourceDirectory = "gen/ruby";
};
rubyRuntime = lockedGoogleProtobufGem;
rubyDependencies = [ lockedRakeGem lockedBigdecimalGem ];
```

Provide the checksum-pinned `google-protobuf` gem matching the selected
compiler and Ruby platform, and its locked runtime dependencies. The builder
packages the native generated files with their original require paths.
Generate the needed schema imports with Buf and use the SDK for standard
Protobuf well-known types.

`packages.ruby-bindings` contains the generated gem and its provenance.
`projections.rubygems` exposes an indexed repository. Use its `catalog` to
select the immutable gem coordinates and install from the projected
repository with ordinary RubyGems.

## Generated PHP packages

Configure native `protoc_builtin: php` output in `buf.gen.yaml` and
select that directory in `buildBufProject`:

```nix
phpPackage = {
  name = "example/schemas";
  version = "1.0.0";
  sourceDirectory = "gen/php";
};
```

The builder preserves the generated namespaces and packages the matching
pure PHP runtime from the pinned Protobuf source. Standard well-known
types come from that runtime. Configure Buf to generate any other imported
schemas needed by the library.

`packages.php-bindings` contains the archives and their provenance catalog.
`projections.composer.repository` supports both an artifact-directory
repository and a `file://` Composer repository. Use the immutable
coordinates in `projections.composer.catalog` to select the bindings.
The generated package requires the exact projected Protobuf PHP runtime.

## Generated Swift packages

Select the schema entrypoints and a pinned SwiftProtobuf source:

```nix
schemaEntrypoints = [ "proof/v1/answer.proto" ];
swiftPackage.name = "ProofSchemas";
swiftRuntime = {
  source = lockedSwiftProtobufSource;
  version = "1.39.0";
};
```

The builder compiles the upstream `protoc-gen-swift` plugin and generates the
selected schemas and their imports from Buf’s locked descriptor image.
SwiftProtobuf supplies its well-known types. Imported well-known schemas
must agree with the pinned native compiler SDK.

`packages.swift-bindings` exposes the generated package and provenance.
Use `projections.swiftpm.source` as a local SwiftPM package dependency with
no downloads. Its SwiftProtobuf dependency is the same pinned source used
to build the generator. `projections.swiftpm.sourceArchive` contains the
portable package with an exact upstream SwiftProtobuf version requirement.
The included native check targets x86_64 Linux. The pinned Nixpkgs marks
its Swift compiler broken on aarch64 Linux.

## Generated Dart packages

Select the schema entrypoints, a compiled `protoc-gen-dart` plugin, and
the matching published `protobuf` source.

```nix
schemaEntrypoints = [ "proof/v1/answer.proto" ];
dartPackage = { name = "proof_schemas"; version = "1.0.0"; };
dartPlugin = lockedProtocGenDart;
dartRuntime = { source = lockedProtobufSource; version = "6.1.0"; };
```

The builder runs the plugin on the original Buf descriptor image. Imported
well-known types supplied by the runtime stay in the runtime package.

Use `projections.pub.pathSources` with the Pub purifier and declare the
generated package as a path dependency in the consumer's `pubspec.yaml`.
The consumer locks the matching hosted Protobuf runtime in the ordinary Pub
lock. `projections.pub.sourceArchive` contains the source package and
`projections.pub.catalog` records the image, schema, and generated file hashes.

For native Dart gRPC, select a schema with a service and set
`dartPackage.grpc = true`. Supply the matching hosted runtime with
`dartGrpcRuntime = { source = lockedGrpcSource; version = "5.2.0"; }`.
The package includes generated client and server stubs and pins the
`grpc` dependency for offline Pub resolution.

## Generated JavaScript and TypeScript bindings

Select a module generated from the locked Buf image and supply the
Protobuf-ES SDK used by the build.

```nix
javascriptPackage = {
  name = "my-proto-bindings";
  version = "1.0.0";
  entrypoint = "my/api/v1/messages_pb";
};
javascriptSdk = {
  generator = "${protobufEsSdk}/bin/protoc-gen-es";
  runtimeArchive = protobufEsRuntimeTarball;
};
javascriptWebjar = {
  artifactId = "my-proto-bindings";
  version = "1.0.0";
};
```

The runtime archive must be the matching `@bufbuild/protobuf` npm
distribution. Buf runs the declared plugin on its native descriptor image
and keeps the generated ES modules and TypeScript declarations.
`packages.javascript-bindings.projections.npm` contains the generated
package and its runtime. The browser bundle exports the selected bindings
with `create`, `fromBinary`, and `toBinary` from the same runtime.

Use `projections.javascript.web.documentRoot` for static hosting and
`projections.javascript.java-resources.classPath` for Java resources.
An optional `javascriptWebjar` also exposes Maven and Ivy layouts. The
catalogs record the immutable versions selected by downstream consumers.

## Go module bindings

The optional Go projection runs the native Go plugin on explicitly selected
exported schemas. The schemas' `go_package` declarations determine imports;
the native plugin must place all selected files within the declared module.

```nix
goPackage = {
  modulePath = "example.org/proof";
  entrypoints = [ "purifier/proof/v1/common.proto" "purifier/proof/v1/answer.proto" ];
};
goProjector = goPurifier.packages.${system}.cli;
```

`goProjector` is a caller-supplied native Go purifier CLI. It exports actual
module ZIPs and metadata through its existing module projection command.
`goDependencies` accepts existing typed Go producer inputs for imported modules.
The matching Protobuf Go runtime comes from the same source as the selected
`protoc-gen-go` package. The package's Go minimum is read with the native Go
manifest editor. No SDK version table is added.

`projections.go` is a native file module proxy, including the runtime.
`packages.go-bindings` retains generated code, the native descriptor set and
`go-products.json`; it also carries `projections.go` for direct composition.
The module versions bind the native producer, SDK runtime, projector and supplied
repositories. Ordinary Buf output keeps its derivation identity. The additional
released Go purifier flake input supplies the conformance-test projector;
applications can provide their own matching CLI and Go SDK.

Set `goPackage.grpc = true` to generate Go gRPC client and server stubs for
the services in the selected schemas. Supply a complete Go proxy closure in
`goDependencies` with `google.golang.org/grpc`, its dependencies, and the
published `google.golang.org/protobuf` version that matches the selected Go
Protobuf generator. The finished proxy preserves those published module
archives. It also includes the generated bindings for ordinary Go consumers.

## C++ bindings

`buildBufProject` accepts `cppPackage = { name = "proof"; version = "0.1.0"; };`.
It exposes `packages.cpp-bindings` and `projections.cpp`, with generated headers,
a shared library, pkg-config metadata and a CMake package (`proof::proof`).
The side producer runs the selected SDK's native `protoc` on the exported schema
closure, separately from the generators declared in `buf.gen.yaml`. The ordinary
Buf producer retains its build identity. Captured schemas matching SDK schemas
must have identical bytes; SDK message implementations come from the matching
Protobuf library. Captured project and dependency messages compile into the new
library. The package propagates its Protobuf SDK to Nix consumers.

Use `buildInputs = [ built.packages.cpp-bindings ];` with pkg-config, or
`find_package(proof 0.1.0 EXACT CONFIG REQUIRED)` and link `proof::proof` with
CMake. This is a C++ API, with its selected compiler/runtime ABI. It supplies no
C marshaling wrapper. `cpp-products.json` and `compile_commands.json` retain the
native generation, schema hashes, SDK versions and compiler commands.

Set `cppPackage.grpc = true` to include C++ client and server stubs for
services in the captured schemas. The shared library, installed headers,
pkg-config file, and CMake target expose the bindings and the pinned
gRPC C++ runtime together.

## Generated Rust crates

`buildBufProject` accepts an explicit crate name and owned schema entrypoints:

```nix
rustPackage = {
  name = "proof_schemas";
  entrypoints = [ "purifier/proof/v1/common.proto" "purifier/proof/v1/answer.proto" ];
};
rustProjector = args:
  pkgs.callPackage (cargoPurifier + "/nix/lib/cargo-projections.nix")
    (args // { purifier = pkgs.buf-purifier.purifier; });
```

Here `cargoPurifier` is the caller’s pinned native Cargo purifier source; the
checks use its public `v0.1.7` source. The supplied projector receives the
native generated crate, SDK vendor tree, and Cargo lock. It exports ordinary
Cargo archives and a local registry through `projections.cargo` and
`packages.rust-bindings.projections.cargo`, ready for `buildCargoProject`
dependencies. The generated source crate is under `packages.rust-bindings/crate`.

Native Prost and crate plugins produce the Rust modules. Cargo metadata from
the generator SDK selects its matching Prost runtime versions; native Cargo
creates the manifest, resolves offline against the SDK’s vendored sources, and
packages the complete runtime closure. `rust-products.json` retains native
schema dependency rules, descriptor and source hashes, and generator commands.
The original Buf build keeps its derivation identity when the option is used.

## Credits

The purifier idea was inspired by nixcloud's
[cargo (libnix)](https://github.com/nixcloud/cargo).
