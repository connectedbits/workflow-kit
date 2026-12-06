# frozen_string_literal: true

module BPMN
  class Gateway < Step
    # As in Zeebe, a gateway none of whose flows can be taken (no condition
    # true, no default) raises an incident and waits. Signal it, with new
    # variables, to try again.
    def leave(execution)
      flows = outgoing_flows(execution)
      if flows.empty? && outgoing.any?
        execution.wait
        return execution.raise_incident("#{BPMN.element_name(self)}: no outgoing flow's condition is true, and it has no default flow.", element_id: id)
      end

      execution.end(outgoing.empty?)
      execution.take_all(flows)
    end

    def signal(execution)
      leave(execution)
    end

    def execute(execution)
      if converging?
        if enabled?(execution)
          return leave(execution)
        else
          execution.wait
        end
      else
        return leave(execution)
      end
    end

    #
    # Algorithm from https://researcher.watson.ibm.com/researcher/files/zurich-hvo/bpm2010-1.pdf
    #
    def enabled?(execution)
      filled = []
      empty = []

      incoming.each { |flow| execution.tokens_in.include?(flow.id) ? filled.push(flow) : empty.push(flow) }

      # Filled slots don't need to be searched for tokens
      index = 0
      while (index < filled.length)
        current_flow = filled[index]
        current_flow.source.incoming.each do |incoming_flow|
          filled.push(incoming_flow) unless filled.include?(incoming_flow) || incoming_flow.target == self
        end
        index = index + 1
      end

      # Empty slots need to be searched for tokens
      index = 0
      while (index < empty.length)
        current_flow = empty[index]
        current_flow.source.incoming.each do |incoming_flow|
          empty.push(incoming_flow) unless filled.include?(incoming_flow) || empty.include?(incoming_flow) || incoming_flow.target == self
        end
        index = index + 1
      end

      empty_ids = empty.map { |g| g.id }

      # If there are empty slots with tokens we need to wait
      return false if (empty_ids & execution.parent.tokens).length > 0
      return true
    end
  end

  class ExclusiveGateway < Gateway
    # RULE: Only one flow is taken
    def outgoing_flows(step_execution)
      super.first(1)
    end
  end

  class ParallelGateway < Gateway
    # RULE: All flows are taken
  end

  class InclusiveGateway < Gateway
    # RULE: All valid flows are taken
    # NOTE: Camunda 8 only support diverging but not converging inclusive gateways
  end

  class EventBasedGateway < Gateway
    #
    # An event can be caught as soon as it waits, before the gateway has
    # created the events after it (a listener can signal it from
    # `:execution_waited`). Once one has been caught, the rest aren't created
    # and their tokens are taken back.
    #
    def leave(execution)
      execution.end(false)
      flows = outgoing_flows(execution)
      execution.tokens_out.concat(flows.map(&:id)).uniq!

      targets = []
      flows.each_with_index do |flow, index|
        targets << execution.take(flow)
        next unless targets.any?(&:ended?)

        execution.tokens_out -= flows.drop(index + 1).map(&:id)
        execution.parent.has_ended(execution)
        break
      end
    end

    #
    # RULE: when an event created from an event gateway is caught,
    # all other waiting events must be canceled.
    #
    # `execution` is the event that was caught. Its siblings that entered
    # through this gateway's outgoing flows and are still waiting are the
    # events it raced against.
    def cancel_waiting_events(execution)
      flow_ids = outgoing.map(&:id)
      execution.parent.children.each do |sibling|
        next if sibling.equal?(execution) || !sibling.waiting?
        sibling.terminate if (sibling.tokens_in & flow_ids).any?
      end
    end
  end
end
