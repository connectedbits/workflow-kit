# frozen_string_literal: true

module FEEL
  # A FEEL range value (DMN 1.5 section 10.3.2.7): an interval such as
  # `[1..10]` or `(1..10]`, or a comparison with one endpoint such as `< 10`,
  # whose other endpoint is undefined (Table 42). Ranges are values: they can
  # be compared with `=`, kept in lists, and have the properties `start`,
  # `end`, `start included` and `end included`.
  #
  # A range is also a unary test: `call(value)` says whether the value is in
  # it, three-valued like a comparison.
  class Range
    OPERATORS = ["<", "<=", ">", ">=", "=", "!="].freeze

    attr_reader :start, :end, :start_included, :end_included, :operator

    def initialize(start, finish, start_included, end_included, operator: nil)
      @start = start
      @end = finish
      @start_included = start_included
      @end_included = end_included
      # Remembered, so `< 10` and `(null..10)` aren't equal (DMN TCK
      # 0068-feel-equality).
      @operator = operator
      freeze
    end

    # The range for a comparison and its endpoint: `< 10`, `>= 1`, `= 5`.
    def self.from_operator(operator, endpoint)
      case operator
      when "<" then new(nil, endpoint, false, false, operator: operator)
      when "<=" then new(nil, endpoint, false, true, operator: operator)
      when ">" then new(endpoint, nil, false, false, operator: operator)
      when ">=" then new(endpoint, nil, true, false, operator: operator)
      when "=" then new(endpoint, endpoint, true, true, operator: operator)
      when "!=" then new(endpoint, endpoint, false, false, operator: operator)
      else raise ArgumentError, "unknown range operator #{operator.inspect}"
      end
    end

    # A Ruby range: `1..10` is `[1..10]`, `1...10` is `[1..10)`, `..10` is
    # `<= 10` and `1..` is `>= 1`.
    def self.from_ruby(range)
      if range.begin.nil?
        from_operator(range.exclude_end? ? "<" : "<=", range.end)
      elsif range.end.nil?
        from_operator(">=", range.begin)
      else
        new(range.begin, range.end, true, !range.exclude_end?)
      end
    end

    # Whether the value is in the range: true, false, or null when that
    # can't be known (a null value or endpoint, or values that can't be
    # compared).
    def include?(value)
      case @operator
      when "<", "<=" then compare(@operator, value, @end)
      when ">", ">=" then compare(@operator, value, @start)
      when "=", "!=" then compare(@operator, value, @start)
      else
        return nil if value.nil? || @start.nil? || @end.nil?

        above = compare(@start_included ? ">=" : ">", value, @start)
        return false if above == false

        below = compare(@end_included ? "<=" : "<", value, @end)
        return false if below == false

        above && below ? true : nil
      end
    end
    alias call include?

    def ==(other)
      other.is_a?(Range) && state == other.state
    end
    alias eql? ==

    def hash
      state.hash
    end

    def inspect
      return "#{@operator} #{@start.nil? ? @end.inspect : @start.inspect}" if @operator

      "#{@start_included ? '[' : '('}#{@start.inspect}..#{@end.inspect}#{@end_included ? ']' : ')'}"
    end
    alias to_s inspect

    # A copy with each endpoint passed through the block.
    def map_endpoints
      self.class.new(yield(@start), yield(@end), @start_included, @end_included, operator: @operator)
    end

    protected

    def state
      [@start, @end, @start_included, @end_included, @operator]
    end

    private

    # Like a comparison, `=` and `!=` are defined for null, and the others
    # aren't.
    def compare(operator, left, right)
      case operator
      when "=" then left == right
      when "!=" then left != right
      else
        return nil if left.nil? || right.nil?

        left.public_send(operator, right)
      end
    rescue ArgumentError, NoMethodError
      nil
    end
  end
end
