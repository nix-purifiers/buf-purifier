# SPDX-License-Identifier: MIT
{ pkgs }:
let
  build =
    cppPackage:
    pkgs.buf-purifier.buildBufProject {
      src = ../examples/go-grpc;
      inherit cppPackage;
    };
  args = {
    name = "grpcproof";
    version = "1.0.0";
  };
  messages = build args;
  services = build (args // { grpc = true; });
  projection = services.projections.cpp;
in
assert messages.packages.project.drvPath == services.packages.project.drvPath;
pkgs.runCommand "buf-cpp-grpc-native-consumers"
  {
    nativeBuildInputs = [
      pkgs.cmake
      pkgs.pkg-config
      pkgs.stdenv.cc
      pkgs.jq
    ];
    buildInputs = [ projection ];
  }
  ''
    mkdir -p "$out" src
    cp ${./cpp-grpc/consumer.cc} src/consumer.cc
    jq -e --arg version '${pkgs.grpc.version}' '.grpc.runtimeVersion == $version' ${projection}/cpp-products.json
    c++ $(pkg-config --cflags grpcproof) src/consumer.cc -o pkg-consumer $(pkg-config --libs grpcproof) -Wl,-rpath,${projection}/lib
    ./pkg-consumer > "$out/pkg-config"
    cat > src/CMakeLists.txt <<'CMAKE'
    cmake_minimum_required(VERSION 3.20)
    project(grpc_consumer LANGUAGES CXX)
    find_package(grpcproof 1.0.0 EXACT CONFIG REQUIRED)
    add_executable(consumer consumer.cc)
    target_link_libraries(consumer PRIVATE grpcproof::grpcproof)
    CMAKE
    cmake -S src -B build -DCMAKE_PREFIX_PATH=${projection}
    cmake --build build --parallel "$NIX_BUILD_CORES"
    ./build/consumer > "$out/cmake"
    grep -Fx 42 "$out/pkg-config"
    cmp "$out/pkg-config" "$out/cmake"
  ''
