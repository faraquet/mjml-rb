require "json"
require_relative "options"

module MjmlRb
  class ConfigFile
    DEFAULT_NAME = ".mjmlconfig"
    NAMES = [DEFAULT_NAME, ".mjmlrc", ".mjmlconfig.js"].freeze

    class ConfigError < StandardError
      attr_reader :path

      def initialize(message, path:)
        @path = path
        super(message)
      end
    end

    # Only caller-supplied flags can opt into project settings or code.
    # Consume them here so a CLI batch never reloads config for each file.
    def self.resolve(explicit)
      options = explicit[:use_mjml_config_options]
      packages = explicit[:load_mjml_packages]
      return explicit unless options || packages

      config = load(explicit[:mjml_config_path] || Dir.pwd, read_options: options, load_packages: packages)
      Options.merge(config.fetch(:options, {}), explicit).except(:use_mjml_config_options, :load_mjml_packages)
    end

    def self.load(location = Dir.pwd, read_options: true, load_packages: false)
      path = if File.directory?(location)
               NAMES.map { |name| File.join(location, name) }.find { |candidate| File.file?(candidate) }
             else
               location
             end
      return {} unless path
      if path.end_with?(".js")
        raise ConfigError.new("JavaScript MJML configuration is unsupported; use JSON and register Ruby components", path: path)
      end

      raw = JSON.parse(File.read(path))
      raise ArgumentError, "Configuration root must be an object" unless raw.is_a?(Hash)
      config = {}
      if read_options && raw.key?("options")
        raise ArgumentError, "Configuration options must be an object" unless raw["options"].is_a?(Hash)

        config[:options] = Options.normalize(raw["options"]).except(:load_mjml_packages, :use_mjml_config_options)
      end
      if load_packages == true && raw.key?("packages")
        packages = raw["packages"]
        unless packages.is_a?(Array) && packages.all? { |name| name.is_a?(String) && name.end_with?(".rb") }
          raise ArgumentError, "Configuration packages must be an array of Ruby .rb component files"
        end

        packages.each { |package| require File.expand_path(package, File.dirname(path)) }
        config[:packages_loaded] = packages
      end
      config
    rescue JSON::ParserError => e
      raise ConfigError.new("Failed to parse #{path}: #{e.message}", path: path)
    rescue ArgumentError, SystemCallError, LoadError => e
      raise ConfigError.new("Failed to load #{path}: #{e.message}", path: path)
    end
  end
end
