# frozen_string_literal: true

module BPMN
  class Execution
    # Throwing and catching messages, signals, errors and escalations, and the incidents an error nothing catches raises.
    module Events
      # A message goes to one catcher: the first event waiting for it, with
      # the same correlation key, anywhere in the process, whichever execution
      # it is thrown from. Returns the catcher, if any. To reach every process
      # in a context, see Context#throw_message.
      def throw_message(message_name, correlation_key: nil, variables: {})
        catcher = message_catcher(message_name, correlation_key)
        catcher&.signal(variables)
        context.notify_listener(:message_thrown, execution: self, message_name: message_name, correlation_key: correlation_key)
        catcher
      end

      # The first event in this process waiting for the message with that
      # name and correlation key (compared as text; nil matches only a catcher
      # without a key).
      def message_catcher(message_name, correlation_key = nil)
        key = correlation_key&.to_s
        root.waiting_catchers { |_step, child| child.message_names.include?(message_name) && child.correlation_key == key }.first
      end

      # A signal is a broadcast: unlike a message, it triggers every event
      # waiting for it anywhere in the process, including in subprocesses,
      # whichever execution it is thrown from.
      def throw_signal(signal_name, variables: {})
        catchers = root.waiting_catchers { |step| step.is_a?(Event) && step.signal_event_definitions.any? { |sed| sed.signal_name == signal_name } }
        catchers.each { |child| child.signal(variables) if child.waiting? }
        context.notify_listener(:signal_thrown, execution: self, signal_name: signal_name)
      end

      # An error goes to the boundary event on this execution or on the nearest
      # activity around it that catches it (see #catcher_for). An interrupting
      # one ends that activity, and with it the thrower. An error nothing
      # catches raises an incident here, as in Zeebe.
      def throw_error(error_name, variables: {})
        catcher = catcher_for(error_name) { |step| step.error_event_definitions.map(&:error_name) }
        if catcher
          catcher.signal(variables)
        else
          raise_incident("Error #{error_name.inspect} was thrown, but nothing catches it.", error_name: error_name)
        end
        context.notify_listener(:error_thrown, execution: self, error_name: error_name)
      end

      # Records a problem the process can't get past without help: an end
      # event with one doesn't end, so its process doesn't complete; a task
      # with one stays waiting until it is signaled. The listener gets
      # :incident_raised.
      def raise_incident(message, **details)
        self.incident = { "message" => message }.merge(details.stringify_keys)
        context.notify_listener(:incident_raised, execution: self, incident: incident)
      end

      def incident?
        incident.present?
      end

      # The executions with an incident, here and in every scope below.
      def incidents
        (incident? ? [self] : []) + children.flat_map(&:incidents)
      end

      # An escalation travels outward like an error; one nobody catches is
      # ignored.
      def throw_escalation(escalation_name, variables: {})
        catcher_for(escalation_name) { |step| step.escalation_event_definitions.map(&:escalation_name) }&.signal(variables)
        context.notify_listener(:escalation_thrown, execution: self, escalation_name: escalation_name)
      end

      # The waiting events, here and in every scope below, that the block
      # accepts given the step and the execution, depth first.
      def waiting_catchers(&accepts)
        children.flat_map do |child|
          catches = child.waiting? && child.step.catcher? && accepts.call(child.step, child)
          (catches ? [child] : []) + child.waiting_catchers(&accepts)
        end
      end

      private

      # The catcher for an error or escalation thrown by this execution: a
      # waiting boundary event attached to it, or else to the nearest scope
      # around it that has one. At each step one with that name wins over one
      # with no name, which catches any. Thrown at an execution with nothing
      # attached all the way up, such as the process, it goes to any such event
      # waiting directly in it. The block gives the names a step catches, nil
      # for any.
      def catcher_for(name, &names)
        catches = lambda do |candidates|
          events = candidates.select { |child| child.waiting? && (child.step.is_a?(BoundaryEvent) || child.event_trigger?) }
          events.find { |child| names.(child.step).include?(name) } || events.find { |child| names.(child.step).include?(nil) }
        end

        scope = self
        while scope.parent
          found = catches.(scope.parent.children.select { |child| child.attached_to.equal?(scope) }) ||
                  catches.(scope.parent.children.select(&:event_trigger?))
          return found if found

          scope = scope.parent
        end
        catches.(children)
      end
    end
  end
end
