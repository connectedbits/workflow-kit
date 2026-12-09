# frozen_string_literal: true

require "test_helper"

module BPMN
  # Where an instance is and what it waits for, and its user tasks'
  # assignment and dates, as an operator sees them.
  describe "instance status" do
    # A user task, with a message, a timer and a signal boundary event on it,
    # and its assignment and dates as given.
    def review(assignment: "", schedule: "", priority: nil)
      <<~XML
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
          <bpmn:message id="Msg" name="withdrawn"><bpmn:extensionElements><zeebe:subscription correlationKey="=order_id" /></bpmn:extensionElements></bpmn:message>
          <bpmn:signal id="Sig" name="shutdown" />
          <bpmn:process id="P" isExecutable="true">
            <bpmn:startEvent id="Start" />
            <bpmn:userTask id="Review">
              <bpmn:extensionElements>
                #{"<zeebe:assignmentDefinition #{assignment} />" unless assignment.empty?}
                #{"<zeebe:taskSchedule #{schedule} />" unless schedule.empty?}
                #{%(<zeebe:priorityDefinition priority="#{priority}" />) if priority}
              </bpmn:extensionElements>
            </bpmn:userTask>
            <bpmn:boundaryEvent id="Withdrawn" attachedToRef="Review"><bpmn:messageEventDefinition messageRef="Msg" /></bpmn:boundaryEvent>
            <bpmn:boundaryEvent id="Late" attachedToRef="Review" cancelActivity="false"><bpmn:timerEventDefinition><bpmn:timeDuration>PT1H</bpmn:timeDuration></bpmn:timerEventDefinition></bpmn:boundaryEvent>
            <bpmn:boundaryEvent id="Shutdown" attachedToRef="Review"><bpmn:signalEventDefinition signalRef="Sig" /></bpmn:boundaryEvent>
            <bpmn:endEvent id="End" />
            <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Review" />
            <bpmn:sequenceFlow id="f2" sourceRef="Review" targetRef="End" />
          </bpmn:process>
        </bpmn:definitions>
      XML
    end

    def start(xml, variables = {})
      BPMN.new(xml).start(variables: { order_id: 7 }.merge(variables))
    end

    it "should list the steps it waits at, and what each waits for" do
      travel_to(Time.utc(2026, 12, 6, 9)) do
        execution = start(review)
        _(execution.waiting_steps.map { |step| step.step.id }).must_equal %w[Review Withdrawn Late Shutdown]

        subscriptions = execution.subscriptions.map { |s| [s.type, s.name, s.correlation_key, s.due_at, s.execution.step.id] }
        _(subscriptions).must_equal [
          [:message, "withdrawn", "7", nil, "Withdrawn"],
          [:timer, nil, nil, Time.utc(2026, 12, 6, 10), "Late"],
          [:signal, "shutdown", nil, nil, "Shutdown"],
        ]
      end
    end

    it "should fire timers by the clock FEEL is given" do
      now = Time.utc(2026, 12, 6, 9)
      FEEL.config.clock = -> { now }
      execution = start(review)
      _(execution.next_timer_expires_at).must_equal Time.utc(2026, 12, 6, 10)
      now = Time.utc(2026, 12, 6, 10)
      execution.check_expired_timers
      _(execution.child_by_step_id("Late")).must_be :completed?
    ensure
      FEEL.config.clock = nil
    end

    it "should list nothing once it has ended" do
      execution = start(review)
      execution.child_by_step_id("Review").signal
      _(execution.completed?).must_equal true
      _(execution.waiting_steps).must_be_empty
      _(execution.subscriptions).must_be_empty
    end

    it "should evaluate a user task's assignment and dates when it activates, as Zeebe does" do
      xml = review(
        assignment: %(assignee="=owner" candidateGroups="=[team, &quot;leads&quot;]" candidateUsers="ann, bo"),
        schedule:   %(dueDate="=date and time(&quot;2026-12-24T09:00:00Z&quot;)" followUpDate="2026-12-20T09:00:00+01:00"),
      )
      execution = start(xml, owner: "cy", team: "ops")
      task = execution.child_by_step_id("Review")
      _(task.assignee).must_equal "cy"
      _(task.candidate_groups).must_equal %w[ops leads]
      _(task.candidate_users).must_equal %w[ann bo]
      _(task.due_date).must_equal Time.utc(2026, 12, 24, 9)
      _(task.follow_up_date).must_equal Time.utc(2026, 12, 20, 8)

      # Kept as evaluated then, and through a save.
      execution.variables["owner"] = "di"
      restored = BPMN.new(xml).restore(execution.serialize)
      _(restored.child_by_step_id("Review").assignee).must_equal "cy"
      _(restored.child_by_step_id("Review").due_date).must_equal Time.utc(2026, 12, 24, 9)
    end

    it "should leave out what the task doesn't have, or what is null" do
      task = start(review(assignment: %(assignee="=nobody"))).child_by_step_id("Review")
      _([task.assignee, task.candidate_groups, task.due_date]).must_equal [nil, nil, nil]
      _(task.incident?).must_equal false
      _(start(review).assignee).must_be_nil # not a user task
    end

    it "should make a value of the wrong type an incident, and evaluate it again once resolved" do
      execution = start(review(assignment: %(assignee="=owner")), owner: 42)
      task = execution.child_by_step_id("Review")
      _(task.incident["message"]).must_equal "UserTask Review: its assignee should be text, but is 42."
      _(task.waiting?).must_equal true

      task.variables["owner"] = "cy"
      task.resolve_incident
      _(task.incident?).must_equal false
      _(task.assignee).must_equal "cy"

      task = start(review(schedule: %(dueDate="2026-12-24T09:00:00"))).child_by_step_id("Review")
      _(task.incident["message"]).must_equal 'UserTask Review: its due_date should be a date and time with an offset, but is "2026-12-24T09:00:00".'
      task = start(review(schedule: %(dueDate="=date and time(&quot;2026-12-24T09:00:00&quot;)"))).child_by_step_id("Review")
      _(task.incident["message"]).must_match(/its due_date should be a date and time with an offset/)
    end

    it "should evaluate a task saved before its assignment was kept when asked" do
      xml = review(assignment: %(assignee="=owner"))
      state = JSON.parse(start(xml, owner: "cy").serialize)
      state["children"].each { |child| child.delete("user_task") }
      _(BPMN.new(xml).restore(state).child_by_step_id("Review").assignee).must_equal "cy"
    end

    describe "priority, as Zeebe gives a Camunda user task" do
      it "should be 50 when the model gives none" do
        _(start(review).child_by_step_id("Review").priority).must_equal 50
      end

      it "should take a whole number from 0 to 100, as written or from an expression" do
        _(start(review(priority: "80")).child_by_step_id("Review").priority).must_equal 80
        _(start(review(priority: "=urgency * 10"), urgency: 3).child_by_step_id("Review").priority).must_equal 30
        _(start(review(priority: "=0")).child_by_step_id("Review").priority).must_equal 0
      end

      it "should evaluate it for a task saved before priorities were kept" do
        xml = review(priority: "=urgency * 10")
        state = JSON.parse(start(xml, urgency: 4).serialize)
        state["children"].each { |child| child["user_task"]&.delete("priority") }
        _(BPMN.new(xml).restore(state).child_by_step_id("Review").priority).must_equal 40
      end

      it "should make one out of range, or that isn't a whole number, an incident" do
        { "=101" => "101", "=2.5" => "2.5", "high" => '"high"' }.each do |priority, shown|
          task = start(review(priority: priority)).child_by_step_id("Review")
          _(task.incident["message"]).must_equal "UserTask Review: its priority should be a whole number from 0 to 100, but is #{shown}.", priority
        end
      end
    end

    it "should print to the stream it's given" do
      io = StringIO.new
      start(review).print(io)
      _(io.string).must_include "Review: waiting"
    end

    it "should print each step's name after its id, unless it's the id again" do
      io = StringIO.new
      BPMN.new([fixture_source("hello_world.bpmn"), fixture_source("choose_greeting.dmn")]).start.print(io)
      _(io.string).must_include %(HelloWorld "Hello World" started)
      _(io.string).must_include %(1 UserTask IntroduceYourself "Introduce Yourself": waiting)
      _(io.string).must_include %(0 StartEvent Start: completed) # named "Start"
    end
  end
end
