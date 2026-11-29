# SPDX-License-Identifier: MIT
{ pkgs }:
let
  built = pkgs.buf-purifier.buildBufProject {
    src = ../examples/kotlin;
    schemaEntrypoints = [ "proof/v1/answer.proto" ];
    javaPackage = {
      groupId = "org.example";
      artifactId = "proof-java";
      version = "1.0.0";
      sourceDirectory = "gen/java";
    };
    kotlinPackage = {
      groupId = "org.example";
      artifactId = "proof-kotlin";
      version = "1.0.0";
      sourceDirectory = "gen/kotlin";
    };
    kotlinRuntime = {
      jar = pkgs.fetchurl {
        url = "https://repo.maven.apache.org/maven2/com/google/protobuf/protobuf-kotlin/4.36.2/protobuf-kotlin-4.36.2.jar";
        hash = "sha256-Pnfk/vcrmWgmeTU/QIVPBT5rQucHdu1DtU/MTFZNjZs=";
      };
      pom = pkgs.fetchurl {
        url = "https://repo.maven.apache.org/maven2/com/google/protobuf/protobuf-kotlin/4.36.2/protobuf-kotlin-4.36.2.pom";
        hash = "sha256-5fieEeRnr4xBjK72cmsLYBTHI2VuH4IP1sEzF2MMlG0=";
      };
    };
  };
  bindings = built.packages.kotlin-bindings;
in
pkgs.runCommand "buf-kotlin-native-consumers"
  {
    nativeBuildInputs = [
      pkgs.protobuf
      pkgs.gradle
      pkgs.jdk25
      pkgs.kotlin
      pkgs.jq
    ];
  }
  ''
    export HOME="$TMPDIR/home" GRADLE_USER_HOME="$TMPDIR/gradle"
    mkdir -p "$HOME" "$out"
    cp -r ${./kotlin} consumer
    chmod -R u+w consumer
    cd consumer
    cpout=$(jq -er '.modules[]|select(.name == "proof-kotlin")|[.group,.name,.version]|join(":")' ${built.projections.maven.catalog})
    schemas=${built.packages.project}/schemas
    schema="$schemas/proof/v1/answer.proto"
    echo 'value { number: 43 } observed { seconds: 123 }' | protoc -I"$schemas" -I${pkgs.protobuf}/include \
      --encode=proof.v1.Answer "$schema" > native.bin
    for mode in maven ivy; do
      if test "$mode" = maven; then repository=${built.projections.maven}; else repository=${built.projections.ivy}; fi
      gradle --offline --no-daemon --console=plain -Pprojection="$mode" -Prepository="$repository" -Pcoordinate="$cpout" resolve
      test "$(wc -l < jars)" -eq 6
    cmp "$(grep '/proof-kotlin[^/]*\.jar$' jars)" ${bindings}/bindings.jar
    cmp "$(grep '/proof-java[^/]*\.jar$' jars)" ${built.packages.java-bindings}/bindings.jar
    cmp "$(grep '/protobuf-java[^/]*\.jar$' jars)" ${built.packages.java-runtime}/protobuf-java.jar
    cmp "$(grep '/kotlin-stdlib[^/]*\.jar$' jars)" ${pkgs.kotlin}/lib/kotlin-stdlib.jar
      kotlinc -no-stdlib -no-reflect -jvm-target 17 -cp "$(paste -sd: jars)" -d "$mode" Consumer.kt
      java -cp "$mode:$(paste -sd: jars)" ConsumerKt native.bin "$mode.bin" > "$out/$mode"
      protoc -I"$schemas" -I${pkgs.protobuf}/include --decode=proof.v1.Answer "$schema" < "$mode.bin" > decoded
      grep -Fx '  number: 42' decoded
      grep -Fx '  seconds: 123' decoded
      grep -Fx 'labels: "kotlin-dsl"' decoded
      cat decoded >> "$out/$mode"
    done
  ''
