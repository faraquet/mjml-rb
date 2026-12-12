require "set"
require_relative "dependencies"
require_relative "parser"

module MjmlRb
  class Validator
    GLOBAL_ALLOWED_ATTRIBUTES = %w[css-class mj-class].freeze

    # CSS named colors plus the keywords accepted by MJML 5.4.1.
    NAMED_COLORS = Set.new(%w[
      aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue
      blueviolet brown burlywood cadetblue chartreuse chocolate coral cornflowerblue cornsilk
      crimson cyan darkblue darkcyan darkgoldenrod darkgray darkgreen darkgrey darkkhaki
      darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon darkseagreen
      darkslateblue darkslategray darkslategrey darkturquoise darkviolet deeppink deepskyblue
      dimgray dimgrey dodgerblue firebrick floralwhite forestgreen fuchsia gainsboro ghostwhite
      gold goldenrod gray green greenyellow grey honeydew hotpink indianred indigo inherit ivory
      khaki lavender lavenderblush lawngreen lemonchiffon lightblue lightcoral lightcyan
      lightgoldenrodyellow lightgray lightgreen lightgrey lightpink lightsalmon lightseagreen
      lightskyblue lightslategray lightslategrey lightsteelblue lightyellow lime limegreen linen
      magenta maroon mediumaquamarine mediumblue mediumorchid mediumpurple mediumseagreen
      mediumslateblue mediumspringgreen mediumturquoise mediumvioletred midnightblue mintcream
      mistyrose moccasin navajowhite navy oldlace olive olivedrab orange orangered orchid
      palegoldenrod palegreen paleturquoise palevioletred papayawhip peachpuff peru pink plum
      powderblue purple rebeccapurple red rosybrown royalblue saddlebrown salmon sandybrown
      seagreen seashell sienna silver skyblue slateblue slategray slategrey snow springgreen
      steelblue tan teal thistle tomato transparent turquoise violet wheat white whitesmoke
      yellow yellowgreen
    ]).freeze
    RGB_CHANNELS = /\d{1,3},\s*\d{1,3},\s*\d{1,3}/

    def initialize(parser: Parser.new)
      @parser = parser
    end

    def validate(mjml_or_ast, options = {})
      options = Options::DEFAULTS.merge(Options.normalize(options))
      parsed = if mjml_or_ast.is_a?(Parser::ParseResult)
                 mjml_or_ast
               elsif mjml_or_ast.is_a?(Nokogiri::XML::Node)
                 Parser::ParseResult.new(ast: mjml_or_ast, diagnostics: [])
               else
                 @parser.parse_result(mjml_or_ast, options)
               end
      root = parsed.ast
      unless root&.tag_name == "mjml"
        return { errors: [error("Root element must be <mjml>", tag_name: root&.tag_name)], warnings: [] }
      end

      issues = parsed.diagnostics.dup
      return classify_issues(issues, options) if options[:validation_level].to_s == "skip"
      issues << error("Missing <mj-body>", tag_name: "mjml") unless root.element_children.any? { |c| c.tag_name == "mj-body" }
      walk(root, issues)
      classify_issues(issues, options)
    rescue Parser::ParseError => e
      { errors: [error(e.message, line: e.line, file: e.file)], warnings: [] }
    end

    private

    # In "soft" mode validation issues are non-blocking warnings;
    # in "strict" mode they are blocking errors.
    def classify_issues(issues, options)
      level = options.fetch(:validation_level, "soft").to_s
      if level == "strict"
        { errors: issues, warnings: [] }
      else
        { errors: [], warnings: issues }
      end
    end

    def walk(node, errors)
      return unless node.element?

      validate_known_tag(node, errors)
      validate_allowed_children(node, errors)
      validate_supported_attributes(node, errors)
      validate_attribute_types(node, errors)

      return if MjmlRb.component_registry.ending_tags.include?(node.tag_name)

      node.element_children.each { |child| walk(child, errors) }
    end

    def validate_known_tag(node, errors)
      return if known_tag?(node.tag_name)

      errors << error(
        "Element <#{node.tag_name}> doesn't exist or is not registered",
        tag_name: node.tag_name, line: node.line, file: node.file
      )
    end

    def validate_allowed_children(node, errors)
      # Ending-tag components treat content as raw HTML; the XML parser still
      # parses children structurally, so skip child validation for those tags.
      return if MjmlRb.component_registry.ending_tags.include?(node.tag_name)

      allowed = MjmlRb.component_registry.dependency_rules[node.tag_name]
      return unless allowed

      node.element_children.each do |child|
        next if allowed_child?(child.tag_name, allowed)

        errors << error(
          "Element <#{child.tag_name}> is not allowed inside <#{node.tag_name}>",
          tag_name: child.tag_name, line: child.line, file: child.file
        )
      end
    end

    def validate_supported_attributes(node, errors)
      allowed_attributes = allowed_attributes_for(node.tag_name)
      return if node.tag_name == "mjml" || node.parent&.name == "mj-attributes"

      string_attrs(node).each_key do |attribute_name|
        next if allowed_attributes.key?(attribute_name)
        next if GLOBAL_ALLOWED_ATTRIBUTES.include?(attribute_name)

        errors << error("Attribute `#{attribute_name}` is not allowed for <#{node.tag_name}>",
                        tag_name: node.tag_name, line: node.line, file: node.file)
      end
    end

    def validate_attribute_types(node, errors)
      allowed_attributes = allowed_attributes_for(node.tag_name)
      return if allowed_attributes.empty?

      string_attrs(node).each do |attribute_name, attribute_value|
        next if GLOBAL_ALLOWED_ATTRIBUTES.include?(attribute_name)

        expected_type = allowed_attributes[attribute_name]
        next unless expected_type
        next if valid_attribute_value?(attribute_value, expected_type)

        errors << error(
          "Attribute `#{attribute_name}` on <#{node.tag_name}> has invalid value `#{attribute_value}` for type `#{expected_type}`",
          tag_name: node.tag_name, line: node.line, file: node.file
        )
      end
    end

    def allowed_attributes_for(tag_name)
      component_class = component_class_for_tag(tag_name)
      return {} unless component_class

      if component_class.respond_to?(:allowed_attributes_for)
        component_class.allowed_attributes_for(tag_name)
      else
        component_class.allowed_attributes
      end
    end

    def component_class_for_tag(tag_name)
      MjmlRb.component_registry.component_class_for_tag(tag_name)
    end

    def known_tag?(tag_name)
      tag_name == "mjml" || !component_class_for_tag(tag_name).nil?
    end

    def valid_attribute_value?(value, expected_type)
      return true if value.nil?

      case expected_type
      when "string"
        true
      when "boolean"
        %w[true false].include?(value)
      when "integer"
        value.match?(/\A-?\d+\z/)
      when "color"
        color?(value)
      when /\Aenum\((.+)\)\z/
        Regexp.last_match(1).split(",").map(&:strip).include?(value)
      when /\Aunit(WithNegative)?\(([^)]+)\)(?:\{(\d+),(\d+)\})?\z/
        signed, allowed, min, max = Regexp.last_match.captures
        units = allowed.split(",", -1).map(&:strip)
        parts = value.strip.split(/\s+/)
        parts.size.between?((min || 1).to_i, (max || 1).to_i) &&
          parts.all? { |part| unit_value?(part, units, allow_negative: !signed.nil?) }
      else
        true
      end
    end

    def color?(value)
      value.match?(/\A#(?:[0-9a-f]{3}){1,2}\z/i) ||
        value.match?(/\Argb\(#{RGB_CHANNELS}\)\z/i) ||
        value.match?(/\Argba\(#{RGB_CHANNELS},\s*\d(?:\.\d{1,3})?\)\z/i) ||
        NAMED_COLORS.include?(value)
    end

    def unit_value?(value, units, allow_negative:)
      return true if value.match?(/\A0(?:\.0+)?\z/)
      return units.include?("auto") if value == "auto"
      return false if !allow_negative && value.start_with?("-")

      match = /\A-?(?:\d+(?:\.\d+)?|\.\d+)([a-z]*|%)\z/.match(value)
      match && match[1] != "auto" && units.include?(match[1])
    end

    def allowed_child?(tag_name, allowed_patterns)
      allowed_patterns.any? do |pattern|
        case pattern
        when Regexp then pattern.match?(tag_name)
        else pattern == tag_name
        end
      end
    end

    INTERNAL_ATTRIBUTES = %w[data-mjml-file data-mjml-line data-mjml-ending-tag data-mjml-raw].freeze

    def string_attrs(node)
      result = {}
      node.attributes.each do |name, attr|
        next if INTERNAL_ATTRIBUTES.include?(name)
        result[name] = attr.respond_to?(:value) ? attr.value : attr.to_s
      end
      result
    end

    def error(message, line: nil, tag_name: nil, file: nil)
      location = [
        ("line #{line}" if line),
        ("in #{file}" if file)
      ].compact.join(", ")

      {
        line: line,
        file: file,
        message: message,
        tag_name: tag_name,
        formatted_message: location.empty? ? message : "#{message} (#{location})"
      }
    end
  end
end
