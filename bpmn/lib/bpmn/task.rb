# frozen_string_literal: true

module BPMN
  class Task < Activity

    def manual?
      true
    end

    def execute(execution)
      execution.wait
    end

    def signal(execution)
      leave(execution)
    end
  end

  class UserTask < Task
    # Its assignment, dates and priority, as Zeebe reads each: a static
    # value, or an expression after "=". Candidates given statically are a
    # comma-separated list; dates are ISO 8601 date-times with an offset; a
    # priority is a whole number from 0 to 100.
    PROPERTIES = {
      "assignee"         => :text,
      "candidate_groups" => :list,
      "candidate_users"  => :list,
      "due_date"         => :time,
      "follow_up_date"   => :time,
      "priority"         => :priority,
    }.freeze

    # A task with no priority has Zeebe's.
    DEFAULT_PRIORITY = 50

    def execute(execution)
      assign(execution)
      execution.wait
    end

    # Evaluates its assignment and dates for the execution and keeps them
    # (Execution#assignee, ...), as Zeebe does when a user task activates. A
    # value it can't evaluate, or of the wrong type, is an incident, as in
    # Zeebe; resolving the incident evaluates them again.
    def assign(execution)
      execution.user_task = properties(execution)
    rescue StandardError => e
      execution.raise_incident("#{BPMN.element_name(self)}: #{e.message}", element_id: id)
    end

    # Its assignment and dates evaluated for the execution: text, lists of
    # text, and ISO 8601 text for dates. Leaves out those it doesn't have,
    # and those that evaluate to null. Raises for one it can't evaluate.
    def properties(execution)
      PROPERTIES.each_with_object({}) do |(name, kind), properties|
        text = public_send(name)
        next if text.to_s.strip.empty?

        value = if BPMN.feel?(text)
          begin
            execution.evaluate_expression(text)
          rescue StandardError => e
            raise ExecutionError, "its #{name} #{text.inspect} failed: #{e.message}"
          end
        else
          kind == :list ? text.split(",").map(&:strip).reject(&:empty?) : text
        end
        properties[name] = property(name, value, kind) unless value.nil?
      end
    end

    # The form the task names, one of three ways as in Zeebe: a form key (a
    # job worker user task's), a linked Camunda form's id, with its binding
    # type and version tag, or an external reference, such as a URL.
    def form_key
      extension_elements&.form_definition&.form_key
    end

    def form_id
      extension_elements&.form_definition&.form_id
    end

    def form_binding_type
      extension_elements&.form_definition&.binding_type
    end

    def form_version_tag
      extension_elements&.form_definition&.version_tag
    end

    def external_reference
      extension_elements&.form_definition&.external_reference
    end

    def assignee
      extension_elements&.assignment_definition&.assignee
    end

    def candidate_groups
      extension_elements&.assignment_definition&.candidate_groups
    end

    def candidate_users
      extension_elements&.assignment_definition&.candidate_users
    end

    def due_date
      extension_elements&.task_schedule&.due_date
    end

    def follow_up_date
      extension_elements&.task_schedule&.follow_up_date
    end

    def priority
      extension_elements&.priority_definition&.priority
    end

    private

    # The value as kept, or raises when it isn't of the kind Zeebe takes.
    def property(name, value, kind)
      kept = case kind
      when :text then value if value.is_a?(String)
      when :list then value if value.is_a?(Array) && value.all?(String)
      when :time then iso8601(value)
      when :priority then priority_value(value)
      end
      return kept unless kept.nil?

      expected = { text: "text", list: "a list of text", time: "a date and time with an offset", priority: "a whole number from 0 to 100" }.fetch(kind)
      raise ExecutionError, "its #{name} should be #{expected}, but is #{value.inspect}."
    end

    # A whole number from 0 to 100, given as a number or as text; nil for
    # anything else.
    def priority_value(value)
      number = value.is_a?(String) && value.strip.match?(/\A\d+\z/) ? value.strip.to_i : value
      number.to_i if number.is_a?(Numeric) && !number.is_a?(Complex) && number == number.to_i && (0..100).cover?(number)
    end

    # A date and time as ISO 8601 text, nil for anything else.
    def iso8601(value)
      case value
      when FEEL::DateAndTime then value.to_time.iso8601(6) unless value.time.local?
      when Time then value.iso8601(6)
      when /(Z|[+-]\d\d:?\d\d)\z/i then Time.iso8601(value).iso8601(6)
      end
    rescue ArgumentError
      nil
    end
  end

  class ServiceTask < Task
    def automated?
      true
    end

    # A service that returns nothing hasn't finished: the task waits for a
    # signal.
    def completes_on_run?
      false
    end

    def manual?
      false
    end

    def execute(execution)
      execution.wait
    end

    # The job type, as written: an expression (`=...`) is evaluated when the
    # task runs (see #job_type).
    def task_type
      extension_elements&.task_definition&.type
    end

    # The job type for an execution: the task type, or its value when it's
    # an expression.
    def job_type(execution)
      type = task_type.to_s.strip
      type.start_with?("=") ? execution.evaluate_expression(type).to_s : type
    end

    def task_retries
      extension_elements&.task_definition&.retries
    end

    # How many times the engine tries its service before an incident: the
    # task's retries, 3 by default as in Zeebe.
    def attempts
      retries = task_retries.to_s.strip
      retries.match?(/\A\d+\z/) ? [retries.to_i, 1].max : 3
    end

    def headers
      extension_elements&.task_headers&.headers
    end

    # The service registered for its type does the work (see
    # Configuration#services). A type with none is a job for a worker
    # outside the engine, as in Zeebe: the task waits for its signal. The
    # type names a service, never a Ruby class, so a model can't choose
    # what code runs.
    def run(execution)
      service = execution.context.service(job_type(execution)) or return
      service.call(BPMN.copy(execution.visible_variables), BPMN.copy(headers || {}))
    end
  end

  # A send task is a job worker, like a service task, as in Zeebe.
  class SendTask < ServiceTask
  end

  # A manual task is done outside the engine: it completes at once, as in
  # Zeebe.
  class ManualTask < Task
    def execute(execution)
      leave(execution)
    end
  end

  # A receive task waits for its message, like a message catch event:
  # `throw_message` with the message's name and the correlation key
  # evaluated when the task was entered completes it, with the message's
  # variables.
  class ReceiveTask < Task
    attr_accessor :message_ref, :message

    def initialize(attributes = {})
      super(attributes.except(:message_ref))

      @message_ref = attributes[:message_ref]
    end

    def catcher?
      true
    end

    def execute(execution)
      execution.message_names.push message&.name
      key = message&.correlation_key
      execution.correlation_key = execution.evaluate_expression(key)&.to_s if key
      execution.wait
      execution.raise_incident("#{BPMN.element_name(self)}: its correlation key #{key.inspect} is null.", element_id: id) if key && execution.correlation_key.nil?
    end
  end

  class ScriptTask < ServiceTask

    # A script's result is its value, whatever it is, so it never waits.
    def completes_on_run?
      true
    end

    def script
      extension_elements&.script&.expression
    end

    def result_variable
      extension_elements&.script&.result_variable
    end

    def run(execution)
      execution.evaluate_expression(script)
    end

    # A script gives the same answer each time: one that fails is an incident
    # at once, as in Zeebe.
    def attempts
      1
    end
  end

  class BusinessRuleTask < ServiceTask

    def decision_id
      extension_elements&.called_decision&.decision_id
    end

    def result_variable
      extension_elements&.called_decision&.result_variable
    end

    # A decision that matches nothing still decides. With a
    # zeebe:taskDefinition rather than a called decision, it's a job, done
    # by a service as a service task is, as in Zeebe.
    def completes_on_run?
      decision_id ? true : false
    end

    # A decision fails the same way each time; a job is retried.
    def attempts
      decision_id ? 1 : super
    end

    def run(execution)
      return super unless decision_id

      id = decision_id.start_with?("=") ? execution.evaluate_expression(decision_id).to_s : decision_id
      definitions = execution.context.dmn_definitions_by_decision_id(id)
      unless definitions
        execution.raise_incident("#{BPMN.element_name(self)}: no DMN source given has decision #{id.inspect}.", element_id: self.id, decision_id: id)
        return
      end
      value = DMN.decide(id, definitions: definitions, variables: execution.visible_variables)
      execution.legacy?("decision_outputs") ? outputs_by_name(definitions.decisions.find { |decision| decision.id == id }, value) : value
    end

    private

    # A single-output table's value as 0.5.0 gave it, a hash of the output
    # by its name (a dotted one nested), for an instance started then (see
    # Migrations). A multiple hit policy gives a list of those.
    def outputs_by_name(decision, value)
      table = decision&.decision_table
      return value unless table&.outputs&.one?

      name = table.outputs.first.name.to_s.strip
      name = decision.variable_name if name.empty?
      wrap = ->(one) { one.nil? ? nil : name.split(".").reverse.reduce(one) { |inner, key| { key => inner } } }
      multiple = %i[collect rule_order output_order].include?(table.hit_policy) && !(table.hit_policy == :collect && table.aggregation)
      multiple && value.is_a?(Array) ? value.map(&wrap) : wrap.call(value)
    end
  end
end
