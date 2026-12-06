# frozen_string_literal: true

require "test_helper"

module FEEL
  describe "context literals" do
    it "should let later entries see earlier ones" do
      _(FEEL.evaluate("{a: 1, b: a + 1}")).must_equal({ "a" => 1, "b" => 2 })
    end

    # DMN TCK 0057-feel-context.
    it "should be null when a key is given twice" do
      _(FEEL.evaluate('{foo: "bar", foo: "baz"}')).must_be_nil
      _(FEEL.evaluate('{foo: "bar", "foo": "baz"}')).must_be_nil
    end
  end
end
