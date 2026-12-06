# frozen_string_literal: true

module BPMN
  class Task < Activity

    def automated?
      false
    end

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

    def form_key
      extension_elements&.form_definition&.form_key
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

    def task_type
      extension_elements&.task_definition&.type
    end

    def task_retries
      extension_elements&.task_definition&.retries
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
      service = execution.context.service(task_type) or return
      service.call(execution.visible_variables, headers || {})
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
  end

  class BusinessRuleTask < ServiceTask

    # A decision that matches nothing still decides.
    def completes_on_run?
      true
    end

    def decision_id
      extension_elements&.called_decision&.decision_id
    end

    def result_variable
      extension_elements&.called_decision&.result_variable
    end

    def run(execution)
      DMN.decide(decision_id, definitions: execution.context.dmn_definitions_by_decision_id(decision_id), variables: execution.visible_variables)
    end
  end
end
