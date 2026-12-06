# frozen_string_literal: true

module FEEL
  # The parameter names of functions, to bind named arguments
  # (`substring(string: "foobar", start position: 3)`) to positions.
  module Parameters
    # The built-in functions' parameter names, from the tables of DMN 1.5
    # section 10.3.4. A function with several signatures, like
    # `date(from)` and `date(year, month, day)`, lists each; `?` marks an
    # optional parameter. Functions with a variable number of arguments
    # (`append(list, item...)`, `min(c1,..., cN)`) take only positional ones,
    # except the forms that take a list.
    BUILTINS = {
      # 10.3.4.1 Conversion functions
      "date"                      => [%w[from], %w[year month day]],
      "date and time"             => [%w[from], %w[date time]],
      "time"                      => [%w[from], %w[hour minute second offset?]],
      "number"                    => [["from", "grouping separator?", "decimal separator?"]],
      "string"                    => [%w[from]],
      "duration"                  => [%w[from]],
      "years and months duration" => [%w[from to]],
      "range"                     => [%w[from]],
      # 10.3.4.2 Boolean function
      "not"                       => [%w[negand]],
      # 10.3.4.3 String functions
      "substring"                 => [["string", "start position", "length?"]],
      "string length"             => [%w[string]],
      "upper case"                => [%w[string]],
      "lower case"                => [%w[string]],
      "substring before"          => [%w[string match]],
      "substring after"           => [%w[string match]],
      "replace"                   => [%w[input pattern replacement flags?]],
      "contains"                  => [%w[string match]],
      "starts with"               => [%w[string match]],
      "ends with"                 => [%w[string match]],
      "matches"                   => [%w[input pattern flags?]],
      "split"                     => [%w[string delimiter]],
      "strip"                     => [%w[string]],
      "string join"               => [%w[list delimiter?]],
      # 10.3.4.4 List functions
      "list contains"             => [%w[list element]],
      "count"                     => [%w[list]],
      "min"                       => [%w[list]],
      "max"                       => [%w[list]],
      "sum"                       => [%w[list]],
      "mean"                      => [%w[list]],
      "all"                       => [%w[list]],
      "any"                       => [%w[list]],
      "sublist"                   => [["list", "start position", "length?"]],
      "insert before"             => [%w[list position newItem]],
      "remove"                    => [%w[list position]],
      "list replace"              => [%w[list position newItem], %w[list match newItem]],
      "reverse"                   => [%w[list]],
      "index of"                  => [%w[list match]],
      "distinct values"           => [%w[list]],
      "flatten"                   => [%w[list]],
      "product"                   => [%w[list]],
      "median"                    => [%w[list]],
      "stddev"                    => [%w[list]],
      "mode"                      => [%w[list]],
      # 10.3.4.5 Numeric functions
      "decimal"                   => [%w[n scale]],
      "floor"                     => [%w[n scale?]],
      "ceiling"                   => [%w[n scale?]],
      "round up"                  => [%w[n scale?]],
      "round down"                => [%w[n scale?]],
      "round half up"             => [%w[n scale]],
      "round half down"           => [%w[n scale]],
      "abs"                       => [%w[n]],
      "modulo"                    => [%w[dividend divisor]],
      "sqrt"                      => [%w[number]],
      "log"                       => [%w[number]],
      "exp"                       => [%w[number]],
      "odd"                       => [%w[number]],
      "even"                      => [%w[number]],
      # 10.3.4.6 Date and time functions
      "is"                        => [%w[value1? value2?]],
      # 10.3.4.7 Range functions
      "before"                    => [%w[point1 point2], %w[point range], %w[range point], %w[range1 range2]],
      "after"                     => [%w[point1 point2], %w[point range], %w[range point], %w[range1 range2]],
      "meets"                     => [%w[range1 range2]],
      "met by"                    => [%w[range1 range2]],
      "overlaps"                  => [%w[range1 range2]],
      "overlaps before"           => [%w[range1 range2]],
      "overlaps after"            => [%w[range1 range2]],
      "finishes"                  => [%w[point range], %w[range1 range2]],
      "finished by"               => [%w[range point], %w[range1 range2]],
      "includes"                  => [%w[range point], %w[range1 range2]],
      "during"                    => [%w[point range], %w[range1 range2]],
      "starts"                    => [%w[point range], %w[range1 range2]],
      "started by"                => [%w[range point], %w[range1 range2]],
      "coincides"                 => [%w[point1 point2], %w[range1 range2]],
      # 10.3.4.8 Temporal built-in functions
      "day of year"               => [%w[date]],
      "day of week"               => [%w[date]],
      "month of year"             => [%w[date]],
      "week of year"              => [%w[date]],
      # 10.3.4.9 Sort
      "sort"                      => [%w[list precedes?]],
      # 10.3.4.10 Context functions
      "get value"                 => [%w[m key]],
      "get entries"               => [%w[m]],
      "context"                   => [%w[entries]],
      "context put"               => [%w[context key value], %w[context keys value]],
      "context merge"             => [%w[contexts]],
    }.freeze

    module_function

    # The signatures of a function: the built-in's from BUILTINS, or from its
    # own overloads; otherwise those of the Ruby callable, its names read with
    # `_` as a space.
    def signatures(name, function)
      return BUILTINS[name] if function.respond_to?(:feel_builtin?) && BUILTINS.key?(name)
      return function.feel_signatures if function.respond_to?(:feel_signatures)

      ruby = function.respond_to?(:feel_parameters) ? function.feel_parameters : function.parameters
      names = ruby.filter_map do |kind, parameter|
        case kind
        when :req then parameter.to_s.tr("_", " ")
        when :opt then "#{parameter.to_s.tr("_", " ")}?"
        end
      end
      [names]
    end

    # The positional arguments for named ones (a Hash of name to value), by
    # the first signature that has every name given and is given every
    # required one; nil when none fits. Optional arguments left out at the
    # end are left out, so the function sees its own defaults.
    def bind(signatures, named)
      match(signatures, named)&.last
    end

    # The signature that fits (its parameter names, without `?`) and the
    # positional arguments for it, as #bind; nil when none fits.
    def match(signatures, named)
      named = named.transform_keys { |key| normalize(key) }
      signatures.each do |signature|
        names = signature.map { |parameter| normalize(parameter.delete_suffix("?")) }
        required = signature.reject { |parameter| parameter.end_with?("?") }.map { |parameter| normalize(parameter) }
        next unless (named.keys - names).empty? && (required - named.keys).empty?

        last = names.rindex { |parameter| named.key?(parameter) } || -1
        return [names, names[0..last].map { |parameter| named[parameter] }]
      end
      nil
    end

    # Calls a function with named arguments. A built-in takes them by the
    # signature they bound to: `context put(key: ["y", "a"])` is the `key`
    # form, which wants a string, not the `keys` one (DMN TCK 1146).
    def call(function, signatures, named)
      signature, args = match(signatures, named)
      return nil if args.nil?

      function.respond_to?(:call_as) ? function.call_as(signature, *args) : function.call(*args)
    end

    def normalize(name)
      name.to_s.strip.gsub(/\s+/, " ")
    end
  end
end
