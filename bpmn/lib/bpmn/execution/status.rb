# frozen_string_literal: true

module BPMN
  class Execution
    # Where an instance is, and what it waits for, as an operator sees it in
    # Zeebe's Operate: the steps it is at, its subscriptions, and its user
    # tasks' assignment and dates.
    module Status
      # Something an instance waits for: a message (by name and correlation
      # key), a signal (by name), a timer (by when it is due) or a condition
      # (by its expression). `execution` is the step that waits.
      Subscription = Struct.new(:type, :name, :correlation_key, :due_at, :execution, keyword_init: true)

      # The steps waiting here and in every scope below, depth first: tasks,
      # events (boundary events and an event subprocess's start events too),
      # and any step waiting on an incident.
      def waiting_steps
        children.flat_map { |child| (child.waiting? ? [child] : []) + child.waiting_steps }
      end

      # What the steps waiting here and in every scope below wait for.
      def subscriptions
        waiting_steps.flat_map do |child|
          subscriptions = child.message_names.map { |name| Subscription.new(type: :message, name: name, correlation_key: child.correlation_key, execution: child) }
          subscriptions += child.signal_names.map { |name| Subscription.new(type: :signal, name: name, execution: child) }
          subscriptions << Subscription.new(type: :timer, due_at: child.timer_expires_at, execution: child) if child.timer_expires_at
          subscriptions << Subscription.new(type: :condition, name: child.condition, execution: child) unless child.condition.to_s.strip.empty?
          subscriptions
        end
      end

      # A user task's assignment and dates, as Zeebe evaluates them when the
      # task activates (see UserTask#assign): nil when the task has none, or
      # isn't a user task. Text, a list of text, or a Time.
      def assignee
        user_task_property("assignee")
      end

      def candidate_groups
        user_task_property("candidate_groups")
      end

      def candidate_users
        user_task_property("candidate_users")
      end

      def due_date
        user_task_property("due_date")&.then { |text| Time.iso8601(text) }
      end

      def follow_up_date
        user_task_property("follow_up_date")&.then { |text| Time.iso8601(text) }
      end

      # A user task's priority, from 0 to 100: Zeebe's default, 50, when
      # the model gives none.
      def priority
        return unless step.is_a?(UserTask)

        user_task_property("priority") || UserTask::DEFAULT_PRIORITY
      end

      private

      # A task saved before its properties were kept, or before this one was
      # (a priority, from 2.0), evaluates them on demand, against the
      # variables it sees now.
      def user_task_property(name)
        return unless step.is_a?(UserTask)
        return user_task[name] if user_task && (user_task.key?(name) || step.public_send(name).nil?)

        evaluated_user_task[name]
      end

      def evaluated_user_task
        step.properties(self)
      rescue StandardError
        {}
      end
    end
  end
end
