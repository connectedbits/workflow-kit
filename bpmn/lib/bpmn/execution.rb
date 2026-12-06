# frozen_string_literal: true

module BPMN
  class Execution
    attr_accessor :id, :status, :started_at, :ended_at, :variables, :tokens_in, :tokens_out, :start_event_id, :timer_expires_at, :message_names, :signal_names, :error_names, :escalation_names, :condition, :condition_disarmed, :correlation_key, :loop_counter, :loop_items, :timer_cycles_left, :incident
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

    def invoke_listeners(type, sequence_flow = nil)
      context.listeners.each { |listener| listener[type].call(self, sequence_flow) if listener[type] }
    end

    def start
      @status = "started"
      @started_at = Time.current
      unless multi_instance_body?
        variables.merge!(scope_variables) if step.is_a?(CallActivity) && step.propagate_all_parent_variables?
        map_input_variables if step&.input_mappings.present?
      end
      context.notify_listener(:execution_started, execution: self)
      step.attachments.each { |attachment| parent.execute_step(attachment, attached_to: self) unless ended? } if (step.is_a?(BPMN::Activity) || step.is_a?(BPMN::SubProcess)) && !loop_counter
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

    # The execution of a multi-instance activity as a whole: its children
    # are the instances, one per item, each with a loop_counter.
    def multi_instance_body?
      step.respond_to?(:multi_instance) && step.multi_instance.present? && loop_counter.nil?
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
      catchers = root.waiting_catchers { |step| step.signal_event_definitions.any? { |sed| sed.signal_name == signal_name } }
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

    # A condition that fails to evaluate counts as not met, so one broken
    # condition can't make signals elsewhere in the process raise; the
    # listener gets :condition_failed with the error.
    def condition_met?
      return false unless waiting? && condition.present?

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

    # Runs the block, then continues conditional events until none is met.
    # Nested calls (a signal made while another is running) leave the checks
    # to the outermost one, so conditions are never checked mid-flow.
    def with_condition_checks
      process = root
      return yield if process.checking_conditions

      begin
        process.checking_conditions = true
        result = yield
        nil while process.signal_first_met_condition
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

    public

    def evaluate_condition(condition, variables: visible_variables)
      evaluate_expression(condition, variables: variables) == true
    end

    def evaluate_expression(expression, variables: visible_variables)
      return nil if expression.nil?

      if expression.start_with?("=")
        DMN.evaluate(expression.delete_prefix("="), variables: variables)
      else
        expression
      end
    end

    def run_automated_tasks
      waiting_automated_tasks.each { |child| child.run }
    end

    def run
      return unless step.is_automated?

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

      if child.step.is_a?(BPMN::EndEvent) && child.step.is_terminate?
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

    # The waiting events, here and in every scope below, that the block
    # accepts given the step and the execution, depth first.
    def waiting_catchers(&accepts)
      children.flat_map do |child|
        catches = child.waiting? && child.step.is_a?(BPMN::Event) && accepts.call(child.step, child)
        (catches ? [child] : []) + child.waiting_catchers(&accepts)
      end
    end

    # The tasks waiting here and in every scope below.
    def waiting_tasks
      children.flat_map do |child|
        (child.waiting? && child.step.is_a?(BPMN::Task) ? [child] : []) + child.waiting_tasks
      end
    end

    def waiting_automated_tasks
      waiting_tasks.select { |child| child.step.is_automated? }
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
        id:                 id,
        step_id:            step&.id,
        step_type:          step&.class&.name&.demodulize,
        attached_to_id:     attached_to_id,
        status:             status,
        started_at:         started_at,
        ended_at:           ended_at,
        variables:          variables.as_json,
        tokens_in:          tokens_in,
        tokens_out:         tokens_out,
        message_names:      message_names,
        signal_names:       signal_names,
        error_names:        error_names,
        escalation_names:   escalation_names,
        timer_expires_at:   timer_expires_at,
        timer_cycles_left:  timer_cycles_left,
        incident:           incident,
        condition:          condition,
        condition_disarmed: condition_disarmed,
        correlation_key:    correlation_key,
        loop_counter:       loop_counter,
        loop_items:         loop_items,
        children:           children.map { |child| child.as_json },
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
      chain.each_with_object({}.with_indifferent_access) { |execution, variables| variables.merge!(execution.variables) }
    end

    # True when a flow was taken more often than its targets have ended.
    def tokens_in_flight?
      taken = children.flat_map(&:tokens_out).tally
      arrived = children.select(&:ended?).flat_map(&:tokens_in).tally
      taken.any? { |flow_id, count| count > arrived.fetch(flow_id, 0) }
    end

    def map_input_variables
      return unless step&.input_mappings.present?
      step.input_mappings.each do |parameter|
        variables[parameter.target] = evaluate_expression(parameter.source)
      end
    end

    # What reaches the parent when this execution ends, as in Zeebe: with
    # output mappings, only those; otherwise its variables but the input
    # mappings, which are local to it. A call activity without
    # propagateAllChildVariables passes on only its output mappings. Output
    # mappings apply only on completion: a terminated execution passes on
    # its variables but its inputs, such as what its children passed up.
    def propagated_variables
      return variables if multi_instance_body? # its output collection and what its instances passed on

      if step&.output_mappings.present? && !terminated?
        step.output_mappings.to_h { |parameter| [parameter.target, evaluate_expression(parameter.source)] }
      elsif step.is_a?(CallActivity) && !step.propagate_all_child_variables?
        {}
      else
        variables.except(*Array(step&.input_mappings).map(&:target), *loop_locals)
      end
    end

    # An instance's item and loopCounter, which stay local to it.
    def loop_locals
      loop_counter ? [step.multi_instance.input_element, "loopCounter"].compact : []
    end

    def instances
      children.select(&:loop_counter)
    end

    # Starts the instances: all at once, or the first of a sequence. An empty
    # collection completes the body at once.
    def start_instances
      loop = step.multi_instance
      items = evaluate_expression(loop.input_collection)
      items = [] if items.nil?
      raise ExecutionError.new("The input collection of #{step.id} is not a list: #{items.inspect}.", execution: self) unless items.is_a?(Array)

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

    def result_to_variables(result)
      if step.respond_to?(:result_variable) && step.result_variable
        return { "#{step.result_variable}": result }
      else
        if result.is_a? Hash
          result
        else
          {}.tap { |h| h[step.id.underscore] = result }
        end
      end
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

  class ExecutionPrinter
    attr_accessor :execution

    def initialize(execution)
      @execution = execution
    end

    def print
      puts
      puts "#{execution.step.id} #{execution.status} * #{execution.tokens.join(', ')}"
      print_variables unless execution.variables.empty?
      print_children
      puts
    end

    def print_children
      puts
      execution.children.each_with_index do |child, index|
        print_child(child, index)
      end
    end

    def print_child(child, index)
      str = "#{index} #{child.step.class.name.demodulize} #{child.step.id}: #{child.status} #{JSON.pretty_generate(child.variables, { indent: '', object_nl: ' ' }) unless child.variables.empty? }".strip
      str = "#{str} * in: #{child.tokens_in.join(', ')}" if child.tokens_in.present?
      str = "#{str} * out: #{child.tokens_out.join(', ')}" if child.tokens_out.present?
      puts str
      child.children.each_with_index do |grandchild, grandindex|
        print_child(grandchild, "#{index}.#{grandindex}")
      end
    end

    def print_variables
      puts
      puts JSON.pretty_generate(execution.variables)
    end
  end
end
