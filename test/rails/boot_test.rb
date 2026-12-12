require "minitest/autorun"
require "tmpdir"
require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require_relative "../../lib/mjml-rb"

# Run in a fresh process. The ordinary unit suite stubs ActionView.
class RailsBootTest < Minitest::Test
  class Application < Rails::Application
    config.eager_load = false
    config.mjml_rb.compiler_options = {validation_level: "strict", lang: "fr"}
  end

  def test_railtie_registers_the_handler_and_applies_compiler_options
    Dir.mktmpdir do |root|
      Application.config.root = root
      Application.initialize!
      assert_instance_of MjmlRb::TemplateHandler, ActionView::Template.registered_template_handler(:mjml)

      File.write(File.join(root, "welcome.html.mjml"), <<~MJML)
        <mjml><mj-body><mj-section><mj-column>
          <mj-text>Bonjour</mj-text>
        </mj-column></mj-section></mj-body></mjml>
      MJML
      view = ActionView::Base.with_empty_template_cache.with_view_paths(root)
      document = Nokogiri::HTML5(view.render(template: "welcome"))
      assert_equal "fr", document.at_css("html")["lang"]
      assert_includes document.at_css("body").text, "Bonjour"
    end
  end
end
