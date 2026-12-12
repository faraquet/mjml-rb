require "minitest/autorun"

require_relative "../lib/mjml-rb"

class TableTest < Minitest::Test
  FIXTURES_DIR = File.join(__dir__, "fixtures/table")

  def compile(mjml, validation_level: "strict")
    MjmlRb::Compiler.new(validation_level: validation_level).compile(mjml)
  end

  def expected(name)
    File.read(File.join(FIXTURES_DIR, "#{name}.html"))
  end

  def test_table_styles_keep_complete_values_and_priority
    data = "url(data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==)"
    result = compile(<<~MJML)
      <mjml><mj-body><mj-section><mj-column><mj-table>
        <tr><td id="price" style="background-image:#{data};color:red!important;color:blue;width:60px !important;width:80px;text-align:right">
          <a href="/" style="font-family:'Open; Sans';color:red">Detail</a>
          <span style="background-image:url('https://example.org/ad;lang=en.png');color:blue">Offer</span>
        </td></tr>
      </mj-table></mj-column></mj-section></mj-body></mjml>
    MJML
    assert_empty result.errors
    cell = Nokogiri::HTML5(result.html).at_css("#price")
    assert_includes cell["style"], data
    assert_includes cell["style"], "color: red!important; color: blue"
    assert_includes cell["style"], "font-family: inherit"
    assert_equal "60", cell["width"]
    assert_equal "right", cell["align"]
    assert_equal "font-family: 'Open; Sans'; color: red", cell.at_css("a")["style"]
    assert_equal "background-image:url('https://example.org/ad;lang=en.png');color:blue", cell.at_css("span")["style"]
  end

  def test_formatting_preserves_spaces_and_adjacency_inside_table_cells
    source = <<~MJML
      <mjml><mj-head><mj-style inline="inline">.words i { color: red }</mj-style></mj-head>
        <mj-body><mj-section><mj-column>
          <mj-table><tr>
            <th class="words"><b>Hello</b> <i>world</i></th>
            <td class="words"><b>Hello</b><i>world</i></td>
          </tr></mj-table>
        </mj-column></mj-section></mj-body>
      </mjml>
    MJML
    [true, false].product([true, false]).each do |beautify, minify|
      result = MjmlRb::Compiler.new(beautify: beautify, minify: minify).compile(source)
      assert_empty result.errors
      cells = Nokogiri::HTML5(result.html).css(".words")
      assert_equal ["Hello world", "Helloworld"], cells.map(&:text)
      assert_includes cells.first.at_css("i")["style"], "red"
      refute_includes result.html, "mjml-rb:raw-"
    end
  end

  def test_empty_elements_do_not_capture_the_following_cell_content
    ["", '<mj-style inline="inline">.price a { color: blue }</mj-style>'].each do |style|
      result = compile(<<~MJML)
        <mjml><mj-head>#{style}</mj-head><mj-body><mj-section><mj-column>
          <mj-table><tr><td class="price"><a href="/offer"></a>Price<b></b>USD<span></span>10<br/><img src="logo.png"/><a href="/info">Info</a></td></tr></mj-table>
        </mj-column></mj-section></mj-body></mjml>
      MJML

      assert_empty result.errors
      cell = Nokogiri::HTML5(result.html).at_css("td.price")
      assert_equal ["", "Info"], cell.css("a").map(&:text)
      assert_equal "Price", cell.at_css("a").next_sibling.text
      assert_equal ["", ""], cell.css("b, span").map(&:text)
      assert_equal %w[a b span br img a], cell.element_children.map(&:name)
      refute_match(%r{</(?:br|img)>}, result.html)
    end
  end

  def test_table_preserves_cellspacing_and_uses_separate_border_collapse
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-table border="1px solid #000" width="auto" cellpadding="20" cellspacing="10" css-class="my-table">
                <tr style="border-bottom:1px solid #000;text-align:left;">
                  <th style="background:#ddd;">Year</th>
                  <th style="background:#ddd;">Language</th>
                  <th style="background:#ddd;">Inspired from</th>
                </tr>
                <tr>
                  <td style="background:#ddd;">1995</td>
                  <td style="background:#ddd;">PHP</td>
                  <td style="background:#ddd;">C, Shell Unix</td>
                </tr>
              </mj-table>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("cellspacing")
  end

  def test_table_width_matches_upstream_cases
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-wrapper>
            <mj-section>
              <mj-column>
                <mj-table css-class="table">
                  <tr><th>Default Width</th><td>100%</td></tr>
                </mj-table>
              </mj-column>
            </mj-section>
            <mj-section>
              <mj-column>
                <mj-table width="500px" css-class="table">
                  <tr><th>Pixel Width</th><td>500px</td></tr>
                </mj-table>
              </mj-column>
            </mj-section>
            <mj-section>
              <mj-column>
                <mj-table width="80%" css-class="table">
                  <tr><th>Percentage Width</th><td>80%</td></tr>
                </mj-table>
              </mj-column>
            </mj-section>
            <mj-section>
              <mj-column>
                <mj-table width="auto" css-class="table">
                  <tr><th>Auto Width</th><td>Auto</td></tr>
                </mj-table>
              </mj-column>
            </mj-section>
          </mj-wrapper>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("width")
  end

  def test_table_supports_font_weight_in_strict_mode
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-table css-class="report-table" font-weight="700" table-layout="fixed">
                <tr>
                  <td>Cell</td>
                </tr>
              </mj-table>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("font_weight")
  end

  def test_mj_table_allows_tr_children_in_strict_mode
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-table>
                <tr><td>A</td></tr>
                <tr><td>B</td></tr>
              </mj-table>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("tr_children")
  end

  def test_mj_table_normalizes_raw_html_table_children
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-table padding="0" css-class="padding--none--this">
                <tr>
                  <td style="direction: ltr">
                    <table>
                      <tr>
                        <td style="width: 60px; padding-right: 10px;">A</td>
                        <td style="vertical-align: middle; font-size: 15px;">B</td>
                      </tr>
                    </table>
                  </td>
                  <td style="text-align: right">C</td>
                </tr>
              </mj-table>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("nested_html")
  end

  def test_mj_table_normalization_preserves_nested_links_with_inherited_font_family
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-table css-class="link-table">
                <tr>
                  <td>
                    <a href="https://example.com" style="color: #cc0000;">Link</a>
                  </td>
                </tr>
              </mj-table>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("nested_links")
  end

  def test_mj_table_preserves_escaped_text_alongside_real_html
    inline_style = '<mj-style inline="inline">.example { color: red; }</mj-style>'
    ["", inline_style].each do |style|
      result = compile(<<~MJML)
        <mjml>
          <mj-head>#{style}</mj-head>
          <mj-body>
            <mj-section>
              <mj-column>
                <mj-table>
                  <tr><td class="example">Use &lt;b&gt;literal&lt;/b&gt; and <b>real &amp; bold</b><!--note--></td></tr>
                </mj-table>
              </mj-column>
            </mj-section>
          </mj-body>
        </mjml>
      MJML

      assert_empty result.errors
      cell = Nokogiri::HTML(result.html).at_css("td.example")
      assert_equal "Use <b>literal</b> and real & bold", cell.text
      assert_equal ["real & bold"], cell.css("b").map(&:text)
      assert_equal ["note"], cell.xpath("./comment()").map(&:content)
      assert_includes cell["style"], "color: red" unless style.empty?
    end
  end

  def test_mj_table_preserves_significant_spaces_between_inline_html_elements
    result = compile(<<~MJML)
      <mjml>
        <mj-body>
          <mj-section>
            <mj-column>
              <mj-table>
                <tr>
                  <td>
                    <p>As a <img src="x.png" width="30" style="width: 30px;" /> <strong>PLATINUM</strong> member</p>
                  </td>
                </tr>
              </mj-table>
            </mj-column>
          </mj-section>
        </mj-body>
      </mjml>
    MJML

    assert_empty(result.errors)
    assert_includes result.html, expected("inline_spaces")
  end
end
