# frozen_string_literal: true

require "test_helper"

module BPMN
  # What adopters ran into running real processes: services, jobs, timers,
  # and what Zeebe makes an incident.
  describe "adopter cases" do
    # A process of steps in a row, start to end, and any other elements.
    def chain(*steps, others: "", executable: true)
      ids = ["Start", *steps.map { |step| step[/id="([^"]+)"/, 1] }, "End"]
      flows = ids.each_cons(2).map { |from, to| %(<bpmn:sequenceFlow id="#{from}_#{to}" sourceRef="#{from}" targetRef="#{to}" />) }
      <<~XML
        <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
          #{others}
          <bpmn:process id="P" isExecutable="#{executable}">
            <bpmn:startEvent id="Start" />
            #{steps.join("\n")}
            <bpmn:endEvent id="End" />
            #{flows.join("\n")}
          </bpmn:process>
        </bpmn:definitions>
      XML
    end

    def service(id, type)
      %(<bpmn:serviceTask id="#{id}"><bpmn:extensionElements><zeebe:taskDefinition type="#{type}" /></bpmn:extensionElements></bpmn:serviceTask>)
    end

    describe "a service" do
      it "should complete its task whatever it returns but nil" do
        [{}, false, "", [], 0].each do |result|
          execution = BPMN.new(chain(service("Send", "send")), services: { "send" => ->(_, _) { result } }).start
          execution.run_automated_tasks
          _(execution.completed?).must_equal true, result.inspect
        end
        execution = BPMN.new(chain(service("Send", "send")), services: { "send" => ->(_, _) {} }).start
        execution.run_automated_tasks
        _(execution.child_by_step_id("Send")).must_be :waiting?
      end

      it "should get its own copy of the variables" do
        meddle = lambda do |variables, headers|
          variables["customer"]["email"] = "changed"
          variables["note"] << "!"
          headers["x"] = 1
          { "done" => true }
        end
        execution = BPMN.new(chain(service("Send", "send")), services: { "send" => meddle })
          .start(variables: { customer: { email: "a@b.c" }, note: +"hi" })
        execution.run_automated_tasks
        _(execution.variables["customer"]).must_equal({ "email" => "a@b.c" })
        _(execution.variables["note"]).must_equal "hi"
        _(execution.variables["done"]).must_equal true
      end

      describe "that raises" do
        def flaky(failures)
          calls = 0
          service = lambda do |_, _|
            calls += 1
            raise IOError, "mail server down" if calls <= failures

            { "sent" => calls }
          end
          [service, -> { calls }]
        end

        it "should be tried again, up to its task's retries" do
          service, calls = flaky(2)
          execution = BPMN.new(chain(service("Send", "send")), services: { "send" => service }).start
          execution.run_automated_tasks
          _(execution).must_be :completed?
          _(execution.variables["sent"]).must_equal 3
          _(calls.()).must_equal 3
        end

        it "should raise an incident once its retries run out, then wait to be resolved" do
          service, calls = flaky(4)
          task = %(<bpmn:serviceTask id="Send"><bpmn:extensionElements><zeebe:taskDefinition type="send" retries="2" /></bpmn:extensionElements></bpmn:serviceTask>)
          execution = BPMN.new(chain(task), services: { "send" => service }).start
          execution.run_automated_tasks
          send = execution.child_by_step_id("Send")
          _(send).must_be :waiting?
          _(send.incident["message"]).must_equal "ServiceTask Send: IOError: mail server down"
          _(send.incident["attempts"]).must_equal 2
          execution.run_automated_tasks
          _(calls.()).must_equal 2 # an incident isn't run again until it's resolved
          send.resolve_incident
          _(calls.()).must_equal 4
          _(send.incident).wont_be_nil
          send.resolve_incident
          _(calls.()).must_equal 5
          execution.run_automated_tasks
          _(execution).must_be :completed?
        end

        it "should let the tasks beside it run" do
          parallel = <<~XML
            <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
              <bpmn:process id="P" isExecutable="true">
                <bpmn:startEvent id="Start" />
                <bpmn:parallelGateway id="Fork" />
                #{service("Broken", "broken")}
                #{service("Fine", "fine")}
                <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Fork" />
                <bpmn:sequenceFlow id="f2" sourceRef="Fork" targetRef="Broken" />
                <bpmn:sequenceFlow id="f3" sourceRef="Fork" targetRef="Fine" />
              </bpmn:process>
            </bpmn:definitions>
          XML
          execution = BPMN.new(parallel, services: { "broken" => ->(_, _) { raise "no" }, "fine" => ->(_, _) { { "fine" => true } } }).start
          execution.run_automated_tasks
          _(execution.child_by_step_id("Broken")).must_be :incident?
          _(execution.child_by_step_id("Fine")).must_be :completed?
        end
      end

      it "should be found by a job type that's an expression" do
        execution = BPMN.new(chain(service("Send", "=channel + &quot;-send&quot;")), services: { "mail-send" => ->(_, _) { "sent" } })
          .start(variables: { channel: "mail" })
        execution.run_automated_tasks
        _(execution.variables["send"]).must_equal "sent"
      end
    end

    describe "a business rule task" do
      it "should be a job when it has a task definition, as in Zeebe" do
        rule = %(<bpmn:businessRuleTask id="Rate"><bpmn:extensionElements><zeebe:taskDefinition type="rate" /></bpmn:extensionElements></bpmn:businessRuleTask>)
        execution = BPMN.new(chain(rule), services: { "rate" => ->(_, _) { { "rate" => 3 } } }).start
        execution.run_automated_tasks
        _(execution).must_be :completed?
        _(execution.variables["rate"]).must_equal 3
      end

      it "should raise an incident for a decision no source has" do
        rule = %(<bpmn:businessRuleTask id="Rate"><bpmn:extensionElements><zeebe:calledDecision decisionId="Gone" resultVariable="r" /></bpmn:extensionElements></bpmn:businessRuleTask>)
        execution = BPMN.new(chain(rule)).start
        execution.run_automated_tasks
        task = execution.child_by_step_id("Rate")
        _(task).must_be :waiting?
        _(task.incident["message"]).must_equal 'BusinessRuleTask Rate: no DMN source given has decision "Gone".'
      end
    end

    it "should keep a script's null result in its result variable" do
      script = %(<bpmn:scriptTask id="Divide"><bpmn:extensionElements><zeebe:script expression="=a / b" resultVariable="ratio" /></bpmn:extensionElements></bpmn:scriptTask>)
      execution = BPMN.new(chain(script)).start(variables: { a: 1, b: 0 })
      execution.run_automated_tasks
      _(execution).must_be :completed?
      _(execution.variables).must_include "ratio"
      _(execution.variables["ratio"]).must_be_nil
    end

    it "should raise an incident for a call to a process that isn't there" do
      call = %(<bpmn:callActivity id="Call"><bpmn:extensionElements><zeebe:calledElement processId="Gone" /></bpmn:extensionElements></bpmn:callActivity>)
      execution = BPMN.new(chain(call)).start
      _(execution.child_by_step_id("Call").incident["message"]).must_equal 'CallActivity Call: no process "Gone" to call is among the sources.'
    end

    # Zeebe doesn't deploy a process that isn't executable, and loading
    # doesn't check one: its FEEL here doesn't parse.
    it "should raise an incident for a call to a process that isn't executable, or a subprocess in one" do
      unchecked = <<~XML
        <bpmn:process id="Draft" isExecutable="false">
          <bpmn:startEvent id="DraftStart" />
          <bpmn:subProcess id="DraftSub" />
          <bpmn:sequenceFlow id="Broken" sourceRef="DraftStart" targetRef="DraftSub"><bpmn:conditionExpression>=a = = b</bpmn:conditionExpression></bpmn:sequenceFlow>
        </bpmn:process>
      XML
      %w[Draft DraftSub].each do |called|
        call = %(<bpmn:callActivity id="Call"><bpmn:extensionElements><zeebe:calledElement processId="#{called}" /></bpmn:extensionElements></bpmn:callActivity>)
        execution = BPMN.new(chain(call, others: unchecked)).start
        _(execution.child_by_step_id("Call").incident["message"]).must_equal %(CallActivity Call: process "#{called}" isn't executable (isExecutable is false), so Zeebe wouldn't deploy it to be called.)
      end
    end

    describe "a correlation key that's null" do
      let(:xml) do
        message = %(<bpmn:message id="M" name="reply"><bpmn:extensionElements><zeebe:subscription correlationKey="=thread" /></bpmn:extensionElements></bpmn:message>)
        chain(%(<bpmn:intermediateCatchEvent id="Reply"><bpmn:messageEventDefinition messageRef="M" /></bpmn:intermediateCatchEvent>), others: message)
      end

      it "should raise an incident, and catch no message, as in Zeebe" do
        context = BPMN.new(xml)
        execution = context.start
        reply = execution.child_by_step_id("Reply")
        _(reply.incident["message"]).must_equal 'IntermediateCatchEvent Reply: its correlation key "=thread" is null.'
        context.throw_message("reply")
        _(reply).must_be :waiting?
      end
    end

    it "should end an activity's boundary events before telling the listener it ended" do
      boundary = %(<bpmn:boundaryEvent id="Timeout" attachedToRef="Approve"><bpmn:timerEventDefinition><bpmn:timeDuration>PT1H</bpmn:timeDuration></bpmn:timerEventDefinition></bpmn:boundaryEvent>)
      seen = nil
      BPMN.config.listener = lambda do |(event, details)|
        execution = details[:execution]
        next unless event == :execution_ended && execution&.step&.id == "Approve"

        seen = execution.parent.child_by_step_id("Timeout").status
      end
      execution = BPMN.new(chain(%(<bpmn:userTask id="Approve" />), others: "").sub("</bpmn:process>", "#{boundary}</bpmn:process>")).start
      execution.child_by_step_id("Approve").signal
      _(seen).must_equal "terminated"
    ensure
      BPMN.config.listener = nil
    end

    describe "a context shared by threads" do
      let(:xml) do
        timeout = <<~XML
          <bpmn:boundaryEvent id="Timeout" attachedToRef="Approve"><bpmn:timerEventDefinition><bpmn:timeDuration>PT1H</bpmn:timeDuration></bpmn:timerEventDefinition></bpmn:boundaryEvent>
          <bpmn:endEvent id="TimedOut" />
          <bpmn:sequenceFlow id="Timeout_TimedOut" sourceRef="Timeout" targetRef="TimedOut" />
        XML
        chain(service("Approve", "approve")).sub("</bpmn:process>", "#{timeout}</bpmn:process>")
      end

      # The daemon persona's race: a timer fired while the service ran, so
      # the instance took the timeout path and the approval's too.
      it "should let one thread act at a time" do
        context = BPMN.new(xml, services: { "approve" => ->(_, _) { sleep 0.2; { "approved" => true } } })
        execution = travel_to(Time.utc(2026, 1, 1)) { context.start }
        travel_to(Time.utc(2026, 1, 1, 2)) do
          worker = Thread.new { execution.run_automated_tasks }
          sleep 0.05 # the service is running
          context.check_timers
          worker.join
        end
        _(execution).must_be :completed?
        _(execution.child_by_step_id("End")).must_be :completed?
        _(execution.child_by_step_id("TimedOut")).must_be_nil
      end

      it "should let go of the executions that have ended" do
        context = BPMN.new(chain(%(<bpmn:userTask id="Wait" />)))
        done = context.start.tap { |execution| execution.child_by_step_id("Wait").signal }
        waiting = context.start
        _(context.forget_ended).must_equal [done]
        _(context.executions).must_equal [waiting]
      end
    end

    # Stands in for Rails' ActionController::Parameters, which isn't a Hash.
    def params(hash, permitted: true)
      Object.new.tap do |params|
        params.define_singleton_method(:permitted?) { permitted }
        params.define_singleton_method(:to_h) { permitted ? hash : raise(ArgumentError, "unpermitted parameters") }
      end
    end

    describe "Rails parameters" do
      let(:xml) { chain(%(<bpmn:userTask id="Form" />)) }

      it "should be taken as a Hash, in start and in signal" do
        execution = BPMN.new(xml).start(variables: params({ "plan" => "pro" }))
        execution.child_by_step_id("Form").signal(params({ "seats" => 3 }))
        _(execution.variables).must_equal({ "plan" => "pro", "seats" => 3 })
      end

      it "should refuse ones that weren't permitted, as strong parameters do" do
        execution = BPMN.new(xml).start
        _ { execution.child_by_step_id("Form").signal(params({ "admin" => true }, permitted: false)) }.must_raise ArgumentError
      end
    end

    describe "a multi-instance activity whose collection isn't a list" do
      let(:xml) do
        chain(<<~XML)
          <bpmn:userTask id="Review">
            <bpmn:multiInstanceLoopCharacteristics>
              <bpmn:extensionElements><zeebe:loopCharacteristics inputCollection="=reviewers" inputElement="reviewer" /></bpmn:extensionElements>
            </bpmn:multiInstanceLoopCharacteristics>
          </bpmn:userTask>
        XML
      end

      it "should raise an incident, as Zeebe does, and start once it is one" do
        execution = BPMN.new(xml).start
        review = execution.child_by_step_id("Review")
        _(review.incident["message"]).must_equal 'UserTask Review: its input collection "=reviewers" is null.'
        _(execution).wont_be :completed?
        review.signal(reviewers: %w[ann bob])
        _(review.incident).must_be_nil
        _(execution.waiting_tasks.map { |task| task.variables["reviewer"] }).must_equal %w[ann bob]
      end

      it "should start once the incident is resolved, with the collection set" do
        execution = BPMN.new(xml).start(variables: { reviewers: "ann" })
        review = execution.child_by_step_id("Review")
        _(review.incident["message"]).must_include 'is not a list: "ann"'
        execution.variables["reviewers"] = ["ann"]
        review.resolve_incident
        _(execution.waiting_tasks.size).must_equal 1
      end
    end

    # What docs/execution.md shows.
    describe "the execution guide" do
      it "should run until nothing more can run, leaving a job with no service waiting" do
        steps = [service("A", "a"), service("B", "b"), service("Job", "unregistered")]
        execution = BPMN.new(chain(*steps), services: { "a" => ->(_, _) { 1 }, "b" => ->(_, _) { 2 } }).start
        passes = 0
        loop do
          runnable = execution.waiting_automated_tasks.reject(&:incident?)
          execution.run_automated_tasks
          passes += 1
          break if execution.waiting_automated_tasks.reject(&:incident?) == runnable
        end
        _(execution.variables.slice("a", "b")).must_equal({ "a" => 1, "b" => 2 })
        _(execution.child_by_step_id("Job")).must_be :waiting?
        _(passes).must_equal 3
      end

      it "should tell the listener which instances a message reached, however it was thrown" do
        message = %(<bpmn:message id="M" name="go"><bpmn:extensionElements><zeebe:subscription correlationKey="=key" /></bpmn:extensionElements></bpmn:message>)
        context = BPMN.new(chain(%(<bpmn:intermediateCatchEvent id="Go"><bpmn:messageEventDefinition messageRef="M" /></bpmn:intermediateCatchEvent>), others: message))
        first, second, third = [1, 2, 3].map { |key| context.start(variables: { key: key }) }
        heard = []
        BPMN.config.listener = ->((event, details)) { heard << details[:executions] if event == :message_thrown }
        context.throw_message("go", correlation_key: 2)
        first.throw_message("go", correlation_key: 1)
        third.throw_message("go", correlation_key: 9)
        _(heard).must_equal [[second], [first], []]
        _([first, second, third].map(&:completed?)).must_equal [true, true, false]
      ensure
        BPMN.config.listener = nil
      end
    end

    describe "a timer" do
      def timer(text, kind: "timeDuration")
        chain(%(<bpmn:intermediateCatchEvent id="Wait"><bpmn:timerEventDefinition><bpmn:#{kind}>#{text}</bpmn:#{kind}></bpmn:timerEventDefinition></bpmn:intermediateCatchEvent>))
      end

      it "should raise an incident for a value that isn't a duration" do
        execution = BPMN.new(timer("=sla")).start(variables: { sla: "4 hours" })
        wait = execution.child_by_step_id("Wait")
        _(wait.incident["message"]).must_include "IntermediateCatchEvent Wait: its timer \"=sla\" gives no time"
        _(wait.timer_expires_at).must_be_nil
      end

      it "should refuse text it can't read when the model loads" do
        error = _ { BPMN.new(timer("4 days")) }.must_raise InvalidDefinitions
        _(error.message).must_include 'IntermediateCatchEvent Wait: its timer duration "4 days" can\'t be read'
      end

      it "should add days on the context's wall clock, whatever the machine's zone" do
        due = %w[UTC Asia/Tokyo America/Los_Angeles].map do |machine|
          zone = ENV.fetch("TZ", nil)
          ENV["TZ"] = machine
          travel_to(Time.utc(2026, 3, 7, 14)) do # 09:00 in New York, the day before summer time
            BPMN.new(timer("P1D"), time_zone: "America/New_York").start.child_by_step_id("Wait").timer_expires_at
          ensure
            ENV["TZ"] = zone
          end
        end
        _(due.uniq).must_equal [Time.utc(2026, 3, 8, 13)] # 09:00 in New York, in summer time
      end

      it "should read a FEEL date and time with no zone in the context's zone" do
        travel_to(Time.utc(2026, 3, 1)) do
          execution = BPMN.new(timer('=date and time("2026-03-10T09:00:00")', kind: "timeDate"), time_zone: "America/New_York").start
          _(execution.child_by_step_id("Wait").timer_expires_at).must_equal Time.utc(2026, 3, 10, 13)
        end
      end
    end

    describe "a long-running instance" do
      it "should not slow down step by step as its history grows" do
        xml = <<~XML
          <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="d">
            <bpmn:process id="P" isExecutable="true">
              <bpmn:startEvent id="Start" />
              <bpmn:exclusiveGateway id="Join" />
              <bpmn:userTask id="Work" />
              <bpmn:exclusiveGateway id="More" default="again" />
              <bpmn:endEvent id="End" />
              <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Join" />
              <bpmn:sequenceFlow id="f2" sourceRef="Join" targetRef="Work" />
              <bpmn:sequenceFlow id="f3" sourceRef="Work" targetRef="More" />
              <bpmn:sequenceFlow id="done" sourceRef="More" targetRef="End"><bpmn:conditionExpression>=n &gt;= 300</bpmn:conditionExpression></bpmn:sequenceFlow>
              <bpmn:sequenceFlow id="again" sourceRef="More" targetRef="Join" />
            </bpmn:process>
          </bpmn:definitions>
        XML
        started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
        execution = BPMN.new(xml).start(variables: { n: 0 })
        300.times { |n| execution.waiting_tasks.first.signal(n: n + 1) }
        _(execution).must_be :completed?
        # Every step searched its siblings for the step it was attached to,
        # and those searches searched theirs: 300 took about 10 seconds.
        _(::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started).must_be :<, 2
      end
    end

    describe "resolving an incident that isn't on a task" do
      def definitions(body, others: "")
        <<~XML
          <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
            #{others}
            <bpmn:process id="P" isExecutable="true">#{body}</bpmn:process>
          </bpmn:definitions>
        XML
      end

      it "should take a gateway's flow once one's condition is true" do
        execution = BPMN.new(definitions(<<~XML)).start(variables: { amount: 0 })
          <bpmn:startEvent id="Start" />
          <bpmn:exclusiveGateway id="Big" />
          <bpmn:endEvent id="End" />
          <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Big" />
          <bpmn:sequenceFlow id="f2" sourceRef="Big" targetRef="End"><bpmn:conditionExpression>=amount &gt; 1</bpmn:conditionExpression></bpmn:sequenceFlow>
        XML
        gateway = execution.child_by_step_id("Big")
        gateway.resolve_incident
        _(gateway.incident["message"]).must_include "no outgoing flow's condition is true" # raised again
        execution.variables["amount"] = 5
        execution.incidents.each(&:resolve_incident)
        _(execution).must_be :completed?
      end

      it "should evaluate a catching event's correlation key, or timer, again" do
        message = %(<bpmn:message id="M" name="paid"><bpmn:extensionElements><zeebe:subscription correlationKey="=orderId" /></bpmn:extensionElements></bpmn:message>)
        execution = BPMN.new(chain(
          %(<bpmn:intermediateCatchEvent id="Paid"><bpmn:messageEventDefinition messageRef="M" /></bpmn:intermediateCatchEvent>),
          %(<bpmn:intermediateCatchEvent id="Wait"><bpmn:timerEventDefinition><bpmn:timeDuration>=wait</bpmn:timeDuration></bpmn:timerEventDefinition></bpmn:intermediateCatchEvent>),
          others: message,
        )).start
        paid = execution.child_by_step_id("Paid")
        _(paid.incident["message"]).must_include "correlation key"
        execution.variables["orderId"] = 7
        execution.incidents.each(&:resolve_incident)
        _(paid.incident).must_be_nil
        _(paid.message_names).must_equal ["paid"]
        execution.throw_message("paid", correlation_key: 7)
        wait = execution.child_by_step_id("Wait")
        _(wait.incident["message"]).must_include "gives no time"
        execution.variables["wait"] = "PT1M"
        wait.resolve_incident
        _(wait.incident).must_be_nil
        _(wait.timer_expires_at).wont_be_nil
      end

      it "should look for a call activity's process again" do
        sub = %(<bpmn:process id="Sub" isExecutable="true"><bpmn:startEvent id="SubStart" /></bpmn:process>)
        execution = BPMN.new(chain(<<~XML, others: sub)).start(process_id: "P", variables: { target: "Missing" })
          <bpmn:callActivity id="Call"><bpmn:extensionElements><zeebe:calledElement processId="=target" /></bpmn:extensionElements></bpmn:callActivity>
        XML
        call = execution.child_by_step_id("Call")
        _(call.incident["message"]).must_include '"Missing"'
        call.variables["target"] = "Sub" # the call's own, which it was started with
        call.resolve_incident
        _(execution).must_be :completed?
      end

      it "should throw an error that nothing caught again" do
        execution = BPMN.new(definitions(<<~XML, others: %(<bpmn:error id="E" errorCode="boom" />))).start
          <bpmn:startEvent id="Start" />
          <bpmn:endEvent id="Fail"><bpmn:errorEventDefinition errorRef="E" /></bpmn:endEvent>
          <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Fail" />
        XML
        fail = execution.child_by_step_id("Fail")
        fail.resolve_incident
        _(fail.incident["message"]).must_equal 'Error "boom" was thrown, but nothing catches it.'
        _(execution).wont_be :completed?
      end
    end
  end
end
