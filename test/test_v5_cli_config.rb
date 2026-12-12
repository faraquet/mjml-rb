require "minitest/autorun"
require "tmpdir"
require "json"
require "stringio"
require "timeout"
require "rbconfig"
require_relative "../lib/mjml-rb"

class V5CliConfigTest < Minitest::Test
  SOURCE = '<mjml><mj-body><mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section></mj-body></mjml>'

  def test_watch_retries_blocked_roots_when_another_edit_clears_a_conflict
    Dir.mktmpdir do |dir|
      a, b, out, log = %w[a.mjml b.mjml out errors.log].map { |name| File.join(dir, name) }
      Dir.mkdir(out)
      File.write(a, SOURCE)
      File.write(b, SOURCE.sub("Hello", "Original"))
      pid = Process.spawn({"MJML_RB_NO_WARN" => "1"}, RbConfig.ruby, File.expand_path("../bin/mjml", __dir__),
                          "-w", "#{a},#{b}", "-o", out, "--config.allowIncludes", out: File::NULL, err: log)
      first, second = %w[a.html b.html].map { |name| File.join(out, name) }
      wait_for(second, "Original")
      File.write(a, SOURCE.sub("<mj-text>Hello</mj-text>", '<mj-include path="out/b.html" type="html"/>'))
      wait_for(log, "would overwrite input")
      File.write(b, SOURCE.sub("Hello", "Updated"))
      wait_until { File.read(log).scan("would overwrite input").size >= 2 }
      assert_includes File.read(second), "Original"

      File.write(a, SOURCE.sub("Hello", "Resolved"))
      wait_for(first, "Resolved")
      wait_for(second, "Updated")
    ensure
      Process.kill("TERM", pid) if pid
      Process.wait(pid) if pid
    end
  end

  def test_watch_tracks_a_replaced_link_and_a_missing_target
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      root, link, first, second, output = %w[root.mjml link.mjml first.mjml second.mjml out.html].map { |name| File.join(dir, name) }
      File.write(root, SOURCE.sub("<mj-text>Hello</mj-text>", '<mj-include path="link.mjml"/>'))
      File.write(first, "<mj-text>First version</mj-text>")
      File.symlink(first, link)
      pid = Process.spawn({"MJML_RB_NO_WARN" => "1"}, RbConfig.ruby, File.expand_path("../bin/mjml", __dir__),
                          "-w", root, "-o", output, "--config.allowIncludes", out: File::NULL, err: File::NULL)
      wait_for(output, "First version")

      File.symlink(second, "#{link}.new")
      File.rename("#{link}.new", link)
      wait_until { !File.read(output).include?("First version") }
      File.write(second, "<mj-text>Second version</mj-text>")
      wait_for(output, "Second version")

      File.symlink(first, "#{link}.new")
      File.rename("#{link}.new", link)
      wait_for(output, "First version")
    ensure
      Process.kill("TERM", pid) if pid
      Process.wait(pid) if pid
    end
  end

  def test_config_is_opt_in_and_explicit_options_win
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, '.mjmlconfig'), JSON.generate(options: {minify: true, minifyOptions: {minifyCss: false}, keepComments: false}))
      plain = MjmlRb::Compiler.new(mjmlConfigPath: dir).compile(SOURCE)
      refute_includes plain.html, '</head><body'
      configured = MjmlRb::Compiler.new(mjmlConfigPath: dir, useMjmlConfigOptions: true).compile(SOURCE)
      assert_includes configured.html, '</head><body'
      assert_includes configured.html, 'font-family:Ubuntu, Helvetica, Arial, sans-serif'
      explicit = MjmlRb::Compiler.new(mjmlConfigPath: dir, useMjmlConfigOptions: true, minify: false).compile(SOURCE)
      refute_includes explicit.html, '</head><body'
      overridden = MjmlRb::Compiler.new(mjmlConfigPath: dir, useMjmlConfigOptions: true, minifyOptions: {minifyCss: true}).compile(SOURCE)
      assert_includes overridden.html, 'font-family:Ubuntu,Helvetica,Arial,sans-serif'
    end
  end

  def test_bad_config_formats_have_controlled_errors
    Dir.mktmpdir do |dir|
      [[], true, nil].each do |root|
        File.write(File.join(dir, '.mjmlconfig'), JSON.generate(root))
        assert_raises(MjmlRb::ConfigFile::ConfigError) { MjmlRb::ConfigFile.load(dir) }
      end
      File.delete(File.join(dir, '.mjmlconfig'))
      File.write(File.join(dir, '.mjmlconfig.js'), 'throw new Error("should not execute")')
      error = assert_raises(MjmlRb::ConfigFile::ConfigError) { MjmlRb::ConfigFile.load(dir) }
      assert_includes error.message, 'JavaScript'
    end
  end

  def test_cli_validate_never_renders_or_writes_output
    Dir.mktmpdir do |dir|
      input, output = File.join(dir, 'input.mjml'), File.join(dir, 'output.html')
      File.write(input, SOURCE)
      stdout, stderr = StringIO.new, StringIO.new
      cli = MjmlRb::CLI.new(stdout: stdout, stderr: stderr)
      klass = Class.new(MjmlRb::Components::Base) do
        const_set(:TAGS, ['mj-validation-only'])
        def render(**)
          raise 'validation must not render'
        end
      end
      MjmlRb.register_component(klass, dependencies: {'mj-column' => ['mj-validation-only']})
      File.write(input, SOURCE.sub('<mj-text>Hello</mj-text>', '<mj-validation-only/>'))
      assert_equal 0, cli.run(['--validate', input, '-o', output])
      refute File.exist?(output)
      assert_empty stdout.string
      assert_empty stderr.string
      File.write(input, SOURCE.sub('<mj-text>Hello</mj-text>', '<mj-text typo="bad"/>'))
      assert_equal 1, cli.run(['--validate', input])
      assert_empty stdout.string
    ensure
      MjmlRb.component_registry.reset!
    end
  end

  def test_cli_reports_unknown_and_conflicting_options
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'input.mjml')
      File.write(path, SOURCE)
      [['--config.missing=true'], ['--config.keepComments=true', '--config.keep_comments=false']].each do |flags|
        stderr = StringIO.new
        assert_equal 1, MjmlRb::CLI.new(stdout: StringIO.new, stderr: stderr).run([path, *flags])
        assert_match(/Unknown|Conflicting/, stderr.string)
      end
    end
  end

  def test_stdin_path_allows_explicit_includes
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'partial.mjml'), '<mj-text>From stdin include</mj-text>')
      original = $stdin
      $stdin = StringIO.new(SOURCE.sub('<mj-text>Hello</mj-text>', '<mj-include path="partial.mjml"/>'))
      stdout, stderr = StringIO.new, StringIO.new
      assert_equal 0, MjmlRb::CLI.new(stdout: stdout, stderr: stderr).run(['--stdin', '--filePath', dir, '--config.allowIncludes'])
      assert_includes stdout.string, 'From stdin include'
      assert_empty stderr.string
    ensure
      $stdin = original
    end
  end

  def test_watch_follows_recursive_include_graph_changes
    Dir.mktmpdir do |dir|
      root, partial, leaf, output = %w[root.mjml partial.mjml leaf.mjml output.html].map { |name| File.join(dir, name) }
      File.write(root, SOURCE.sub('<mj-text>Hello</mj-text>', '<mj-include path="partial.mjml"/>'))
      File.write(partial, '<mj-text>First</mj-text>')
      pid = Process.spawn({'MJML_RB_NO_WARN' => '1'}, RbConfig.ruby, File.expand_path('../bin/mjml', __dir__), '-w', root, '-o', output, '--config.allowIncludes', out: File::NULL, err: File::NULL)
      wait_for(output, 'First')
      File.write(leaf, '<mj-text>Second</mj-text>')
      File.write(partial, '<mj-include path="leaf.mjml"/>')
      wait_for(output, 'Second')
      File.write(leaf, '<mj-text>Third</mj-text>')
      wait_for(output, 'Third')
      File.delete(leaf)
      wait_until { File.file?(output) && !File.read(output).include?('Third') }
      File.write(leaf, '<mj-text>Recreated</mj-text>')
      wait_for(output, 'Recreated')
    ensure
      Process.kill('TERM', pid) if pid
      Process.wait(pid) if pid
    end
  end

  def test_watch_keeps_last_good_output_and_recovers_after_an_invalid_edit
    Dir.mktmpdir do |dir|
      input, output, log = %w[input.mjml output.html errors.log].map { |name| File.join(dir, name) }
      File.write(input, SOURCE)
      pid = Process.spawn({"MJML_RB_NO_WARN" => "1"}, RbConfig.ruby, File.expand_path("../bin/mjml", __dir__),
                          "-w", input, "-o", output, out: File::NULL, err: log)
      wait_for(output, "Hello")
      previous = File.binread(output)

      File.write(input, "<mjml>")
      wait_for(log, "XML parse error")
      assert_equal previous, File.binread(output)

      File.write(input, SOURCE.sub("Hello", "Recovered"))
      wait_for(output, "Recovered")
    ensure
      Process.kill("TERM", pid) if pid
      Process.wait(pid) if pid
    end
  end

  def test_watch_rechecks_outputs_against_other_roots_on_rebuild
    Dir.mktmpdir do |dir|
      first, second, out, log = %w[first.mjml second.mjml out errors.log].map { |name| File.join(dir, name) }
      Dir.mkdir(out)
      File.write(first, SOURCE)
      File.write(second, SOURCE.sub("Hello", "Second"))
      pid = Process.spawn({"MJML_RB_NO_WARN" => "1"}, RbConfig.ruby, File.expand_path("../bin/mjml", __dir__),
                          "-w", "#{first},#{second}", "-o", out, out: File::NULL, err: log)
      wait_for(File.join(out, "second.html"), "Second")

      link = File.join(dir, "link")
      File.symlink(second, link)
      File.rename(link, File.join(out, "first.html"))
      File.write(first, SOURCE.sub("Hello", "Updated"))

      wait_for(log, "would overwrite input")
      assert_includes File.read(log), second
      assert_equal SOURCE.sub("Hello", "Second"), File.read(second)
    ensure
      Process.kill("TERM", pid) if pid
      Process.wait(pid) if pid
    end
  end

  private

  def wait_until(&block)
    Timeout.timeout(8) { sleep 0.05 until block.call }
  end

  def wait_for(path, content)
    wait_until { File.file?(path) && File.read(path).include?(content) }
    assert_includes File.read(path), content
  end
end
