# frozen_string_literal: true

require "test_helper"

class GreetingService
  def call(variables, headers)
    "👋 #{headers["greeting"]} #{variables["name"]}!"
  end
end

module BPMN
  describe Task do
    let(:sources) { fixture_source("task_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("TaskTest") }
      let(:task) { process.element_by_id("Task") }

      it "should parse the task" do
        _(task).wont_be_nil
      end
    end

    describe :execution do
      before { @execution = context.start }

      let(:execution) { @execution }
      let(:task) { execution.child_by_step_id("Task") }

      it "should start the process" do
        _(execution.started?).must_equal true
        _(task.waiting?).must_equal true
      end

      describe :signal do
        before { task.signal }

        it "should end the process" do
          _(execution.completed?).must_equal true
          _(task.completed?).must_equal true
        end
      end
    end
  end

  describe UserTask do
    let(:process) { BPMN.new(fixture_source("extension_elements_test.bpmn")).process_by_id("ZeebeExtensionsTest") }
    let(:user_task) { process.element_by_id("UserTask") }

    it "should give its form, assignment and schedule from its Zeebe extensions" do
      _(user_task.form_key).must_equal "some_form"
      _(user_task.assignee).must_equal "bill@somewhere.com"
      _(user_task.candidate_groups).must_equal "maintenance"
      _(user_task.candidate_users).must_equal "bill@somewhere.com jill@somewhere.com"
      _(user_task.due_date).must_equal %(=now() + duration("PT8H"))
      _(user_task.follow_up_date).must_equal %(=now() + duration("PT2D"))
    end

    it "should give the form it names, by form id or external reference" do
      xml = fixture_source("extension_elements_test.bpmn").sub(%(<zeebe:formDefinition formKey="some_form" />), %(<zeebe:userTask /><zeebe:formDefinition formId="invoice" bindingType="versionTag" versionTag="v2" />))
      task = BPMN.new(xml).process_by_id("ZeebeExtensionsTest").element_by_id("UserTask")
      _([task.form_key, task.form_id, task.form_binding_type, task.form_version_tag]).must_equal [nil, "invoice", "versionTag", "v2"]
      xml = fixture_source("extension_elements_test.bpmn").sub(%(<zeebe:formDefinition formKey="some_form" />), %(<zeebe:formDefinition externalReference="https://forms.example/review" />))
      _(BPMN.new(xml).process_by_id("ZeebeExtensionsTest").element_by_id("UserTask").external_reference).must_equal "https://forms.example/review"
    end

    it "should give nil for each without extensions" do
      bare = UserTask.new(id: "Bare")
      _([bare.form_key, bare.form_id, bare.form_binding_type, bare.form_version_tag, bare.external_reference, bare.assignee, bare.candidate_groups, bare.candidate_users, bare.due_date, bare.follow_up_date, bare.priority].compact).must_be_empty
    end

    it "should give a service task's retries" do
      _(process.element_by_id("ServiceTask").task_retries).must_equal "3"
      _(ServiceTask.new(id: "Bare").task_retries).must_be_nil
    end
  end

  describe ServiceTask do
    let(:sources) { fixture_source("service_task_test.bpmn") }
    let(:context) { BPMN.new(sources, services: { "ServiceTask" => GreetingService }) }

    describe :definition do
      let(:process) { context.process_by_id("ServiceTaskTest") }
      let(:service_task) { process.element_by_id("ServiceTask") }

      it "should parse the service task" do
        _(service_task.task_type).must_equal "ServiceTask"
        _(service_task.headers).wont_be_empty
      end
    end

    describe :execution do
      before do
        @execution = context.start(variables: { name: "Eric" })
        service_task.run
      end

      let(:execution) { @execution }
      let(:service_task) { execution.child_by_step_id("ServiceTask") }

      it "should run the service task" do
        _(execution.completed?).must_equal true
        _(service_task.completed?).must_equal true
        _(execution.variables["service_task"]).must_equal "👋 Bonjour Eric!"
        _(service_task.variables["service_task"]).must_equal "👋 Bonjour Eric!"
      end
    end

    describe "services" do
      def run_with(services, configured: {})
        BPMN.config.services = configured
        execution = BPMN.new(sources, services: services).start(variables: { name: "Eric" })
        execution.child_by_step_id("ServiceTask").run
        execution
      ensure
        BPMN.config.services = {}
      end

      it "should take a callable, a class of them, or one configured for every context" do
        _(run_with({ "ServiceTask" => ->(variables, _headers) { "hi #{variables["name"]}" } }).variables["service_task"]).must_equal "hi Eric"
        _(run_with({ ServiceTask: GreetingService }).variables["service_task"]).must_equal "👋 Bonjour Eric!"
        _(run_with({}, configured: { "ServiceTask" => GreetingService }).variables["service_task"]).must_equal "👋 Bonjour Eric!"
      end

      it "should leave the task waiting for a worker when no service has its type" do
        execution = run_with({})
        _(execution.child_by_step_id("ServiceTask").waiting?).must_equal true
        execution.child_by_step_id("ServiceTask").signal("done by a worker")
        _(execution.completed?).must_equal true
      end

      it "should never take a Ruby class the model names" do
        xml = fixture_source("service_task_test.bpmn").sub(/type="ServiceTask"/, 'type="GreetingService"')
        execution = BPMN.new(xml).start(variables: { name: "Eric" })
        execution.child_by_step_id("ServiceTask").run
        _(execution.child_by_step_id("ServiceTask").waiting?).must_equal true
      end
    end
  end

  describe ScriptTask do
    let(:sources) { fixture_source("script_task_test.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("ScriptTaskTest") }
      let(:script_task) { process.element_by_id("ScriptTask") }

      it "should parse the script task" do
        _(script_task.script).wont_be_nil
        _(script_task.script).must_equal "=\"👋 Hello \" + name + \" from ScriptTask!\""
      end
    end

    describe :execution do
      before do
        @execution = context.start(variables: { name: "Eric" })
        script_task.run
      end

      let(:execution) { @execution }
      let(:script_task) { execution.child_by_step_id("ScriptTask") }

      it "should run the script task" do
        _(execution.completed?).must_equal true
        _(script_task.completed?).must_equal true
        _(execution.variables["greeting"]).must_equal "👋 Hello Eric from ScriptTask!"
        _(script_task.variables["greeting"]).must_equal "👋 Hello Eric from ScriptTask!"
      end
    end
  end

  describe BusinessRuleTask do
    let(:sources) { [fixture_source("business_rule_task_test.bpmn"), fixture_source("dish.dmn")] }
    let(:context) { Context.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("BusinessRuleTaskTest") }
      let(:business_rule_task) { process.element_by_id("BusinessRuleTask") }

      it "should parse the business rule task" do
        _(business_rule_task.decision_id).wont_be_nil
        _(business_rule_task.decision_id).must_equal "Dish"
      end
    end

    describe :execution do
      before do
        @execution = context.start(variables: { season: "Spring", guests: 7 })
        business_rule_task.run
      end

      let(:execution) { @execution }
      let(:business_rule_task) { execution.child_by_step_id("BusinessRuleTask") }

      it "should run the business rule task" do
        _(execution.completed?).must_equal true
        _(business_rule_task.completed?).must_equal true
        _(business_rule_task.variables["result"]).must_equal "Steak"
      end
    end
  end
end
