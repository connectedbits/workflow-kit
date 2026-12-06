# frozen_string_literal: true

require "test_helper"

module BPMN
  # Compensation, as in Zeebe: a throw or end event runs the handlers of the
  # activities completed in its scope, and waits for them.
  describe "compensation" do
    # An activity and its compensation boundary event, linked to a handler.
    def compensable(id, handler, incoming:, outgoing:, task: "userTask", handler_task: "userTask", inside: "")
      <<~XML
        <bpmn:#{task} id="#{id}"><bpmn:incoming>#{incoming}</bpmn:incoming><bpmn:outgoing>#{outgoing}</bpmn:outgoing>#{inside}</bpmn:#{task}>
        <bpmn:boundaryEvent id="#{id}Compensation" attachedToRef="#{id}"><bpmn:compensateEventDefinition /></bpmn:boundaryEvent>
        <bpmn:#{handler_task} id="#{handler}" isForCompensation="true" />
        <bpmn:association id="#{id}Association" sourceRef="#{id}Compensation" targetRef="#{handler}" />
      XML
    end

    def flow(id, from, to, condition = nil)
      condition = "<bpmn:conditionExpression>#{condition}</bpmn:conditionExpression>" if condition
      %(<bpmn:sequenceFlow id="#{id}" sourceRef="#{from}" targetRef="#{to}">#{condition}</bpmn:sequenceFlow>)
    end

    let(:sources) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="Definitions" targetNamespace="http://bpmn.io/schema/bpmn">
          <bpmn:process id="Booking" isExecutable="true">
            <bpmn:startEvent id="Start"><bpmn:outgoing>ToHotel</bpmn:outgoing></bpmn:startEvent>
            #{flow("ToHotel", "Start", "BookHotel")}
            #{compensable("BookHotel", "CancelHotel", incoming: "ToHotel", outgoing: "ToFlight")}
            #{flow("ToFlight", "BookHotel", "BookFlight")}
            #{compensable("BookFlight", "CancelFlight", incoming: "ToFlight", outgoing: "ToCharge", handler_task: "manualTask")}
            #{flow("ToCharge", "BookFlight", "Charge")}
            <bpmn:userTask id="Charge"><bpmn:incoming>ToCharge</bpmn:incoming><bpmn:outgoing>ToGate</bpmn:outgoing></bpmn:userTask>
            #{flow("ToGate", "Charge", "Gate")}
            <bpmn:exclusiveGateway id="Gate" default="ToDone">
              <bpmn:incoming>ToGate</bpmn:incoming>
              <bpmn:outgoing>ToUndo</bpmn:outgoing><bpmn:outgoing>ToUndoHotel</bpmn:outgoing><bpmn:outgoing>ToDone</bpmn:outgoing>
            </bpmn:exclusiveGateway>
            #{flow("ToUndo", "Gate", "Undo", '=outcome = "failed"')}
            <bpmn:intermediateThrowEvent id="Undo">
              <bpmn:incoming>ToUndo</bpmn:incoming><bpmn:outgoing>ToFailed</bpmn:outgoing>
              <bpmn:compensateEventDefinition />
            </bpmn:intermediateThrowEvent>
            #{flow("ToFailed", "Undo", "Failed")}
            <bpmn:endEvent id="Failed"><bpmn:incoming>ToFailed</bpmn:incoming></bpmn:endEvent>
            #{flow("ToUndoHotel", "Gate", "UndoHotel", '=outcome = "no hotel"')}
            <bpmn:endEvent id="UndoHotel">
              <bpmn:incoming>ToUndoHotel</bpmn:incoming>
              <bpmn:compensateEventDefinition activityRef="BookHotel" />
            </bpmn:endEvent>
            #{flow("ToDone", "Gate", "Done")}
            <bpmn:endEvent id="Done"><bpmn:incoming>ToDone</bpmn:incoming></bpmn:endEvent>
            <bpmn:subProcess id="Aborting" triggeredByEvent="true">
              <bpmn:startEvent id="AbortStart"><bpmn:outgoing>ToAborted</bpmn:outgoing><bpmn:messageEventDefinition messageRef="Message_Abort" /></bpmn:startEvent>
              #{flow("ToAborted", "AbortStart", "Aborted")}
              <bpmn:endEvent id="Aborted"><bpmn:incoming>ToAborted</bpmn:incoming></bpmn:endEvent>
            </bpmn:subProcess>
          </bpmn:process>
          <bpmn:process id="Trip" isExecutable="true">
            <bpmn:startEvent id="TripStart"><bpmn:outgoing>ToSub</bpmn:outgoing></bpmn:startEvent>
            #{flow("ToSub", "TripStart", "Sub")}
            <bpmn:subProcess id="Sub">
              <bpmn:incoming>ToSub</bpmn:incoming><bpmn:outgoing>ToUndoTrip</bpmn:outgoing>
              <bpmn:startEvent id="SubStart"><bpmn:outgoing>ToReserve</bpmn:outgoing></bpmn:startEvent>
              #{flow("ToReserve", "SubStart", "Reserve")}
              #{compensable("Reserve", "Unreserve", incoming: "ToReserve", outgoing: "", handler_task: "manualTask")}
            </bpmn:subProcess>
            #{flow("ToUndoTrip", "Sub", "UndoTrip")}
            <bpmn:intermediateThrowEvent id="UndoTrip">
              <bpmn:incoming>ToUndoTrip</bpmn:incoming><bpmn:outgoing>ToAgain</bpmn:outgoing>
              <bpmn:compensateEventDefinition />
            </bpmn:intermediateThrowEvent>
            #{flow("ToAgain", "UndoTrip", "Again")}
            <bpmn:intermediateThrowEvent id="Again">
              <bpmn:incoming>ToAgain</bpmn:incoming><bpmn:outgoing>ToTripEnd</bpmn:outgoing>
              <bpmn:compensateEventDefinition />
            </bpmn:intermediateThrowEvent>
            #{flow("ToTripEnd", "Again", "TripEnd")}
            <bpmn:endEvent id="TripEnd"><bpmn:incoming>ToTripEnd</bpmn:incoming></bpmn:endEvent>
          </bpmn:process>
          <bpmn:process id="Seats" isExecutable="true">
            <bpmn:startEvent id="SeatsStart"><bpmn:outgoing>ToHold</bpmn:outgoing></bpmn:startEvent>
            #{flow("ToHold", "SeatsStart", "Hold")}
            #{compensable("Hold", "Release", incoming: "ToHold", outgoing: "ToUndoSeats", handler_task: "manualTask", inside: <<~LOOP)}
              <bpmn:multiInstanceLoopCharacteristics>
                <bpmn:extensionElements><zeebe:loopCharacteristics inputCollection="=seats" inputElement="seat" /></bpmn:extensionElements>
              </bpmn:multiInstanceLoopCharacteristics>
            LOOP
            #{flow("ToUndoSeats", "Hold", "UndoSeats")}
            <bpmn:endEvent id="UndoSeats">
              <bpmn:incoming>ToUndoSeats</bpmn:incoming>
              <bpmn:compensateEventDefinition />
            </bpmn:endEvent>
          </bpmn:process>
          <bpmn:process id="Holiday" isExecutable="true">
            <bpmn:startEvent id="HolidayStart"><bpmn:outgoing>ToBook</bpmn:outgoing></bpmn:startEvent>
            #{flow("ToBook", "HolidayStart", "Book")}
            #{compensable("Book", "CancelBook", incoming: "ToBook", outgoing: "ToWait")}
            #{flow("ToWait", "Book", "Wait")}
            <bpmn:userTask id="Wait"><bpmn:incoming>ToWait</bpmn:incoming></bpmn:userTask>
            <bpmn:subProcess id="CancelAll" triggeredByEvent="true">
              <bpmn:startEvent id="CancelStart"><bpmn:outgoing>ToUndoAll</bpmn:outgoing><bpmn:messageEventDefinition messageRef="Message_Cancel" /></bpmn:startEvent>
              #{flow("ToUndoAll", "CancelStart", "UndoAll")}
              <bpmn:endEvent id="UndoAll"><bpmn:incoming>ToUndoAll</bpmn:incoming><bpmn:compensateEventDefinition /></bpmn:endEvent>
            </bpmn:subProcess>
          </bpmn:process>
          <bpmn:message id="Message_Cancel" name="Cancel" />
          <bpmn:message id="Message_Abort" name="Abort" />
        </bpmn:definitions>
      XML
    end
    let(:context) { BPMN.new(sources) }

    def book(outcome)
      context.start(process_id: "Booking").tap do |execution|
        %w[BookHotel BookFlight].each { |id| execution.child_by_step_id(id).signal }
        execution.child_by_step_id("Charge").signal(outcome: outcome)
      end
    end

    it "should never arm a compensation boundary event, nor run a handler, without a throw" do
      execution = book("ok")
      _(execution).must_be :completed?
      _(execution.children.map { |child| child.step.id }).wont_include "BookHotelCompensation"
      _(execution.child_by_step_id("CancelHotel")).must_be_nil
    end

    it "should run the handlers of the completed activities, and wait for them" do
      execution = book("failed")
      handlers = execution.children.select(&:compensation_thrower_id).map { |child| child.step.id }
      _(handlers.sort).must_equal %w[CancelFlight CancelHotel]
      _(execution.child_by_step_id("CancelFlight")).must_be :completed?
      _(execution.child_by_step_id("Undo")).must_be :waiting?
      _(execution.child_by_step_id("Failed")).must_be_nil

      execution.child_by_step_id("CancelHotel").signal
      _(execution.child_by_step_id("Undo")).must_be :completed?
      _(execution.child_by_step_id("Failed")).must_be :completed?
      _(execution).must_be :completed?
    end

    it "should compensate only the activity an activityRef names" do
      execution = book("no hotel")
      _(execution.child_by_step_id("CancelFlight")).must_be_nil
      execution.child_by_step_id("CancelHotel").signal
      _(execution.child_by_step_id("UndoHotel")).must_be :completed?
      _(execution).must_be :completed?
    end

    it "should keep waiting through serialization" do
      execution = book("failed")
      restored = BPMN.new(sources).restore(execution.serialize)
      _(restored.child_by_step_id("BookHotel").compensated).must_equal true
      restored.child_by_step_id("CancelHotel").signal
      _(restored).must_be :completed?
    end

    it "should reach the activities inside a completed subprocess, once" do
      execution = context.start(process_id: "Trip")
      execution.child_by_step_id("Sub").child_by_step_id("Reserve").signal
      _(execution.children_by_step_id("Unreserve").size).must_equal 1
      _(execution.child_by_step_id("Again")).must_be :completed?
      _(execution).must_be :completed?
    end

    # Zeebe: "invoked only once, rather than for each item".
    it "should compensate a multi-instance activity once, as a whole" do
      execution = context.start(process_id: "Seats", variables: { seats: %w[1A 1B 1C] })
      execution.child_by_step_id("Hold").children.each(&:signal)
      _(execution.children_by_step_id("Release").count(&:completed?)).must_equal 1
      _(execution).must_be :completed?
    end

    # Camunda: an interrupting event subprocess "terminates a compensation handler".
    it "should end handlers and their thrower when an interrupting event subprocess starts" do
      execution = book("failed")
      execution.throw_message("Abort")
      _(execution.child_by_step_id("CancelHotel")).must_be :terminated?
      _(execution.child_by_step_id("Undo")).must_be :terminated?
      _(execution.child_by_step_id("Failed")).must_be_nil
      _(execution).must_be :completed?
    end

    it "should reach the scope around an event subprocess that throws it" do
      execution = context.start(process_id: "Holiday")
      execution.child_by_step_id("Book").signal
      execution.throw_message("Cancel")
      cancel = execution.child_by_step_id("CancelBook")
      _(cancel).must_be :waiting?
      _(execution.child_by_step_id("Wait")).must_be :terminated?
      cancel.signal
      _(execution.child_by_step_id("CancelAll").child_by_step_id("UndoAll")).must_be :completed?
      _(execution).must_be :completed?
    end
  end
end
