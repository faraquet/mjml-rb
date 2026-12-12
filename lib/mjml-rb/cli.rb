require "json"
require "optparse"
require "pathname"
require "tempfile"
require "time"

require_relative "compiler"
require_relative "version"

module MjmlRb
  class CLI
    class CLIError < StandardError; end

    def initialize(stdout: $stdout, stderr: $stderr)
      @stdout = stdout
      @stderr = stderr
    end

    def run(argv = ARGV)
      raw_argv = argv.dup
      argv, inline_config = extract_inline_config(raw_argv)
      options = default_options

      parser = option_parser(options, inline_config)
      parser.parse!(argv)
      options[:positional] = argv

      explicit = Options.normalize(options[:config])
      rc_config = ConfigFile.load(explicit[:mjml_config_path] || Dir.pwd)
      configured = explicit[:use_mjml_config_options] ? rc_config.fetch(:options, {}) : {}
      config = Options.merge({beautify: true}, Options.merge(configured, explicit))
      input_mode, input_values = resolve_input(options)
      output_mode = resolve_output(options)

      case input_mode
      when :watch
        watch_files(input_values, config, options[:output])
        0
      when :stdin
        if output_mode == :output && (options[:output].empty? || directory?(options[:output]))
          raise CLIError, "Use a filename for --output with --stdin, or write to --stdout"
        end
        mjml = $stdin.read
        processed = process_input({ file: nil, mjml: mjml }, input_mode, config)
        emit_results([processed], output_mode, options)
      else
        inputs = load_inputs(input_values)
        processed = inputs.map { |input| process_input(input, input_mode, config) }
        emit_results(processed, output_mode, options)
      end
    rescue CLIError => e
      @stderr.puts("\nCommand line error:")
      @stderr.puts(e.message)
      1
    rescue ConfigFile::ConfigError => e
      @stderr.puts("\nConfiguration error:")
      @stderr.puts(e.message)
      1
    rescue OptionParser::ParseError, ArgumentError => e
      @stderr.puts(e.message)
      1
    end

    private

    def default_options
      {
        read: [],
        validate: [],
        watch: [],
        stdin: false,
        stdout: false,
        output: nil,
        no_stdout_file_comment: false,
        config: {}
      }
    end

    def option_parser(options, inline_config)
      OptionParser.new do |opts|
        opts.banner = "Usage: mjml [options] [files]"

        opts.on("-r", "--read FILES", Array, "Compile MJML files") { |v| options[:read].concat(v) }
        opts.on("-v", "--validate FILES", Array, "Validate MJML files") { |v| options[:validate].concat(v) }
        opts.on("-w", "--watch FILES", Array, "Watch and compile files when modified") { |v| options[:watch].concat(v) }
        opts.on("-i", "--stdin", "Read MJML from stdin") { options[:stdin] = true }
        opts.on("-s", "--stdout", "Output HTML to stdout") { options[:stdout] = true }
        opts.on("-o", "--output PATH", "Output file or directory") { |v| options[:output] = v }
        opts.on("-c", "--config KEY=VALUE", "Compiler config key/value") do |entry|
          key, value = parse_key_value(entry)
          options[:config][key] = parse_typed_value(value)
        end
        opts.on("--filePath PATH", "Base path for stdin includes") { |v| options[:config]["filePath"] = v }
        opts.on("--noStdoutFileComment", "Skip file comment header on stdout") do
          options[:no_stdout_file_comment] = true
        end
        opts.on("-V", "--version", "Show version") do
          @stdout.puts("mjml-ruby #{MjmlRb::VERSION} (MJML #{MjmlRb::MJML_COMPATIBILITY_VERSION})")
          raise SystemExit, 0
        end
        opts.on("-h", "--help", "Show help") do
          @stdout.puts(opts)
          raise SystemExit, 0
        end
      end.tap do
        inline_config.each do |key, value|
          options[:config][key] = value
        end
      end
    end

    def extract_inline_config(argv)
      config = {}
      remaining = []

      argv.each do |arg|
        if arg.start_with?("--config.")
          key, value = parse_key_value(arg.sub("--config.", ""))
          config[key] = parse_typed_value(value)
        else
          remaining << arg
        end
      end

      [remaining, config]
    end

    def parse_key_value(input)
      key, value = input.split("=", 2)
      raise CLIError, "Invalid config entry: #{input}" if key.to_s.empty?
      [key, value]
    end

    def parse_typed_value(value)
      return true if value.nil?
      return false if value == "false"
      return true if value == "true"
      return value.to_i if value.match?(/\A-?\d+\z/)
      return value.to_f if value.match?(/\A-?\d+\.\d+\z/)

      begin
        JSON.parse(value)
      rescue JSON::ParserError
        value
      end
    end

    def resolve_input(options)
      inputs = {}
      read = options[:read] + options[:positional]
      inputs[:read] = read unless read.empty?
      inputs[:validate] = options[:validate] unless options[:validate].empty?
      inputs[:watch] = options[:watch] unless options[:watch].empty?
      inputs[:stdin] = true if options[:stdin]

      raise CLIError, "No input argument received" if inputs.empty?
      raise CLIError, "Too many input arguments received" if inputs.keys.size > 1

      key = inputs.keys.first
      [key, inputs[key]]
    end

    def resolve_output(options)
      outputs = []
      outputs << :output if !options[:output].nil?
      outputs << :stdout if options[:stdout]

      raise CLIError, "Too many output arguments received" if outputs.size > 1
      outputs.first || :stdout
    end

    def load_inputs(patterns)
      expand_paths(Array(patterns)).map { |path| { file: path, mjml: File.read(path) } }
    rescue Errno::ENOENT => e
      raise CLIError, "Cannot read file: #{e.message}"
    end

    def expand_paths(patterns)
      unmatched = []
      paths = patterns.flat_map do |pattern|
        raise CLIError, "Empty input path" if pattern.to_s.empty?

        files = Dir.glob(pattern, File::FNM_EXTGLOB).select { |path| File.file?(path) }
        unmatched << pattern if files.empty?
        files
      end
      raise CLIError, "No input files found for #{unmatched.uniq.join(', ')}" unless unmatched.empty?

      paths.uniq
    end

    def process_input(input, mode, config)
      if input[:file]
        config = config.merge(
          actual_path: input[:file],
          file_path: config[:file_path] || File.dirname(input[:file])
        )
      end

      case mode
      when :validate
        compiler = Compiler.new(config.merge(validation_level: "strict"))
        { file: input[:file], compiled: compiler.validate(input[:mjml]) }
      else
        compiler = Compiler.new(config)
        { file: input[:file], compiled: compiler.compile(input[:mjml]) }
      end
    end

    def emit_results(processed, output_mode, options, watched: nil)
      processed.each do |item|
        emit_warnings(item[:compiled], item[:file])
        emit_errors(item[:compiled], item[:file])
      end

      invalid = processed.any? { |item| !item[:compiled].success? }
      if options[:validate].any? && invalid
        raise CLIError, "Validation failed"
      end

      return 0 if options[:validate].any?

      case output_mode
      when :stdout
        print_stdout(processed, !options[:no_stdout_file_comment])
      when :output
        sources = watched || processed.to_h { |item| [item[:file], item[:compiled].dependencies] }
        write_outputs(processed, options[:output], sources)
      else
        raise CLIError, "Command line error: No output option available"
      end

      invalid ? 2 : 0
    end

    def emit_warnings(result, file)
      return if result.warnings.empty?
      result.warnings.each do |warning|
        prefix = file ? "File: #{file}\n" : ""
        @stderr.puts("WARNING: #{prefix}#{warning[:formatted_message] || warning[:message]}")
      end
    end

    def emit_errors(result, file)
      return if result.errors.empty?
      result.errors.each do |error|
        prefix = file ? "File: #{file}\n" : ""
        @stderr.puts("#{prefix}#{error[:formatted_message] || error[:message]}")
      end
    end

    def print_stdout(processed, add_file_comment)
      processed.each do |entry|
        output = +""
        output << "<!-- FILE: #{entry[:file]} -->\n" if add_file_comment
        output << entry[:compiled].html
        output << "\n"
        @stdout.write(output)
      end
    end

    def write_outputs(processed, output_path, sources)
      if sources.size > 1 && !directory?(output_path) && output_path != ""
        raise CLIError, "Multiple input files require an existing output directory or empty output path"
      end

      outputs = sources.keys.to_h { |file| [file, guess_output_name(file, output_path)] }
      check_output_paths!(outputs, sources.values.flatten)
      processed.each do |entry|
        next unless entry[:compiled].success?

        write_output(outputs.fetch(entry[:file]), entry[:compiled].html)
      end
    end

    def write_output(path, html)
      if File.exist?(path)
        stat = File.stat(path)
        # Devices and pipes must be written directly.
        return File.write(path, html) unless stat.file?
        raise CLIError, "Output file is not writable: #{path}" unless File.writable?(path)

        mode = stat.mode & 0o777
      else
        mode = 0o666 & ~File.umask
      end

      # Replace the target atomically without replacing a symlink to it.
      target = File.realdirpath(path)
      Tempfile.create(".mjml-", File.dirname(target)) do |file|
        file.write(html)
        file.chmod(mode)
        file.close
        File.rename(file.path, target)
      end
    rescue SystemCallError, IOError => e
      raise CLIError, "Cannot write output #{path}: #{e.message}"
    end

    def check_output_paths!(outputs, dependencies)
      inputs = {}
      (outputs.keys.compact + dependencies).uniq.each do |path|
        inputs[file_identity(path)] = path if File.file?(path)
      end

      destinations = {}
      outputs.each do |file, output|
        raise CLIError, "Output directory does not exist for path: #{output}" unless directory?(File.dirname(output))
        if file.nil? && $stdin.is_a?(IO) && File.identical?($stdin, output)
          raise CLIError, "Output #{output} would overwrite redirected stdin"
        end

        identity = file_identity(output)
        if (source = inputs[identity])
          raise CLIError, "Output #{output} for #{file || 'stdin'} would overwrite input #{source}"
        end
        if (previous = destinations[identity])
          raise CLIError, "Inputs #{previous} and #{file} share output #{output}"
        end
        destinations[identity] = file
      end
    rescue SystemCallError => e
      raise CLIError, "Cannot check output paths: #{e.message}"
    end

    # File.stat follows symlinks and identifies hard links. For a new file,
    # resolve the parent directory and any symlinks without creating it.
    def file_identity(path)
      stat = File.stat(path)
      [stat.dev, stat.ino]
    rescue Errno::ENOENT
      directory, name = File.split(File.realdirpath(path))
      name = name.downcase if case_insensitive_directory?(directory)
      [directory, name]
    end

    # Check an existing directory name without creating a probe file. The
    # same OS can mount both case-sensitive and case-insensitive volumes.
    def case_insensitive_directory?(directory)
      Pathname.new(directory).ascend do |path|
        name = path.basename.to_s
        next if name.swapcase == name

        return File.identical?(path, path.dirname + name.swapcase)
      end
      File::FNM_SYSCASE != 0
    end

    def guess_output_name(input_file, output_path)
      return replace_extension(File.basename(input_file)) if output_path.to_s.empty?
      return File.join(output_path, replace_extension(File.basename(input_file))) if directory?(output_path)

      output_path
    end

    def replace_extension(path)
      return path.sub(/\.mjml\z/, ".html") if path.end_with?(".mjml")
      return path if path.match?(/\.[^\/]+\z/)

      "#{path}.html"
    end

    def directory?(path)
      File.directory?(File.expand_path(path.to_s))
    rescue StandardError
      false
    end

    def watch_files(patterns, config, output_path)
      files = expand_paths(Array(patterns))

      state = {}
      dependencies = {}
      options = {output: output_path.to_s, validate: []}
      compile_file = lambda do |file|
        processed = process_input({file: file, mjml: File.read(file)}, :read, config)
        discovered = [file] + processed[:compiled].dependencies
        discovered.concat(dependencies[file] || []) unless processed[:compiled].success?
        dependencies[file] = discovered.uniq
        state[file] = dependency_state(dependencies[file])
        processed
      end

      # Discover all sources before the first write. Recheck the complete
      # mapping on rebuilds, even when only one watched root changed.
      publish = lambda do |batch|
        emit_results(batch, :output, options, watched: dependencies)
        batch.each do |entry|
          @stdout.puts("#{entry[:file]} - Successfully compiled") if entry[:compiled].success?
        end
      end
      publish.call(files.map(&compile_file))
      @stdout.puts("Watching #{files.size} file(s)...")

      pending = []
      loop do
        sleep 0.5
        changed = files.select do |file|
          current = dependency_state(dependencies[file])
          next false if current == state[file]

          state[file] = current
          true
        end
        next if changed.empty?

        # Retry blocked roots only on an edit. Recompile them so a pending
        # result cannot overwrite a more recent change to a dependency.
        batch = (pending | changed).filter_map do |file|
          compile_file.call(file)
        rescue StandardError => e
          @stderr.puts("#{file} - Error while compiling file: #{e.message}")
          nil
        end
        begin
          publish.call(batch) unless batch.empty?
          pending.clear
        rescue CLIError, SystemCallError => e
          pending = batch.map { |entry| entry[:file] }
          @stderr.puts(e.message)
        end
      end
    end

    def dependency_state(paths)
      paths.to_h do |path|
        entry = File.lstat(path)
        target = entry.symlink? ? File.stat(path) : entry
        [path, [entry.ino, target.ino, target.mtime, target.size]]
      rescue SystemCallError
        [path, nil]
      end
    end

  end
end
