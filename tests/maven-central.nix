# SPDX-License-Identifier: MIT
fetchurl: path: hash:
fetchurl {
  urls = [
    "https://repo.maven.apache.org/maven2/${path}"
    "https://maven-central.storage-download.googleapis.com/maven2/${path}"
  ];
  sha256 = hash;
}
