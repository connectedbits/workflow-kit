# frozen_string_literal: true

module BPMN
  class Execution
    # What an execution sees, and what it passes up when it ends (see docs/data_flow.md).
    module Variables
      # The variables of the scopes this execution is in: those of every
      # execution from the root down to its parent, nearer ones winning. A
      # called process stops at its call activity: it sees what was mapped
      # into the call, not the caller's variables.
      def scope_variables
        variables_from(parent)
      end

      # What an expression evaluated for this execution sees: its scopes'
      # variables and its own, such as an activity's input mappings and
      # result.
      def visible_variables
        scope_variables.merge(variables)
      end

      def evaluate_expression(expression, variables: visible_variables)
        BPMN.evaluate(expression, variables: variables)
      end

      private

      # The variables of `scope` and the executions above it, nearer ones
      # winning, up to a call activity: the called process's scope. A boundary
      # event `attached` to a call activity is in the caller's scope instead.
      def variables_from(scope, attached: nil)
        chain = []
        while scope
          chain.unshift(scope)
          break if scope.step.is_a?(CallActivity) && !scope.equal?(attached)

          scope = scope.parent
        end
        chain.each_with_object({}) { |execution, variables| variables.merge!(execution.variables) }
      end

      # Applies the input mappings in order, as Zeebe (8.10) does: each
      # source sees what the earlier ones mapped. A name an earlier input
      # built by paths (`order.id`) shows the keys it set over the scope's
      # value of it, the rest falling through; one assigned whole hides the
      # scope's. What's kept is what the inputs built, as is.
      def map_input_variables
        return unless step&.input_mappings&.empty? == false

        scope = scope_variables
        assigned = []
        step.input_mappings.each do |parameter|
          seen = visible_variables
          assigned.map { |target| target.split(".").first }.uniq.each { |name| seen[name] = layered(variables[name], scope[name], name, assigned) }
          assign(variables, parameter.target, evaluate_expression(parameter.source, variables: seen))
          assigned << parameter.target.to_s
        end
      end

      # A value inputs built, over the scope's value it partly shadows: at
      # each level the keys they set win, unless an input assigned that
      # level whole, which shadows all of it.
      def layered(value, shadowed, path, assigned)
        return value if assigned.include?(path) || !value.is_a?(Hash) || !shadowed.is_a?(Hash)

        shadowed.merge(value) { |key, under, over| layered(over, under, "#{path}.#{key}", assigned) }
      end

      # Sets a mapping's value at its target, a name or a path into a
      # context (`customer.name`), as Zeebe does: a path sets only its last
      # key, keeping the others of the context it's in, and makes the
      # contexts on the way that aren't there. A value on the way that isn't
      # a context is replaced by one, as Zeebe merges only into a JSON
      # object. `into` holds what's mapped so far; a name it hasn't got yet
      # is taken from `existing`.
      def assign(into, target, value, existing: {})
        name, *path = target.to_s.split(".")
        into[name] = path.empty? ? value : nested(into.key?(name) ? into[name] : existing[name], path, value)
      end

      def nested(context, path, value)
        key, *rest = path
        context = context.is_a?(Hash) ? context.dup : {}
        context[key] = rest.empty? ? value : nested(context[key], rest, value)
        context
      end

      # The variables input mappings make, local to the execution: `sender`
      # for `sender.name`. And `sender.name` itself, the flat variable an
      # earlier engine made of it, for a step saved waiting by one.
      def input_names
        Array(step&.input_mappings).flat_map { |parameter| [parameter.target.to_s, parameter.target.to_s.split(".").first] }.uniq
      end

      # What reaches the parent when this execution ends, as in Zeebe: with
      # output mappings, only those; otherwise its variables but the input
      # mappings, which are local to it. A call activity without
      # propagateAllChildVariables passes on only its output mappings. Output
      # mappings apply only on completion: a terminated execution passes on
      # its variables but its inputs, such as what its children passed up.
      def propagated_variables
        return variables if multi_instance_body? # its output collection and what its instances passed on

        if step&.output_mappings&.empty? == false && !terminated?
          existing = scope_variables
          step.output_mappings.each_with_object({}) { |parameter, output| assign(output, parameter.target, evaluate_expression(parameter.source), existing: existing) }
        elsif step.is_a?(CallActivity) && !step.propagate_all_child_variables?
          {}
        else
          variables.except(*input_names, *loop_locals)
        end
      end

      # An instance's item and loopCounter, which stay local to it.
      def loop_locals
        loop_counter ? [step.multi_instance.input_element, "loopCounter"].compact : []
      end

      def result_to_variables(result)
        result = DMN.hash_from_params(result)
        if step.respond_to?(:result_variable) && step.result_variable
          return { step.result_variable.to_s => result }
        else
          if result.is_a? Hash
            result
          else
            { snake_case(step.id) => result }
          end
        end
      end

      # `ServiceTask_1` is `service_task_1`, as ActiveSupport's underscore
      # makes it.
      def snake_case(id)
        id.gsub("::", "/").gsub(/(?<=[A-Z])(?=[A-Z][a-z])|(?<=[a-z\d])(?=[A-Z])/, "_").tr("-", "_").downcase
      end
    end
  end
end
