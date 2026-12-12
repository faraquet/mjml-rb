require 'benchmark'
require 'mjml-rb'
def template(count)
  section = '<mj-section><mj-column><mj-text>Hello <b>world</b></mj-text><mj-image src="image.png"/></mj-column></mj-section>'
  "<mjml><mj-body>#{section * count}</mj-body></mjml>"
end

# ruby -Ilib benchmark/compile.rb --format
if ARGV.include?("--format")
  options = MjmlRb::Options::DEFAULTS.merge(beautify: true)
  [100, 200, 400, 800].each do |count|
    ast = MjmlRb::Parser.new.parse(template(count), options)
    html = MjmlRb::Renderer.new.render(ast, options)
    formatter = MjmlRb::Formatter.new(options)
    2.times { formatter.format(html) }
    times = 5.times.map { Benchmark.realtime { formatter.format(html) } }
    puts "sections=#{count} bytes=#{html.bytesize} median_ms/format=#{(times.sort[2] * 1000).round(2)}"
  end
  exit
end

compiler = MjmlRb::Compiler.new
[1, 30].each do |count|
  source = template(count)
  3.times { compiler.compile(source) }
  GC.start
  before = GC.stat(:total_allocated_objects)
  iterations = count == 1 ? 300 : 30
  elapsed = Benchmark.realtime do
    iterations.times do
      result = compiler.compile(source)
      abort result.errors.inspect unless result.errors.empty?
    end
  end
  puts "sections=#{count} ms/compile=#{(elapsed * 1000 / iterations).round(2)} allocations/compile=#{(GC.stat(:total_allocated_objects) - before) / iterations}"
end
