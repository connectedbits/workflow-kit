# frozen_string_literal: true

module BPMN
  class Execution
    # The body of a multi-instance activity and its instances.
    module MultiInstance
      # The execution of a multi-instance activity as a whole: its children
      # are the instances, one per item, each with a loop_counter.
      def multi_instance_body?
        step.respond_to?(:multi_instance) && !step.multi_instance.nil? && loop_counter.nil?
      end

      # Called by an instance of this multi-instance body when it completes:
      # collects its output, then starts the next one in sequence, or
      # completes the body once all are done or the completion condition is
      # met, terminating any still active.
      def instance_completed(instance)
        instance.end
        return if ended?

        loop = step.multi_instance
        if loop.output_collection
          collected = Array(variables[loop.output_collection]).dup
          collected[instance.loop_counter - 1] = instance.evaluate_expression(loop.output_element) if loop.output_element
          variables[loop.output_collection] = collected
        end

        if completion_condition_met?
          instances.each { |other| other.terminate unless other.ended? }
          step.leave(self)
        elsif loop.sequential? && instances.length < loop_items.length
          start_instance(instances.length)
        elsif instances.all?(&:ended?)
          step.leave(self)
        end
      end

      # True for a body whose collection couldn't be read: it has no
      # instances yet.
      def instances_pending?
        multi_instance_body? && loop_items.nil?
      end

      private

      def instances
        children.select(&:loop_counter)
      end

      # Starts the instances: all at once, or the first of a sequence. An empty
      # collection completes the body at once.
      def start_instances
        loop = step.multi_instance
        @status = "started" # again, after an incident
        items = evaluate_expression(loop.input_collection)
        # As in Zeebe, a collection that's null or not a list is an incident:
        # the body waits, and resolve_incident or a signal (with variables
        # that make it one) evaluates it again.
        unless items.is_a?(Array)
          wait
          return raise_incident("#{BPMN.element_name(step)}: its input collection #{loop.input_collection.inspect} is #{items.nil? ? "null" : "not a list: #{items.inspect}"}.",
                                element_id: step.id)
        end

        self.loop_items = items
        variables[loop.output_collection] = Array.new(items.length) if loop.output_collection
        return step.leave(self) if items.empty?

        (loop.sequential? ? 1 : items.length).times do |index|
          break if ended?

          start_instance(index)
        end
      end

      def start_instance(index)
        Execution.new(context: context, step: step, parent: self, loop_counter: index + 1).tap do |instance|
          children.push instance
          instance.variables[step.multi_instance.input_element] = loop_items[index] if step.multi_instance.input_element
          instance.variables["loopCounter"] = index + 1
          instance.start
        end
      end

      def completion_condition_met?
        condition = step.multi_instance.completion_condition
        return false unless condition

        counts = {
          "numberOfInstances"           => loop_items.length,
          "numberOfActiveInstances"     => instances.count { |instance| !instance.ended? },
          "numberOfCompletedInstances"  => instances.count(&:completed?),
          "numberOfTerminatedInstances" => instances.count(&:terminated?),
        }
        evaluate_condition(condition, variables: visible_variables.merge(counts))
      end
    end
  end
end
