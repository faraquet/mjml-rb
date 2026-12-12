require "nokogiri"

module MjmlRb
  module NodeCompat
    # A caller can supply an already parsed MJML tree. Nokogiri document
    # decorators only apply to nodes instantiated after registration.
    def self.decorate_tree(root)
      return if root.is_a?(self)

      root.traverse { |node| node.extend(self) }
    end

    def tag_name
      name
    end

    def line
      element? && self["data-mjml-line"] ? self["data-mjml-line"].to_i : super
    end

    def file
      self["data-mjml-file"]
    end
  end
end
