# frozen_string_literal: true

module BPMN
  class Execution
    # Timers that have come due, here and in every scope below.
    module Timers
      def timer_expired?
        waiting? && timer_expires_at.present? && Time.current > timer_expires_at
      end

      # Expired sibling timers fire in the order they were due, so when they
      # race (after an event-based gateway) the earliest one wins. A timer that
      # an earlier one canceled is no longer waiting, and is skipped.
      def check_expired_timers
        return signal if timer_expired?

        expired, others = children.partition(&:timer_expired?)
        expired.sort_by.with_index { |child, index| [child.timer_expires_at, index] }.each do |child|
          child.signal if child.timer_expired?
        end
        others.each { |child| child.check_expired_timers }
      end

      def next_timer_expires_at
        times = []
        times << timer_expires_at if waiting? && timer_expires_at
        children.each { |child| child_time = child.next_timer_expires_at; times << child_time if child_time }
        times.min
      end
    end
  end
end
