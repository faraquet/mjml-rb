require "minitest/autorun"

require_relative "../lib/mjml-rb"

class MJMLAttributesTest < Minitest::Test
  FIXTURES_DIR = File.join(__dir__, "fixtures/attributes")

  def compile(mjml)
    MjmlRb::Compiler.new(validation_level: "strict").compile(mjml)
  end

  def expected(name)
    File.read(File.join(FIXTURES_DIR, "#{name}.html"))
  end

  def test_multiple_mj_classes_preserve_css_classes_in_order_for_inline_styles
    result = compile(<<~MJML)
      <mjml>
        <mj-head>
          <mj-attributes>
            <mj-class name="title" css-class="headline" color="#123456" />
            <mj-class name="accent" css-class="highlight" color="#654321" />
          </mj-attributes>
          <mj-style inline="inline">.headline div { text-transform: uppercase; }</mj-style>
        </mj-head>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-text mj-class="title accent">Combined</mj-text>
              <mj-text mj-class="title accent" css-class="custom">Override</mj-text>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty result.errors
    doc = Nokogiri::HTML(result.html)
    combined = doc.at_xpath("//td/div[text()='Combined']")
    assert_equal "headline highlight", combined.parent["class"]
    assert_match(/text-transform:\s*uppercase/, combined["style"])
    assert_match(/color:\s*#654321/, combined["style"])
    assert_equal "custom", doc.at_xpath("//td/div[text()='Override']").parent["class"]
  end

  def test_mj_attributes_supports_nested_mj_class_defaults_for_descendants
    result = compile(<<~MJML)
      <mjml>
        <mj-head>
          <mj-attributes>
            <mj-class name="promo" css-class="promo-root">
              <mj-text color="#ff0000" font-size="20px" />
            </mj-class>
          </mj-attributes>
        </mj-head>
        <mj-body>
          <mj-section mj-class="promo">
            <mj-column>
              <mj-text>Promo text</mj-text>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("nested_mj_class")
  end

  def test_mj_attributes_uses_nearest_mj_class_for_descendant_defaults
    result = compile(<<~MJML)
      <mjml>
        <mj-head>
          <mj-attributes>
            <mj-class name="outer">
              <mj-text color="#ff0000" />
            </mj-class>
            <mj-class name="inner">
              <mj-text color="#0000ff" />
            </mj-class>
          </mj-attributes>
        </mj-head>
        <mj-body>
          <mj-section mj-class="outer">
            <mj-column mj-class="inner">
              <mj-text>Nested text</mj-text>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("nearest_mj_class")
  end
end
