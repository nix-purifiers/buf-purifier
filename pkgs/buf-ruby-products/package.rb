# SPDX-License-Identifier: MIT
require "digest"
require "fileutils"
require "json"
require "rubygems/package"
require "yaml"

spec = JSON.parse(File.read(ARGV.fetch(0)))
out = ARGV.fetch(1)
options = spec.fetch("package")
producer = spec.fetch("producer")
selected = File.expand_path(options.fetch("sourceDirectory"), "/")
plugins = YAML.safe_load_file(File.join(producer, "source", "buf.gen.yaml")).fetch("plugins")
contributors = plugins.select do |plugin|
  destination = File.expand_path(plugin.fetch("out"), "/")
  destination == selected || destination.start_with?(selected + "/") ||
    selected.start_with?(destination.delete_suffix("/") + "/")
end
unless contributors.size == 1 && contributors.first["protoc_builtin"] == "ruby" &&
    File.expand_path(contributors.first.fetch("out"), "/") == selected && !contributors.first["include_wkt"]
  abort "sourceDirectory must be exclusive to native protoc_builtin: ruby output with SDK well-known types"
end
root = File.realpath(File.join(producer, selected.delete_prefix("/")))
abort "native Ruby output escapes its producer" unless root.start_with?(producer + "/")
runtime = Gem::Package.new(spec.fetch("runtime")).spec
compiler_version = IO.popen([spec.fetch("protoc"), "--version"], &:read).strip
sdk_metadata = File.read(File.join(spec.fetch("sdkSource"), "ruby", "google-protobuf.gemspec"))
sdk_version = sdk_metadata[/^\s*s\.version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"\s*$/, 1]
unless $?.success? && runtime.name == "google-protobuf" &&
    runtime.version.to_s == sdk_version &&
    "libprotoc #{runtime.version.to_s.delete_prefix("4.")}" == compiler_version
  abort "google-protobuf runtime does not match the selected protoc SDK"
end
abort "runtime gem does not support this Ruby" unless runtime.required_ruby_version.satisfied_by?(Gem.ruby_version)
abort "runtime gem does not support this platform" unless Gem::Platform.match_spec?(runtime)
dependencies = spec.fetch("dependencies").map { |archive| Gem::Package.new(archive).spec }
runtime.runtime_dependencies.each do |dep|
  unless dependencies.count { |item| item.name == dep.name && dep.requirement.satisfied_by?(item.version) } == 1
    abort "runtime gem needs an exact supplied #{dep.name} archive"
  end
end

files = Dir.glob("**/*_pb.rb", base: root).sort
abort "native Ruby output has no files" if files.empty?
abort "native Ruby output escapes its producer" unless files.all? do |file|
  File.realpath(File.join(root, file)).start_with?(root + "/")
end

files.each do |file|
  destination = File.join("lib", file)
  FileUtils.mkdir_p(File.dirname(destination))
  FileUtils.cp(File.join(root, file), destination)
end
gem_spec = Gem::Specification.new do |s|
  s.name = options.fetch("name")
  s.version = options.fetch("version")
  s.summary = "Buf Protobuf bindings"
  s.authors = ["Buf purifier"]
  s.files = files.map { |file| File.join("lib", file) }
  s.require_paths = ["lib"]
  s.required_ruby_version = runtime.required_ruby_version
  s.add_runtime_dependency(runtime.name, "= #{runtime.version}")
end
FileUtils.mkdir_p(out)
archive = File.join(out, "#{gem_spec.full_name}.gem")
Gem::Package.build(gem_spec, false, false, archive)
record = {
  "compiler" => compiler_version,
  "sdkGemspecSha256" => Digest::SHA256.hexdigest(sdk_metadata),
  "runtimeArchiveSha256" => Digest::SHA256.file(spec.fetch("runtime")).hexdigest,
  "generatedHashes" => files.to_h { |file| [file, Digest::SHA256.file(File.join(root, file)).hexdigest] },
  "gemSha256" => Digest::SHA256.file(archive).hexdigest,
}
File.write(File.join(out, "proof.json"), JSON.pretty_generate(record) + "\n")
