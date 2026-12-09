# frozen_string_literal: true

module BPMN
  class Execution
    include Events
    include Timers
    include Conditions
    include Variables
    include MultiInstance
    include Status
    extend Synchronized

    attr_accessor :id, :status, :variables, :tokens_in, :tokens_out, :start_event_id, :message_names, :signal_names, :error_names, :escalation_names, :condition, :condition_disarmed, :correlation_key, :loop_counter, :loop_items, :timer_cycles_left, :incident,
                  :compensated, :compensation_thrower_id, :legacy, :user_task
    attr_reader :started_at, :ended_at, :timer_expires_at # their writers read ISO 8601 text
    attr_accessor :step, :parent, :children, :context, :attached_to_id

    # Prints the execution and its children, for debugging: to `io`, $stdout
    # by default.
    def print(io = $stdout)
      printer.print(io)
    end

    def self.start(context:, process:, variables: {}, start_event_id: nil, parent: nil)
      Execution.new(context: context, step: process, variables: variables, start_event_id: start_event_id, parent: parent).tap do |execution|
        context.executions.push execution
        execution.with_condition_checks { execution.start }
      end
    end

    # From a saved state: its JSON text, or that parsed. A parsed state is
    # copied, not changed or shared: it is often an app's own record, such
    # as a model's JSON attribute, which would otherwise be saved emptied.
    def self.deserialize(json, context:)
      attributes = json.is_a?(String) ? JSON.parse(json) : DMN.deep_named(json)
      unversioned = !attributes.key?("version")
      Execution.from_json(Migrations.upgrade(attributes), context: context).tap do |execution|
        Migrations.key_message_catchers(execution) if unversioned
      end
    end

    def self.from_json(attributes, context:, parent_step: nil)
      step_id = attributes["step_id"]
      step_type = attributes["step_type"]
      step = if step_type == "Process"
        context.process_by_id(step_id)
      elsif parent_step&.id == step_id
        parent_step # an instance of a multi-instance activity
      elsif parent_step.is_a?(Process)
        # Steps inside a subprocess, or an event subprocess's armed start event, are only found through it.
        parent_step.deep_element_by_id(step_id) || context.element_by_id(step_id)
      else
        context.element_by_id(step_id)
      end
      raise ExecutionError, "The saved state is at a #{step_type} #{step_id.inspect}, which the processes given don't have." if step.nil?

      child_attributes = attributes["children"]
      typed = attributes.slice("variables", "loop_items").transform_values { |value| TypedJSON.load(value) }
      Execution.new(attributes.except("step_id", "step_type", "children").merge(typed, step: step, context: context)).tap do |execution|
        execution.children = child_attributes.map do |ca|
          Execution.from_json(ca, context: context, parent_step: step).tap { |child| child.parent = execution }
        end if child_attributes
      end
    end

    def gen_uid
      SecureRandom.alphanumeric(12).downcase
    end

    def initialize(attributes = {})
      attributes.each do |k, v|
        send("#{k}=", v)
      end
      @id ||= gen_uid
      @status ||= "activated"
      @variables = DMN.deep_named(@variables || {})
      @tokens_in ||= []
      @tokens_out ||= []
      @message_names ||= []
      @signal_names ||= []
      @error_names ||= []
      @escalation_names ||= []
      @children ||= []
    end

    # Restored, these are ISO 8601 text.
    def timer_expires_at=(value)
      @timer_expires_at = value.is_a?(String) ? Time.iso8601(value) : value
    end

    def started_at=(value)
      @started_at = value.is_a?(String) ? Time.iso8601(value) : value
    end

    def ended_at=(value)
      @ended_at = value.is_a?(String) ? Time.iso8601(value) : value
    end

    def started?
      !started_at.nil?
    end

    def ended?
      !ended_at.nil?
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
      @started_at = Clock.now
      unless multi_instance_body?
        variables.merge!(scope_variables) if step.is_a?(CallActivity) && step.propagate_all_parent_variables?
        map_input_variables if step&.input_mappings&.empty? == false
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
      step.is_a?(StartEvent) && !step.event_sub_process.nil? && !parent&.step.equal?(step.event_sub_process)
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
      parent.variables.merge!(DMN.deep_named(propagated_variables)) if parent
      @ended_at = Clock.now
      # What it ends goes first, so a listener (or another thread it lets
      # run) never sees it ended with a boundary event still waiting on it.
      children.each { |child| child.terminate unless child.ended? }
      parent.children.each { |child| child.terminate if child.attached_to == self && child.waiting? } if parent
      context.notify_listener(:execution_ended, execution: self)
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
        # A step's own nil result (a script's) is still its result variable's value.
        if instances_pending?
          @variables.merge!(DMN.deep_named(result)) if result
          start_instances
        else
          @variables.merge!(DMN.deep_named(result_to_variables(result))) unless result.nil? && !(step.respond_to?(:result_variable) && step.result_variable)
          step.signal(self)
        end
      end
    end

    # Runs each automated task waiting here or below, once; one with an
    # incident waits for resolve_incident, and one an earlier task's error
    # ended is passed over.
    def run_automated_tasks
      waiting_automated_tasks.reject(&:incident?).each { |child| child.run if child.waiting? }
    end

    # Runs an automated step. A service that raises is tried again, up to
    # its task's retries (Zeebe's default, 3, tries in all), then raises an
    # incident, as Zeebe does when a job's retries run out. One that raises
    # ServiceError throws its BPMN error instead, at once (see ServiceError).
    def run
      return unless step.automated?

      attempts = 0
      begin
        attempts += 1
        result = step.run(self)
      rescue ServiceError => e
        throw_error(e.code, message: e.message, variables: e.variables)
        return incident? ? wait : nil
      rescue StandardError => e
        retry if attempts < step.attempts
        raise_incident("#{BPMN.element_name(step)}: #{e.class}: #{e.message}", element_id: step.id, error_class: e.class.name, attempts: attempts)
      end
      return wait if incident? # the step couldn't run: it waits for a signal

      if step.completes_on_run? || !result.nil?
        signal(result)
      else
        wait
      end
    end

    # Clears the incident, as Zeebe's resolve does, and tries again what
    # raised it, which raises it again if it still fails: an automated step
    # runs again; a user task evaluates its assignment again; an error
    # nothing caught is thrown again; a gateway evaluates its conditions
    # again; a call activity looks for its process again; a catching event
    # evaluates its correlation key or timer again. A signal resolves it
    # too, with a result.
    def resolve_incident
      return unless incident?

      previous = incident
      self.incident = nil
      context.notify_listener(:incident_resolved, execution: self)
      retry_after_incident(previous)
    rescue StandardError
      self.incident = previous unless incident?
      raise
    end

    #
    # Called by a child when its path has ended: an end event, or a step with
    # no outgoing flows. The scope ends once no child is still active and no
    # token is still on its way to a step, or right away for a terminate end
    # event, which terminates what else is active (see #end) and completes the
    # scope, as in Zeebe.
    #
    def has_ended(child)
      return if ended?

      resume_compensation_thrower(child) if child.compensation_thrower_id
      return if ended?

      terminating = child.step.is_a?(BPMN::EndEvent) && child.step.terminate?
      return if !terminating && (children.any? { |c| !c.ended? && !c.event_trigger? } || tokens_in_flight?)

      if step.is_a?(BPMN::SubProcess) || step.is_a?(BPMN::CallActivity)
        step.leave(self)
      else
        self.end(true)
      end
    end

    def attached_to
      return unless attached_to_id && parent # most steps aren't: no search of their siblings

      @attached_to ||= parent.children.find { |child| child.id == attached_to_id }
    end

    def child_by_step_id(id)
      children.reverse.find { |child| child.step.id == id }
    end

    def children_by_step_id(id)
      children.select { |child| child.step.id == id }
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

    def synchronize(&block)
      context.synchronize(&block)
    end

    def serialize(...)
      to_json(...)
    end

    def to_json(*args)
      Clock.as_json(as_json).to_json(*args)
    end

    def as_json(_options = {})
      {
        version:                 (Migrations::VERSION unless parent),
        legacy:                  (legacy unless parent),
        id:                      id,
        step_id:                 step&.id,
        step_type:               step&.class&.name&.split("::")&.last,
        attached_to_id:          attached_to_id,
        status:                  status,
        started_at:              started_at,
        ended_at:                ended_at,
        variables:               TypedJSON.dump(variables),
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
        loop_items:              loop_items && TypedJSON.dump(loop_items),
        compensated:             compensated,
        compensation_thrower_id: compensation_thrower_id,
        user_task:               user_task,
        children:                children.map { |child| child.as_json },
      }.reject { |_key, value| nothing?(value) }
    end

    # True when the instance keeps a rule from before it was upgraded (see
    # Migrations), as "decision_outputs".
    def legacy?(rule)
      Array(root.legacy).include?(rule)
    end

    def inspect
      parts = ["#<Execution @id=#{id.inspect}"]
      parts << "@step_type=#{step&.class&.name&.split("::")&.last}" if step
      parts << "@step_id=#{step.id.inspect}" if step
      parts << "@status=#{status.inspect}" if status
      parts << "@started_at=#{started_at.inspect}" if started_at
      parts << "@ended_at=#{ended_at.inspect}" if ended_at
      parts << "@attached_to_id=#{attached_to_id.inspect}" if attached_to_id
      parts << "@variables=#{variables.inspect}" unless variables.empty?
      # parts << "@tokens_in=#{tokens_in.inspect}" unless tokens_in.empty?
      # parts << "@tokens_out=#{tokens_out.inspect}" unless tokens_out.empty?
      parts << "@message_names=#{message_names.inspect}" unless message_names.empty?
      parts << "@signal_names=#{signal_names.inspect}" unless signal_names.empty?
      parts << "@error_names=#{error_names.inspect}" unless error_names.empty?
      parts << "@escalation_names=#{escalation_names.inspect}" unless escalation_names.empty?
      parts << "@timer_expires_at=#{timer_expires_at.inspect}" if timer_expires_at
      parts << "@condition=#{condition.inspect}" if condition
      parts << "@condition_disarmed=true" if condition_disarmed
      parts << "@correlation_key=#{correlation_key.inspect}" if correlation_key
      parts << "@incident=#{incident.inspect}" if incident
      parts << "@children=#{children.inspect}" unless children.empty?
      parts.join(" ") + ">"
    end

    synchronized :signal, :run_automated_tasks, :run, :resolve_incident, :terminate, :serialize, :as_json,
                 :throw_message, :throw_signal, :throw_error, :throw_escalation, :compensate, :check_expired_timers

    private

    # What resolve_incident tries again, by what raised the incident.
    def retry_after_incident(incident)
      if instances_pending?
        start_instances
      elsif step.automated?
        run
      elsif incident["error_name"]
        throw_error(incident["error_name"])
      elsif step.is_a?(UserTask)
        step.assign(self)
      elsif step.is_a?(Gateway)
        step.leave(self)
      elsif step.is_a?(CallActivity)
        step.execute(self)
      elsif step.catcher?
        rearm
      end
    end

    # A catching step waiting with an incident from its correlation key or
    # timer: what it waits for, evaluated again.
    def rearm
      message_names.clear
      self.correlation_key = nil
      self.timer_expires_at = nil
      if step.is_a?(ReceiveTask)
        step.execute(self)
      else
        step.event_definitions.each { |event_definition| event_definition.execute(self) }
      end
    end

    # True when a flow was taken more often than its targets have ended.
    def tokens_in_flight?
      taken = children.flat_map(&:tokens_out).tally
      arrived = children.select(&:ended?).flat_map(&:tokens_in).tally
      taken.any? { |flow_id, count| count > arrived.fetch(flow_id, 0) }
    end

    def printer
      @printer ||= ExecutionPrinter.new(self)
    end

    # Whether a value says nothing: nil, false, empty, or only whitespace.
    # A service's result can be anything, and so can what as_json leaves out.
    def nothing?(value)
      case value
      when nil, false then true
      when String     then value.strip.empty?
      else                 value.respond_to?(:empty?) && value.empty?
      end
    end
  end

  # Raised by a service to throw a BPMN error, as a Zeebe job worker's
  # throw error command does:
  #
  #   raise BPMN::ServiceError.new("card-declined", "Insufficient funds", variables: { reason: "funds" })
  #
  # The error goes by its code to the nearest catcher around the task (see
  # Execution#throw_error), which ends the task; the variables go to the
  # catch event, for its output mappings. It isn't retried. One nothing
  # catches raises an incident on the task, with the message, and
  # resolve_incident runs the service again.
  class ServiceError < StandardError
    attr_reader :code, :variables

    def initialize(code, message = nil, variables: {})
      @code = code.to_s
      @variables = variables
      super(message || @code)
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
