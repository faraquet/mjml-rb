require "minitest/autorun"

class GemspecTest < Minitest::Test
  def test_only_runtime_files_and_licenses_are_packaged
    root = File.expand_path("..", __dir__)
    spec = Gem::Specification.load(File.join(root, "mjml-rb.gemspec"))
    ruby_files, other_files = spec.files.partition { |path| path.end_with?(".rb") }

    assert_equal Dir.glob("lib/**/*.rb", base: root).sort, ruby_files.sort
    assert_equal %w[LICENSE THIRD_PARTY_LICENSES.md bin/mjml], other_files.sort
  end
end
