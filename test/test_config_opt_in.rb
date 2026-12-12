require "minitest/autorun"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../lib/mjml-rb"

class ConfigOptInTest < Minitest::Test
  SOURCE = "<mjml><mj-body><mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section></mj-body></mjml>"

  def test_default_compile_and_validate_skip_project_options
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, ".mjmlconfig"), JSON.generate(options: {unknownSetting: true}))
      compiler = MjmlRb::Compiler.new(mjml_config_path: dir)
      assert compiler.compile(SOURCE).success?
      assert compiler.validate(SOURCE).success?
      assert_raises(MjmlRb::ConfigFile::ConfigError) { compiler.validate(SOURCE, use_mjml_config_options: true) }
      assert_raises(ArgumentError) { compiler.compile(SOURCE, load_mjml_packages: "true") }
    end
  end

  def test_package_loading_requires_explicit_consent_even_when_reading_options
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "part.rb"), "# empty component file")
      File.write(File.join(dir, "input.mjml"), SOURCE)
      config = {options: {loadMjmlPackages: true}, packages: ["part.rb"]}
      File.write(File.join(dir, ".mjmlconfig"), JSON.generate(config))
      # Use a fresh process for each mode so require's cache cannot mask a load.
      probe = <<~'RUBY'
        require "mjml-rb"
        case ARGV.shift
        when "cli"
          exit 1 unless MjmlRb::CLI.new.run(["-v", "input.mjml", *ARGV]).zero?
        when "api"
          options = JSON.parse(ARGV.first)
          exit 1 unless MjmlRb::Compiler.new(options).compile(File.read("input.mjml")).success?
        end
        puts $LOADED_FEATURES.include?(File.realpath("part.rb"))
      RUBY
      [false, true].product([false, true]).each do |settings, packages|
        flags = []
        flags << "--config.useMjmlConfigOptions" if settings
        flags << "--config.loadMjmlPackages" if packages
        options = {useMjmlConfigOptions: settings}
        options[:loadMjmlPackages] = true if packages
        [["cli", *flags], ["api", JSON.generate(options)]].each do |args|
          stdout, stderr, status = Open3.capture3(
            RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-e", probe, *args, chdir: dir
          )
          assert status.success?, stderr
          assert_equal packages.to_s, stdout.strip, args.inspect
        end
      end
    end
  end

  def test_cli_loads_configuration_only_once_for_a_batch
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, ".mjmlconfig"), JSON.generate(options: {minify: true}))
      inputs = %w[a.mjml b.mjml].map { |name| File.join(dir, name) }
      inputs.each { |path| File.write(path, SOURCE) }
      calls = 0
      trace = TracePoint.new(:call) do |event|
        calls += 1 if event.method_id == :load && MjmlRb::ConfigFile.equal?(event.self)
      end
      output = StringIO.new
      errors = StringIO.new
      cli = MjmlRb::CLI.new(stdout: output, stderr: errors)
      trace.enable do
        assert_equal 0, cli.run([*inputs, "--config.mjmlConfigPath=#{dir}", "--config.useMjmlConfigOptions"]), errors.string
      end
      assert_equal 1, calls
      assert_equal 2, output.string.scan("</head><body").size
    end
  end
end
