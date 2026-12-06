# frozen_string_literal: true

module BPMN
  class Execution
    include Events
    include Timers
    include Conditions
    include Variables
    include MultiInstance

    attr_accessor :id, :status, :started_at, :ended_at, :variables, :tokens_in, :tokens_out, :start_event_id, :timer_expires_at, :message_names, :signal_names, :error_names, :escalation_names, :condition, :condition_disarmed, :correlation_key, :loop_counter, :loop_items, :timer_cycles_left, :incident,
                  :compensated, :compensation_thrower_id
    attr_accessor :step, :parent, :children, :context, :attached_to_id

    delegate :print, to: :printer

    def self.start(context:, process:, variables: {}, start_event_id: nil, parent: nil)
      Execution.new(context: context, step: process, variables: variables, start_event_id: start_event_id, parent: parent).tap do |execution|
        context.executions.push execution
        execution.with_condition_checks { execution.start }
      end
    end

    def self.deserialize(json, context:)
      if json.is_a?(String)
        attributes = JSON.parse(json)
      else
        attributes = json
      end
      Execution.from_json(attributes, context: context)
    end

    def self.from_json(attributes, context:, parent_step: nil)
      step_id = attributes.delete("step_id")
      step_type = attributes.delete("step_type")
      step = if step_type == "Process"
        context.process_by_id(step_id)
      elsif parent_step&.id == step_id
        parent_step # an instance of a multi-instance activity
      elsif parent_step.is_a?(Process)
        # Steps inside a subprocess, or an event subprocess's armed start event, are only found through it.
        parent_step.deep_element_by_id(step_id) || context.element_by_id(step_id)
      else
        # Steps inside a subprocess are only found through it.
        (parent_step.element_by_id(step_id) if parent_step.is_a?(SubProcess)) || context.element_by_id(step_id)
      end
      child_attributes = attributes.delete("children")
      Execution.new(attributes.merge(step: step, context: context)).tap do |execution|
        execution.children = child_attributes.map do |ca|
          Execution.from_json(ca, context: context, parent_step: step).tap { |child| child.parent = execution }
        end if child_attributes
      end
    end

    def gen_uid
      rand(36**8).to_s(36)
    end

    def initialize(attributes = {})
      attributes.each do |k, v|
        send("#{k}=", v)
      end
      @id ||= gen_uid
      @status ||= "activated"
      @variables = @variables&.with_indifferent_access || {}.with_indifferent_access
      @tokens_in ||= []
      @tokens_out ||= []
      @message_names ||= []
      @signal_names ||= []
      @error_names ||= []
      @escalation_names ||= []
      @children ||= []
    end

    # Restored, it's ISO 8601 text.
    def timer_expires_at=(value)
      @timer_expires_at = value.is_a?(String) ? Time.iso8601(value) : value
    end

    def started?
      started_at.present?
    end

    def ended?
      ended_at.present?
    end

    def activated?
      status == "activated"
    end

    def waiting?
      status == "waiting"
    end

    def completed?
      status == "completed"
    end

    def terminated?
      status == "terminated"
    end

    def execute_steps(steps)
      steps.each { |step| execute_step(step) }
    end

    # A converging gateway gathers its tokens in one execution; any other
    # step gets a new execution per token, so a task reached twice while
    # active runs twice.
    def execute_step(step, attached_to: nil, sequence_flow: nil)
      child_execution = children.find { |child| child.step.id == step.id && !child.ended? } if step.is_a?(Gateway) && step.converging?
      child_execution = Execution.new(context: context, step: step, parent: self, attached_to_id: attached_to&.id).tap { |ce| children.push ce } unless child_execution
      child_execution.tokens_in += [sequence_flow.id] if sequence_flow
      child_execution.start
      child_execution
    end

    def start
      @status = "started"
      @started_at = Time.current
      unless multi_instance_body?
        variables.merge!(scope_variables) if step.is_a?(CallActivity) && step.propagate_all_parent_variables?
        map_input_variables if step&.input_mappings.present?
      end
      context.notify_listener(:execution_started, execution: self)
      step.attachments.reject(&:compensate?).each { |attachment| parent.execute_step(attachment, attached_to: self) unless ended? } if (step.is_a?(BPMN::Activity) || step.is_a?(BPMN::SubProcess)) && !loop_counter
      return if ended? # an interrupting boundary event may already have fired

      multi_instance_body? ? start_instances : continue
    end

    # Arms an event subprocess's start event in this scope: it waits for its
    # trigger. Returns its execution.
    def arm(start_event)
      Execution.new(context: context, step: start_event, parent: self).tap do |trigger|
        children.push trigger
        trigger.start
      end
    end

    # True for the armed start event of an event subprocess, waiting in the
    # scope around the subprocess. Its scope doesn't wait for it to end.
    def event_trigger?
      step.is_a?(StartEvent) && step.event_sub_process.present? && !parent&.step.equal?(step.event_sub_process)
    end

    def continue
      step.execute(self)
    end

    def wait
      @status = "waiting"
      context.notify_listener(:execution_waited, execution: self)
    end

    def terminate
      @status = "terminated"
      self.end
    end

    def end(notify_parent = false)
      @status = "completed" unless status == "terminated"
      parent.variables.merge!(propagated_variables) if parent
      @ended_at = Time.current
      context.notify_listener(:execution_ended, execution: self)
      children.each { |child| child.terminate unless child.ended? }
      parent.children.each { |child| child.terminate if child.attached_to == self && child.waiting? } if parent
      parent.has_ended(self) if parent && notify_parent
    end

    # Every flow's token goes out before any target starts, so a branch that
    # runs to its end right away doesn't see an empty scope and end it while
    # the other flows still have to be taken.
    def take_all(sequence_flows)
      tokens_out.concat(sequence_flows.map(&:id)).uniq!
      sequence_flows.each do |sequence_flow|
        break if parent.ended?
        take(sequence_flow)
      end
    end

    def take(sequence_flow)
      to_step = sequence_flow.target
      tokens_out.push sequence_flow.id
      tokens_out.uniq!
      context.notify_listener(:flow_taken, execution: self, sequence_flow: sequence_flow)
      parent.execute_step(to_step, sequence_flow: sequence_flow)
    end

    def signal(result = nil)
      raise ExecutionError.new("Cannot signal a step execution that has ended.") if ended?

      with_condition_checks do
        self.incident = nil
        @variables.merge!(result_to_variables(result)) unless result.nil?
        step.signal(self)
      end
    end

    def run_automated_tasks
      waiting_automated_tasks.each { |child| child.run }
    end

    def run
      return unless step.automated?

      result = step.run(self)

      if step.completes_on_run? || result.present?
        signal(result)
      else
        wait
      end
    end

    def call(process)
      execute_step(process, attached_to: self)
    end

    #
    # Called by a child when its path has ended: an end event, or a step with
    # no outgoing flows. The scope ends once no child is still active and no
    # token is still on its way to a step, or right away for a terminate end
    # event.
    #
    def has_ended(child)
      return if ended?

      resume_compensation_thrower(child) if child.compensation_thrower_id
      return if ended?

      if child.step.is_a?(BPMN::EndEvent) && child.step.terminate?
        @status = "terminated"
      elsif children.any? { |c| !c.ended? && !c.event_trigger? } || tokens_in_flight?
        return
      end

      if step.is_a?(BPMN::SubProcess) || step.is_a?(BPMN::CallActivity)
        step.leave(self)
      else
        self.end(true)
      end
    end

    def attached_to
      @attached_to ||= parent.children.find { |child| child.id == attached_to_id } if parent
    end

    def child_by_step_id(id)
      children.reverse.find { |child| child.step.id == id }
    end

    def children_by_step_id(id)
      children.select { |child| child.step.id == id }
    end

    def waiting_children
      children.filter { |child| child.waiting? }
    end

    def root
      parent ? parent.root : self
    end

    # The tasks waiting here and in every scope below.
    def waiting_tasks
      children.flat_map do |child|
        (child.waiting? && child.step.is_a?(BPMN::Task) ? [child] : []) + child.waiting_tasks
      end
    end

    def waiting_automated_tasks
      waiting_tasks.select { |child| child.step.automated? }
    end

    def tokens(active_tokens = [])
      children.each do |child|
        active_tokens = active_tokens + child.tokens_out
        active_tokens = active_tokens - child.tokens_in if child.ended?
        active_tokens = active_tokens + child.tokens(active_tokens)
      end
      active_tokens.uniq
    end

    def serialize(...)
      to_json(...)
    end

    def as_json(_options = {})
      {
        id:                      id,
        step_id:                 step&.id,
        step_type:               step&.class&.name&.demodulize,
        attached_to_id:          attached_to_id,
        status:                  status,
        started_at:              started_at,
        ended_at:                ended_at,
        variables:               variables.as_json,
        tokens_in:               tokens_in,
        tokens_out:              tokens_out,
        message_names:           message_names,
        signal_names:            signal_names,
        error_names:             error_names,
        escalation_names:        escalation_names,
        timer_expires_at:        timer_expires_at,
        timer_cycles_left:       timer_cycles_left,
        incident:                incident,
        condition:               condition,
        condition_disarmed:      condition_disarmed,
        correlation_key:         correlation_key,
        loop_counter:            loop_counter,
        loop_items:              loop_items,
        compensated:             compensated,
        compensation_thrower_id: compensation_thrower_id,
        children:                children.map { |child| child.as_json },
      }.transform_values(&:presence).compact
    end

    def inspect
      parts = ["#<Execution @id=#{id.inspect}"]
      parts << "@step_type=#{step&.class&.name&.demodulize}" if step
      parts << "@step_id=#{step.id.inspect}" if step
      parts << "@status=#{status.inspect}" if status
      parts << "@started_at=#{started_at.inspect}" if started_at
      parts << "@ended_at=#{ended_at.inspect}" if ended_at
      parts << "@attached_to_id=#{attached_to_id.inspect}" if attached_to_id
      parts << "@variables=#{variables.inspect}" if variables.present?
      # parts << "@tokens_in=#{tokens_in.inspect}" if tokens_in.present?
      # parts << "@tokens_out=#{tokens_out.inspect}" if tokens_out.present?
      parts << "@message_names=#{message_names.inspect}" if message_names.present?
      parts << "@signal_names=#{signal_names.inspect}" if signal_names.present?
      parts << "@error_names=#{error_names.inspect}" if error_names.present?
      parts << "@escalation_names=#{escalation_names.inspect}" if escalation_names.present?
      parts << "@timer_expires_at=#{timer_expires_at.inspect}" if timer_expires_at
      parts << "@condition=#{condition.inspect}" if condition
      parts << "@condition_disarmed=true" if condition_disarmed
      parts << "@correlation_key=#{correlation_key.inspect}" if correlation_key
      parts << "@incident=#{incident.inspect}" if incident
      parts << "@children=#{children.inspect}" if children.present?
      parts.join(" ") + ">"
    end

    private

    # True when a flow was taken more often than its targets have ended.
    def tokens_in_flight?
      taken = children.flat_map(&:tokens_out).tally
      arrived = children.select(&:ended?).flat_map(&:tokens_in).tally
      taken.any? { |flow_id, count| count > arrived.fetch(flow_id, 0) }
    end

    def printer
      @printer ||= ExecutionPrinter.new(self)
    end
  end

  class ExecutionError < StandardError
    attr_reader :execution

    def initialize(msg, execution: nil)
      @execution = execution
      super(msg)
    end
  end
end
