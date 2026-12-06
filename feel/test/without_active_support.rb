# frozen_string_literal: true

# FEEL with no ActiveSupport loaded (see ../../test/without_active_support.rb).
def check(text, expected, variables = {})
  actual = FEEL.evaluate(text, variables: variables)
  raise "#{text}: expected #{expected.inspect}, got #{actual.inspect}" unless actual == expected
end
check("1 + 2", 3)
check('date("2024-01-31") + duration("P1D")', Date.new(2024, 2, 1))
check('duration("PT6H")', FEEL::Duration.parse("PT6H"))
check('@"2020-01-01T10:00:00@Europe/Paris".timezone', "Europe/Paris")
check('date and time("2020-01-01T10:00:00+02:00") - date and time("2020-01-01T09:00:00+02:00")', FEEL::Duration.parse("PT1H"))
check("x.y + 1", 3, { x: { y: 2 } })
check("x.y + 1", 3, { "x" => { "y" => 2 } })
check("{a: 1}.a", 1)
check('upper case("a")', "A")
check("t + duration(\"PT1H\")", FEEL::DateAndTime.parse("2020-01-01T11:00:00+02:00"), { t: Time.new(2020, 1, 1, 10, 0, 0, "+02:00") })
zoned = FEEL.evaluate('@"2020-07-01T10:00:00@Europe/Paris"').to_time
check("t.timezone", "Europe/Paris", { t: zoned })
raise "now" unless FEEL.evaluate("now()").is_a?(FEEL::DateAndTime)
FEEL.config.functions = { twice: ->(x) { x * 2 }, "half" => ->(x) { x / 2 } }
check("twice(3) + half(4)", 8)
raise "test" unless FEEL.test(3, "<= 10, > 50")
raise "free" unless FEEL::LiteralExpression.new(text: "a + f(b)").free_variables == %w[a b]
begin
  FEEL.evaluate("@\"P1D\"").to_active_support
  raise "to_active_support should need ActiveSupport"
rescue NotImplementedError
  nil # as it should
end
