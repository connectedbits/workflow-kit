# frozen_string_literal: true

module FEEL
  module Builtins
    # 10.3.4.4 List functions
    define("list contains", :list, :any) { |list, element| list.include?(element) }
    define("count", :list, &:size)
    list_or_varargs("min") { |list| compare_all(list, &:min) }
    list_or_varargs("max") { |list| compare_all(list, &:max) }
    list_or_varargs("sum") do |list|
      next nil if list.empty? || !numbers?(list)

      list.reduce { |total, n| Number.add(total, n) }
    end
    list_or_varargs("mean") do |list|
      next nil if list.empty? || !numbers?(list)

      Number.divide(list.reduce { |total, n| Number.add(total, n) }, list.size)
    end
    list_or_varargs("all") { |list| Logic.all(list) }
    list_or_varargs("any") { |list| Logic.any(list) }
    define("sublist", :list, :number, [:opt, :number]) { |list, start, length = nil| slice(list, start, length) }
    define("append", :list, [:rest, :any]) { |list, *items| list + items }
    define("append", :list) { |list| list }
    define("concatenate", [:rest, :list]) { |*lists| lists.flatten(1) }
    define("insert before", :list, :number, :any) do |list, position, item|
      at = index(position, list.size)
      at && list.dup.insert(at, item)
    end
    define("remove", :list, :number) do |list, position|
      at = index(position, list.size)
      next nil unless at

      list.dup.tap { |copy| copy.delete_at(at) }
    end
    define("list replace", :list, :function, :any) do |list, match, item|
      matched = list.map { |existing| match.call(existing, item) }
      next nil unless matched.all? { |result| [true, false].include?(result) }

      list.zip(matched).map { |existing, replace| replace ? item : existing }
    end
    define("list replace", :list, :number, :any) do |list, position, item|
      at = index(position, list.size)
      at && list.dup.tap { |copy| copy[at] = item }
    end
    define("reverse", :list, &:reverse)
    define("index of", :list, :any) do |list, match|
      list.each_index.select { |i| list[i] == match }.map { |i| i + 1 }
    end
    define("union", [:rest, :list]) { |*lists| lists.flatten(1).uniq }
    define("distinct values", :list, &:uniq)
    # Not in the spec: the items that appear more than once.
    define("duplicate values", :list) { |list| list.select { |item| list.count(item) > 1 }.uniq }
    define("flatten", :list, &:flatten)
    list_or_varargs("product") do |list|
      next nil if list.empty? || !numbers?(list)

      list.reduce { |total, n| Number.multiply(total, n) }
    end
    list_or_varargs("median") do |list|
      next nil if list.empty? || !numbers?(list)

      sorted = list.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : Number.divide(Number.add(sorted[middle - 1], sorted[middle]), 2)
    end
    list_or_varargs("stddev") do |list|
      next nil if list.size < 2 || !numbers?(list)

      numbers = list.map { |n| big(n) }
      digits = Number::PRECISION + 5
      mean = numbers.sum.div(numbers.size, digits)
      variance = numbers.sum { |n| (n - mean)**2 }.div(numbers.size - 1, digits)
      Number.result(variance.sqrt(Number::PRECISION + 5))
    end
    list_or_varargs("mode") do |list|
      next nil unless numbers?(list)
      next [] if list.empty?

      counts = list.tally
      most = counts.values.max
      counts.select { |_, count| count == most }.keys.sort
    end

    # 10.3.4.9 Sort
    define("sort", :list, [:opt, :function]) do |list, precedes = nil|
      next list.sort unless precedes

      list.sort do |a, b|
        if precedes.call(a, b) == true then -1
        elsif precedes.call(b, a) == true then 1
        else 0
        end
      end
    end
  end
end
