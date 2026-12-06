# frozen_string_literal: true

module FEEL
  # FEEL's three-valued and and or (DMN 1.5 Table 54): anything that isn't
  # true or false counts as null.
  module Logic
    module_function

    # False if any value is false, true if all are true, otherwise null.
    # Stops at the first false, so the values can be a lazy enumerator.
    def all(values)
      result = true
      values.each do |value|
        return false if value == false

        result = nil unless value == true
      end
      result
    end

    # True if any value is true, false if all are false, otherwise null.
    # Stops at the first true.
    def any(values)
      result = false
      values.each do |value|
        return true if value == true

        result = nil unless value == false
      end
      result
    end

    # `left and right`: the block gives right, called only when left isn't
    # false.
    def both(left)
      return false if left == false

      all([left, yield])
    end

    # `left or right`: the block gives right, called only when left isn't
    # true.
    def either(left)
      return true if left == true

      any([left, yield])
    end
  end
end
