# frozen_string_literal: true

module BPMN
  class Execution
    # Conditional events, checked after every signal, and conditions in general.
    module Conditions
      # A condition that fails to evaluate counts as not met, so one broken
      # condition can't make signals elsewhere in the process raise; the
      # listener gets :condition_failed with the error.
      def condition_met?
        return false unless waiting? && !condition.to_s.strip.empty?

        met = evaluate_condition(condition, variables: condition_variables)
        if condition_disarmed
          self.condition_disarmed = nil unless met
          return false
        end
        met
      rescue StandardError => e
        context.notify_listener(:condition_failed, execution: self, error: e)
        false
      end

      # Continues any waiting conditional events in the process whose condition
      # is now true. Runs automatically after the process starts and after every
      # signal; call it yourself after changing variables some other way.
      def check_conditions
        with_condition_checks {}
      end

      # Runs the block, then continues conditional events until none is met,
      # and gives buffered messages to the catchers now waiting for them.
      # Nested calls (a signal made while another is running) leave the
      # checks to the outermost one, so they never happen mid-flow.
      def with_condition_checks
        process = root
        return yield if process.checking_conditions

        begin
          process.checking_conditions = true
          result = yield
          nil while process.signal_first_met_condition || (process.context && process.context.deliver_buffered_message(process))
          result
        ensure
          process.checking_conditions = false
        end
      end

      # The variables a condition sees: those of every execution from the root
      # down to the event's scope (see scope_variables). A boundary event's
      # scope is the activity it is attached to.
      def condition_variables
        attached_to ? variables_from(attached_to, attached: attached_to) : scope_variables
      end

      def evaluate_condition(condition, variables: visible_variables)
        evaluate_expression(condition, variables: variables) == true
      end

      protected

      attr_accessor :checking_conditions

      def signal_first_met_condition
        children.dup.each do |child|
          if child.condition_met?
            child.signal
            return true
          end
          return true if child.signal_first_met_condition
        end
        false
      end
    end
  end
end
