{
  description = "Locked, Nix-resolved Protobuf modules for Buf";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  inputs.purifier = {
    url = "github:nix-purifiers/purifier/v0.1.63";
    flake = false;
  };
  inputs.go-projector = {
    url = "github:nix-purifiers/go-purifier/v0.1.6";
    inputs.nixpkgs.follows = "nixpkgs";
  };
  inputs.cargo-projector = {
    url = "git+https://github.com/nix-purifiers/cargo-purifier?ref=refs/tags/v0.1.7";
    flake = false;
  };
  inputs.pub-projector = {
    url = "github:nix-purifiers/pub-purifier/v0.1.4";
    flake = false;
  };
  outputs =
    {
      self,
      nixpkgs,
      purifier,
      go-projector,
      cargo-projector,
      pub-projector,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAll = nixpkgs.lib.genAttrs systems;
      overlay = final: prev: {
        buf-purifier = import ./pkgs/default.nix {
          pkgs = final;
          nixpkgsSrc = nixpkgs;
          purifierSrc = purifier;
        };
      };
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ overlay ];
        };
    in
    {
      overlays.default = overlay;
      packages = forAll (system: {
        default = (pkgsFor system).buf-purifier.cli;
        cli = self.packages.${system}.default;
      });
      apps = forAll (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/buf-purifier";
          meta.description = "Lock native Buf modules";
        };
      });
      lib.buf-purifier = (nixpkgs.lib.extend (import ./lib-overlays/default)).buf-purifier;
      checks = forAll (
        system:
        let
          p = pkgsFor system;
          b = p.buf-purifier.buildBufProject {
            src = ./examples/minimal;
            schemaEntrypoints = [ "proof/v1/proof.proto" ];
            pythonPackage = {
              name = "proof-schemas";
              version = "1.0.0";
            };
            doCheck = true;
            checkCommand = ''test -s "$out/gen/proof/v1/proof.pb.cc"'';
          };
          java =
            src: version:
            p.buf-purifier.buildBufProject {
              inherit src;
              javaPackage = (import ./tests/java/package.nix) // {
                inherit version;
              };
            };
          java1 = java ./examples/java-projection "1.0.0";
          java2 = java ./examples/java-projection-v2 "1.0.1";
        in
        {
          inherit (b.packages) environment project;
          release = b.release;
          python-grpc-bindings = import ./tests/python-grpc-products.nix { pkgs = p; };
          python-bindings = import ./tests/python-bindings.nix {
            pkgs = p;
            projection = b.projections.python;
          };
          schema = import ./tests/schema-consumer.nix {
            pkgs = p;
            projection = b.projections.resources;
          };
          resources = import ./tests/resource-consumer.nix {
            pkgs = p;
            projection = b.projections.resources;
          };
          rust-bindings = import ./tests/rust-products.nix {
            pkgs = p;
            projector =
              args:
              p.callPackage (cargo-projector + "/nix/lib/cargo-projections.nix") (
                args // { purifier = p.buf-purifier.purifier; }
              );
          };
          go-external = import ./tests/go-external.nix {
            pkgs = p;
            projector = go-projector.packages.${system}.cli;
          };
          go-bindings = import ./tests/go-products.nix {
            pkgs = p;
            projector = go-projector.packages.${system}.cli;
          };

          go-grpc-bindings = import ./tests/go-grpc-products.nix {
            pkgs = p;
            projector = go-projector.packages.${system}.cli;
          };
          cpp-bindings = import ./tests/cpp-products.nix { pkgs = p; };
          cpp-grpc-bindings = import ./tests/cpp-grpc-products.nix { pkgs = p; };
          javascript-bindings = import ./tests/javascript-products.nix { pkgs = p; };
          kotlin-bindings = import ./tests/kotlin-products.nix { pkgs = p; };
          csharp-bindings = import ./tests/csharp-products.nix { pkgs = p; };
          csharp-grpc-bindings = import ./tests/csharp-grpc-products.nix { pkgs = p; };
          dart-bindings = import ./tests/dart-products.nix {
            pkgs = p;
            pubProjector = pub-projector;
          };
          dart-grpc-bindings = import ./tests/dart-grpc-products.nix {
            pkgs = p;
            pubProjector = pub-projector;
          };
          ruby-bindings = import ./tests/ruby-products.nix { pkgs = p; };
          php-bindings = import ./tests/php-products.nix { pkgs = p; };
          cli = self.packages.${system}.default;
          java-project = java1.packages.project;
          java-project-v2 = java2.packages.project;
          java-runtime = java1.packages.java-runtime;
          java-generated = java1.packages.java-bindings;
          java-generated-v2 = java2.packages.java-bindings;
          java-bindings = import ./tests/java-projections.nix { pkgs = p; };
          java-grpc-bindings = import ./tests/java-grpc-products.nix { pkgs = p; };
          kotlin-grpc-bindings = import ./tests/kotlin-grpc-products.nix { pkgs = p; };
        }
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          swift-bindings = import ./tests/swift-products.nix { pkgs = p; };
        }
      );
      formatter = forAll (system: (pkgsFor system).nixfmt-tree);
    };
}
