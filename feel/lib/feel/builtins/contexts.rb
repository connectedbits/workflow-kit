# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.10 Context functions
    define("get value", :context, :string) { |context, key| context[context_key(context, key)] }
    define("get entries", :context) do |context|
      context.map { |key, value| { "key" => key.to_s, "value" => value } }
    end
    define("context", :list) do |entries|
      next nil unless entries.all? { |entry| entry.is_a?(Hash) }

      pairs = entries.map do |entry|
        key = entry[context_key(entry, "key")]
        value_key = context_key(entry, "value")
        [key, entry[value_key]] if key.is_a?(String) && entry.key?(value_key)
      end
      next nil if pairs.include?(nil) || pairs.map(&:first).uniq.size < pairs.size

      pairs.to_h
    end
    define("context put", :context, :string, :any) { |context, key, value| context_put(context, [key], value) }
    define("context put", :context, :list, :any) do |context, keys, value|
      keys.all? { |key| key.is_a?(String) } ? context_put(context, keys, value) : nil
    end
    list_or_varargs("context merge") do |contexts|
      next nil unless contexts.all? { |context| context.is_a?(Hash) }

      contexts.reduce({}) { |merged, context| merged.merge(context) }
    end
  end
end
