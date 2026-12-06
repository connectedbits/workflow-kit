# frozen_string_literal: true

module BPMN
  class Flow < Element
    attr_accessor :source_ref, :target_ref
    attr_accessor :source, :target

    def initialize(attributes = {})
      super(attributes.except(:source_ref, :target_ref))

      @source_ref = attributes[:source_ref]
      @target_ref = attributes[:target_ref]
      @source = nil
      @target = nil
    end

    def inspect
      parts = ["#<#{self.class.name.gsub(/BPMN::/, "")} @id=#{id.inspect}"]
      parts << "@source_ref=#{source_ref.inspect}" if source_ref
      parts << "@target_ref=#{target_ref.inspect}" if target_ref
      parts.join(" ") + ">"
    end
  end

  class Association < Flow
  end

  class SequenceFlow < Flow
    attr_accessor :condition

    def initialize(attributes = {})
      super(attributes.except(:condition))

      @condition = attributes[:condition_expression]
    end

    def evaluate(execution)
      return true unless condition

      execution.evaluate_condition(condition)
    rescue DMN::SyntaxError, FEEL::SyntaxError => e
      raise ExecutionError, "#{BPMN.element_name(self)}: its condition #{condition.inspect} isn't valid FEEL (#{e.message})."
    end

    # A condition is a FEEL expression, "=" and the expression, as in
    # Zeebe: anything else, as a Camunda 7 `${...}`, would be static text,
    # never true.
    def check_condition
      return if condition.nil? || condition.to_s.strip.start_with?("=")

      hint = condition.to_s.match?(/[$#]\{/) ? " Camunda 7's ${...} expressions aren't read: write FEEL, as =amount > 100." : ""
      raise InvalidDefinitions, "#{BPMN.element_name(self)}: its condition #{condition.inspect} isn't a FEEL expression (=...).#{hint}"
    end
  end

  class TextAnnotation < Flow
  end
end
