require "minitest/autorun"
require "tmpdir"
require "stringio"
require "timeout"

require_relative "../lib/mjml-rb"

class CLITest < Minitest::Test
  def setup
    @stdout = StringIO.new
    @stderr = StringIO.new
    @cli = MjmlRb::CLI.new(stdout: @stdout, stderr: @stderr)
  end

  def with_tempfile(content, ext = ".mjml")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "test#{ext}")
      File.write(path, content)
      yield path, dir
    end
  end

  MINIMAL_MJML = <<~MJML
    <mjml>
      <mj-body>
        <mj-section>
          <mj-column>
            <mj-text>Hello</mj-text>
          </mj-column>
        </mj-section>
      </mj-body>
    </mjml>
  MJML

  INCLUDE_MJML = MINIMAL_MJML.sub('<mj-text>Hello</mj-text>', '<mj-include path="./partial.mjml" />')

  # --- Version ---

  def test_stdin_requires_an_output_filename_before_reading
    original = $stdin
    $stdin = StringIO.new(MINIMAL_MJML)
    Dir.mktmpdir do |dir|
      assert_equal 1, @cli.run(["-i", "-o", dir])
      assert_match(/filename.*--stdin/, @stderr.string)
      assert_equal 0, $stdin.pos
      assert_empty Dir.children(dir)
    end
  ensure
    $stdin = original
  end

  def test_typed_path_configuration_returns_a_cli_diagnostic
    with_tempfile(MINIMAL_MJML) do |path, dir|
      {"filePath" => "file_path", "actualPath" => "actual_path", "mjmlConfigPath" => "mjml_config_path"}.each do |key, name|
        @stderr.truncate(0)
        @stderr.rewind
        assert_equal 1, @cli.run(["-v", path, "--config.#{key}=123"])
        assert_includes @stderr.string, "#{name} must be a path string"
        refute_includes @stderr.string, "TypeError"
      end
      assert_equal [File.basename(path)], Dir.children(dir)
    end
  end

  def test_version_flag
    assert_raises(SystemExit) do
      @cli.run(["--version"])
    end
    assert_includes @stdout.string, "mjml-ruby"
    assert_includes @stdout.string, MjmlRb::VERSION
  end

  def test_short_version_flag
    assert_raises(SystemExit) do
      @cli.run(["-V"])
    end
    assert_includes @stdout.string, MjmlRb::VERSION
  end

  # --- Help ---

  def test_help_flag
    assert_raises(SystemExit) do
      @cli.run(["--help"])
    end
    assert_includes @stdout.string, "Usage:"
  end

  # --- Read mode ---

  def test_read_file_to_stdout
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-r", path, "-s"])
      assert_equal 0, exit_code
      assert_includes @stdout.string, "<!doctype html>"
      assert_includes @stdout.string, "Hello"
    end
  end

  def test_read_positional_argument
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run([path, "-s"])
      assert_equal 0, exit_code
      assert_includes @stdout.string, "<!doctype html>"
    end
  end

  def test_read_flag_and_positional_inputs_are_both_processed
    with_tempfile("<mjml>") do |broken, dir|
      valid = File.join(dir, "valid.mjml")
      File.write(valid, MINIMAL_MJML)

      assert_equal 2, @cli.run(["-r", broken, valid])
      assert_includes @stderr.string, broken
      assert_includes @stdout.string, "Hello"
    end
  end

  def test_overlapping_inputs_compile_each_file_once
    with_tempfile(MINIMAL_MJML) do |path, dir|
      assert_equal 0, @cli.run(["-r", path, File.join(dir, "*.mjml")])
      assert_equal 1, @stdout.string.scan("Hello").size
    end
  end

  def test_read_file_to_output_file
    with_tempfile(MINIMAL_MJML) do |path, dir|
      output_path = File.join(dir, "output.html")
      exit_code = @cli.run(["-r", path, "-o", output_path])
      assert_equal 0, exit_code
      assert File.exist?(output_path)
      assert_equal 0o666 & ~File.umask, File.stat(output_path).mode & 0o777
      content = File.read(output_path)
      assert_includes content, "<!doctype html>"
    end
  end

  def test_read_file_to_output_directory
    with_tempfile(MINIMAL_MJML) do |path, dir|
      output_dir = File.join(dir, "out")
      Dir.mkdir(output_dir)
      exit_code = @cli.run(["-r", path, "-o", output_dir])
      assert_equal 0, exit_code
      output_file = File.join(output_dir, "test.html")
      assert File.exist?(output_file)
    end
  end

  def test_failed_first_compile_does_not_create_an_output_file
    with_tempfile("<mjml>") do |path, dir|
      output = File.join(dir, "output.html")

      assert_equal 2, @cli.run([path, "-o", output])
      assert_includes @stderr.string, "XML parse error"
      refute File.exist?(output)
    end
  end

  def test_strict_validation_failure_preserves_the_last_successful_build
    with_tempfile(MINIMAL_MJML) do |path, dir|
      output = File.join(dir, "output.html")
      args = [path, "--config.validationLevel=strict", "-o", output]
      assert_equal 0, @cli.run(args)
      previous = File.binread(output)
      assert_includes previous, "Hello"

      File.write(path, MINIMAL_MJML.sub("<mj-text>", '<mj-text typo="bad">'))
      assert_equal 2, @cli.run(args)
      assert_includes @stderr.string, "typo"
      assert_equal previous, File.binread(output)
    end
  end

  def test_failed_batch_still_writes_valid_files_and_files_with_soft_warnings
    with_tempfile(MINIMAL_MJML) do |path, dir|
      broken = File.join(dir, "broken.mjml")
      warning = File.join(dir, "warning.mjml")
      previous = File.join(dir, "broken.html")
      File.write(broken, "<mjml>")
      File.write(warning, MINIMAL_MJML.sub("<mj-text>", '<mj-text typo="bad">'))
      File.write(previous, "last good build")

      assert_equal 2, @cli.run([broken, path, warning, "-o", dir])
      assert_includes @stderr.string, "XML parse error"
      assert_includes @stderr.string, "WARNING"
      assert_equal "last good build", File.read(previous)
      assert_includes File.read(File.join(dir, "test.html")), "Hello"
      assert_includes File.read(File.join(dir, "warning.html")), "Hello"
    end
  end

  def test_successful_rebuild_replaces_the_file_and_preserves_its_symlink_and_permissions
    with_tempfile(MINIMAL_MJML) do |path, dir|
      target = File.join(dir, "email.html")
      output = File.join(dir, "link.html")
      File.write(target, "old build")
      File.chmod(0o640, target)
      File.symlink("email.html", output)

      File.open(target) do |reader|
        assert_equal 0, @cli.run([path, "-o", output])
        assert_equal "old build", reader.read
        assert_includes File.read(output), "Hello"
      end
      assert File.symlink?(output)
      assert_equal 0o640, File.stat(target).mode & 0o777
    end
  end

  def test_directory_output_cannot_replace_a_source_with_an_html_extension
    with_tempfile(MINIMAL_MJML, ".html") do |path, dir|
      assert_equal 1, @cli.run([path, "-o", dir])
      assert_includes @stderr.string, path
      assert_equal MINIMAL_MJML, File.read(path)
    end
  end

  def test_explicit_output_cannot_alias_the_input
    with_tempfile(MINIMAL_MJML) do |path, dir|
      symlink = File.join(dir, "linked.html")
      hardlink = File.join(dir, "hardlinked.html")
      File.symlink(path, symlink)
      File.link(path, hardlink)

      [File.join(dir, ".", "test.mjml"), symlink, hardlink].each do |output|
        assert_output_collision([path, "-o", output], path, output)
        assert_equal MINIMAL_MJML, File.read(path)
      end
    end
  end

  def test_read_and_watch_reject_duplicate_output_names_before_writing
    Dir.mktmpdir do |dir|
      %w[en fr out].each { |name| Dir.mkdir(File.join(dir, name)) }
      first = File.join(dir, "en/email.mjml")
      second = File.join(dir, "fr/email.mjml")
      File.write(first, MINIMAL_MJML)
      File.write(second, MINIMAL_MJML.sub("Hello", "Bonjour"))
      out = File.join(dir, "out")

      glob = File.join(dir, "*/email.mjml")
      [["-r", glob], ["-r", first, second], ["-w", glob]].each do |args|
        assert_output_collision([*args, "-o", out], first, second, File.join(out, "email.html"))
        assert_empty Dir.children(out)
      end
      assert_equal MINIMAL_MJML, File.read(first)
      assert_equal MINIMAL_MJML.sub("Hello", "Bonjour"), File.read(second)
    end
  end

  def test_watch_checks_the_default_output_in_the_working_directory
    with_tempfile(MINIMAL_MJML, ".html") do |path, dir|
      Dir.chdir(dir) { assert_output_collision(["-w", path], path) }
      assert_equal MINIMAL_MJML, File.read(path)
    end
  end

  def test_batch_checks_new_names_using_the_output_filesystems_case_sensitivity
    Dir.mktmpdir do |dir|
      %w[en fr out].each { |name| Dir.mkdir(File.join(dir, name)) }
      first = File.join(dir, "en/Email.mjml")
      second = File.join(dir, "fr/email.mjml")
      File.write(first, MINIMAL_MJML)
      File.write(second, MINIMAL_MJML)
      out = File.join(dir, "out")
      args = [first, second, "-o", out]

      if File.identical?(out, File.join(dir, "OUT"))
        assert_output_collision(args, first, second)
        assert_empty Dir.children(out)
      else
        assert_equal 0, @cli.run(args)
        assert_equal %w[Email.html email.html], Dir.children(out).sort
      end
    end
  end

  def test_batch_checks_every_source_before_replacing_an_existing_output
    Dir.mktmpdir do |dir|
      out = File.join(dir, "out")
      Dir.mkdir(out)
      files = %w[first second third].map { |name| File.join(dir, "#{name}.mjml") }
      files.each { |path| File.write(path, MINIMAL_MJML) }
      previous = File.join(out, "first.html")
      File.write(previous, "previous build")
      File.symlink(files.last, File.join(out, "second.html"))

      assert_equal 1, @cli.run([*files, "-o", out])
      assert_includes @stderr.string, files[1]
      assert_includes @stderr.string, files.last
      assert_equal "previous build", File.read(previous)
      files.each { |path| assert_equal MINIMAL_MJML, File.read(path) }
      refute File.exist?(File.join(out, "third.html"))
    end
  end

  def test_batch_rejects_distinct_names_linked_to_one_output
    with_tempfile(MINIMAL_MJML) do |path, dir|
      other = File.join(dir, "other.mjml")
      File.write(other, MINIMAL_MJML)
      output = File.join(dir, "test.html")
      File.write(output, "previous build")
      File.link(output, File.join(dir, "other.html"))

      assert_equal 1, @cli.run([path, other, "-o", dir])
      assert_includes @stderr.string, path
      assert_includes @stderr.string, other
      assert_equal "previous build", File.read(output)
    end
  end

  def test_batch_still_writes_distinct_outputs
    with_tempfile(MINIMAL_MJML) do |path, dir|
      other = File.join(dir, "other.mjml")
      File.write(other, MINIMAL_MJML.sub("Hello", "Bonjour"))
      File.write(File.join(dir, "test.html"), "previous build")

      assert_equal 0, @cli.run([path, other, "-o", dir])
      assert_includes File.read(File.join(dir, "test.html")), "Hello"
      assert_includes File.read(File.join(dir, "other.html")), "Bonjour"
    end
  end

  def test_output_cannot_replace_an_enabled_include
    with_tempfile(INCLUDE_MJML) do |path, dir|
      partial = File.join(dir, "partial.mjml")
      File.write(partial, "<mj-text>Included</mj-text>")

      assert_equal 1, @cli.run([path, "--config.allowIncludes", "-o", partial])
      assert_includes @stderr.string, partial
      assert_equal "<mj-text>Included</mj-text>", File.read(partial)
    end
  end

  def test_output_cannot_replace_a_file_redirected_to_stdin
    original_stdin = $stdin
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      File.open(path) do |input|
        $stdin = input
        assert_output_collision(["-i", "-o", path], "stdin", path)
      end
      assert_equal MINIMAL_MJML, File.read(path)
    end
  ensure
    $stdin = original_stdin
  end

  # --- Includes ---

  def test_read_file_resolves_relative_includes_from_input_directory
    with_tempfile(INCLUDE_MJML) do |path, dir|
      File.write(File.join(dir, "partial.mjml"), "<mj-text>Included from input directory</mj-text>")

      assert_equal 0, @cli.run(["--config.allowIncludes", "-r", path, "-s"])
      assert_includes @stdout.string, "Included from input directory"
      assert_empty @stderr.string
    end
  end

  def test_relative_input_prefers_its_include_over_working_directory
    Dir.mktmpdir do |dir|
      template_dir = File.join(dir, "templates")
      Dir.mkdir(template_dir)
      File.write(File.join(template_dir, "email.mjml"), INCLUDE_MJML)
      File.write(File.join(template_dir, "partial.mjml"), "<mj-text>Template partial</mj-text>")
      File.write(File.join(dir, "partial.mjml"), "<mj-text>Working directory partial</mj-text>")

      Dir.chdir(dir) do
        assert_equal 0, @cli.run(["--config.allowIncludes", "templates/email.mjml", "-s"])
      end
      assert_includes @stdout.string, "Template partial"
      refute_includes @stdout.string, "Working directory partial"
      assert_empty @stderr.string
    end
  end

  def test_multiple_inputs_resolve_includes_from_their_own_directories
    with_tempfile(INCLUDE_MJML) do |first_path, dir|
      File.write(File.join(dir, "partial.mjml"), "<mj-text>First template partial</mj-text>")
      second_dir = File.join(dir, "second")
      Dir.mkdir(second_dir)
      second_path = File.join(second_dir, "email.mjml")
      File.write(second_path, INCLUDE_MJML)
      File.write(File.join(second_dir, "partial.mjml"), "<mj-text>Second template partial</mj-text>")

      assert_equal 0, @cli.run(["--config.allowIncludes", "-r", "#{first_path},#{second_path}", "-s"])
      assert_includes @stdout.string, "First template partial"
      assert_includes @stdout.string, "Second template partial"
      assert_empty @stderr.string
    end
  end

  def test_read_file_preserves_configured_include_directory
    with_tempfile(INCLUDE_MJML) do |path, dir|
      shared_dir = File.join(dir, "shared")
      Dir.mkdir(shared_dir)
      File.write(File.join(shared_dir, "partial.mjml"), "<mj-text>Configured partial</mj-text>")

      assert_equal 0, @cli.run(["--config.allowIncludes", "-r", path, "-s", "-c", "file_path=#{shared_dir}"])
      assert_includes @stdout.string, "Configured partial"
      assert_empty @stderr.string
    end
  end

  def test_missing_include_reports_input_directory
    with_tempfile(INCLUDE_MJML) do |path, dir|
      assert_equal 0, @cli.run(["--config.allowIncludes", "-r", path, "-s"])
      assert_includes @stderr.string, File.join(dir, "partial.mjml")
    end
  end

  def test_stdin_preserves_configured_include_context
    original_stdin = $stdin
    $stdin = StringIO.new(INCLUDE_MJML)

    with_tempfile(INCLUDE_MJML) do |path, dir|
      File.write(File.join(dir, "partial.mjml"), "<mj-text>Stdin partial</mj-text>")

      assert_equal 0, @cli.run(["--config.allowIncludes", "-i", "-s", "--config.actual_path=#{path}", "--config.file_path=#{dir}"])
      assert_includes @stdout.string, "Stdin partial"
      assert_empty @stderr.string
    end
  ensure
    $stdin = original_stdin
  end

  # --- Validate mode ---

  def test_validate_valid_file
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-v", path, "-s", "--config.allowIncludes"])
      assert_equal 0, exit_code
    end
  end

  def test_validate_file_resolves_relative_includes_from_input_directory
    with_tempfile(INCLUDE_MJML) do |path, dir|
      File.write(File.join(dir, "partial.mjml"), "<mj-text>Validated partial</mj-text>")

      assert_equal 0, @cli.run(["-v", path, "-s", "--config.allowIncludes"])
      assert_empty @stdout.string
      assert_empty @stderr.string
    end
  end

  def test_validate_invalid_file
    invalid_mjml = <<~MJML
      <mjml>
        <mj-body>
          <mj-text>Invalid: text not in section/column</mj-text>
        </mj-body>
      </mjml>
    MJML
    with_tempfile(invalid_mjml) do |path, _dir|
      exit_code = @cli.run(["-v", path, "-s", "--config.allowIncludes"])
      assert_equal 1, exit_code
    end
  end

  # --- Config flags ---

  def test_config_key_value
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-r", path, "-s", "-c", "minify=true"])
      assert_equal 0, exit_code
      # Minified output should be compact
      assert_includes @stdout.string, "</head><body"
    end
  end

  def test_inline_config
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-r", path, "-s", "--config.beautify=true"])
      assert_equal 0, exit_code
    end
  end

  # --- No stdout file comment ---

  def test_no_stdout_file_comment_flag
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-r", path, "-s", "--noStdoutFileComment"])
      assert_equal 0, exit_code
      refute_includes @stdout.string, "<!-- FILE:"
    end
  end

  def test_stdout_file_comment_present_by_default
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-r", path, "-s"])
      assert_equal 0, exit_code
      assert_includes @stdout.string, "<!-- FILE:"
    end
  end

  # --- Error handling ---

  def test_no_input_returns_error
    exit_code = @cli.run([])
    assert_equal 1, exit_code
    assert_includes @stderr.string, "No input argument"
  end

  def test_nonexistent_file_returns_error
    exit_code = @cli.run(["-r", "/nonexistent/path/file.mjml", "-s"])
    assert_equal 1, exit_code
  end

  def test_validate_reports_all_missing_files_even_when_an_input_exists
    with_tempfile(MINIMAL_MJML) do |path, dir|
      missing = %w[first.mjml second.mjml].map { |name| File.join(dir, name) }

      assert_equal 1, @cli.run(["-v", [path, *missing].join(",")])
      missing.each { |file| assert_includes @stderr.string, file }
      assert_empty @stdout.string
    end
  end

  def test_unmatched_glob_stops_read_and_watch_before_writing
    with_tempfile(MINIMAL_MJML) do |path, dir|
      pattern = File.join(dir, "missing-*.mjml")
      %w[-r -w].each do |flag|
        stderr = StringIO.new
        cli = MjmlRb::CLI.new(stdout: @stdout, stderr: stderr)
        status = Timeout.timeout(5) { cli.run([flag, "#{path},#{pattern}", "-o", dir]) }

        assert_equal 1, status
        assert_includes stderr.string, pattern
        refute File.exist?(File.join(dir, "test.html"))
      end
    end
  end

  def test_empty_entry_in_a_file_list_is_a_cli_error
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      assert_equal 1, @cli.run(["-v", "#{path},,#{path}"])
      assert_includes @stderr.string, "Empty input path"
    end
  end

  def test_too_many_input_args
    with_tempfile(MINIMAL_MJML) do |path, _dir|
      exit_code = @cli.run(["-r", path, "-i"])
      assert_equal 1, exit_code
      assert_includes @stderr.string, "Too many input"
    end
  end

  # --- Parse typed values ---

  def test_parse_typed_value_boolean
    cli = MjmlRb::CLI.new
    assert_equal true, cli.send(:parse_typed_value, nil)
    assert_equal true, cli.send(:parse_typed_value, "true")
    assert_equal false, cli.send(:parse_typed_value, "false")
  end

  def test_parse_typed_value_numbers
    cli = MjmlRb::CLI.new
    assert_equal 42, cli.send(:parse_typed_value, "42")
    assert_equal(-5, cli.send(:parse_typed_value, "-5"))
    assert_in_delta 3.14, cli.send(:parse_typed_value, "3.14")
  end

  def test_parse_typed_value_json
    cli = MjmlRb::CLI.new
    assert_equal({ "key" => "val" }, cli.send(:parse_typed_value, '{"key":"val"}'))
  end

  def test_parse_typed_value_string_fallback
    cli = MjmlRb::CLI.new
    assert_equal "hello", cli.send(:parse_typed_value, "hello")
  end

  # --- Replace extension ---

  def test_replace_extension_mjml_to_html
    cli = MjmlRb::CLI.new
    assert_equal "test.html", cli.send(:replace_extension, "test.mjml")
  end

  def test_replace_extension_keeps_other_extensions
    cli = MjmlRb::CLI.new
    assert_equal "test.txt", cli.send(:replace_extension, "test.txt")
  end

  def test_replace_extension_adds_html_when_no_extension
    cli = MjmlRb::CLI.new
    assert_equal "test.html", cli.send(:replace_extension, "test")
  end

  private

  def assert_output_collision(args, *paths)
    stderr = StringIO.new
    cli = MjmlRb::CLI.new(stdout: @stdout, stderr: stderr)
    status = Timeout.timeout(5) { cli.run(args) }
    assert_equal 1, status
    paths.each { |path| assert_includes stderr.string, path }
  end
end
