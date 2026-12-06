# frozen_string_literal: true

# DMN with no ActiveSupport loaded (see ../../test/without_active_support.rb).
def check(actual, expected)
  raise "expected #{expected.inspect}, got #{actual.inspect}" unless actual == expected
end

xml = File.read(File.expand_path("fixtures/files/test.dmn", __dir__))
variables = { input: { category: "E", reference_date: Date.new(2018, 1, 4), test_date: Date.new(2018, 1, 3) } }
check(DMN.decide("primary_decision", definitions_xml: xml, variables: variables), { "output" => { "score" => 50 } })
check(DMN.evaluate("a + 1", variables: { a: 1 }), 2)
check(DMN.test(3, "<= 10"), true)
