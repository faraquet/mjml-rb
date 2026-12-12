require_relative "lib/mjml-rb/version"

Gem::Specification.new do |spec|
  spec.name = "mjml-rb"
  spec.version = MjmlRb::VERSION
  spec.authors = ["Andrei Andriichuk"]
  spec.email = ["andreiandriichuk@gmail.com"]

  spec.summary = "Ruby implementation of the MJML toolchain"
  spec.description = "Ruby-first MJML compiler API and CLI with compatibility-focused behavior."
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.homepage = "https://github.com/faraquet/mjml-rb"
  spec.metadata["documentation_uri"] = "#{spec.homepage}/blob/v#{spec.version}/docs/USAGE.md"
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/v#{spec.version}/CHANGELOG.md"

  spec.files = Dir.glob("lib/**/*.rb", base: __dir__) + %w[
    bin/mjml
    LICENSE
    THIRD_PARTY_LICENSES.md
  ]
  spec.bindir = "bin"
  spec.executables = ["mjml"]
  spec.require_paths = ["lib"]
  spec.add_dependency "css_parser", ">= 1.17", "< 4"
  spec.add_dependency "nokogiri", ">= 1.19.5"
end
