# frozen_string_literal: true

require "test_helper"

module BPMN

  describe "IO Mapping" do
    let(:sources) { fixture_source("io_mapping.bpmn") }
    let(:context) { BPMN.new(sources) }

    describe :definition do
      let(:process) { context.process_by_id("IOMapping") }
      let(:start_event) { process.element_by_id("Start") }
      let(:collect_money) { process.element_by_id("CollectMoney") }
      let(:end_event) { process.element_by_id("End") }

      it "should parse the task with io mappings" do
        _(collect_money).wont_be_nil
        _(collect_money.input_mappings).wont_be_empty
        _(collect_money.input_mappings.length).must_equal 4
        _(collect_money.output_mappings).wont_be_empty
        _(collect_money.output_mappings.length).must_equal 1
      end
    end

    describe :execution do
      before { @execution = context.start(variables: { order_id: "order-123", total_price: 25.0, customer: { name: "John", iban: "DE456" } }); }

      let(:execution) { @execution }
      let(:start_event) { execution.child_by_step_id("Start") }
      let(:collect_money) { execution.child_by_step_id("CollectMoney") }
      let(:end_event) { execution.child_by_step_id("End") }

      describe :input_mapping do
        it "should map input variables" do
          _(collect_money.variables["sender"]).must_equal "John"
          _(collect_money.variables["iban"]).must_equal "DE456"
          _(collect_money.variables["price"]).must_equal 25
          _(collect_money.variables["reference"]).must_equal "order-123"
        end

        describe :output_mapping do
          before { collect_money.signal({ payment_status: "OK" }) }

          it "should map output variables" do
            _(execution.variables["status"]).must_equal "OK"
          end
        end
      end
    end

    describe "a target that's a path into a context, as Zeebe reads it" do
      let(:xml) do
        <<~XML
          <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
            <bpmn:process id="P" isExecutable="true">
              <bpmn:startEvent id="Start"><bpmn:outgoing>f1</bpmn:outgoing></bpmn:startEvent>
              <bpmn:userTask id="Pay">
                <bpmn:extensionElements>
                  <zeebe:ioMapping>
                    <zeebe:input source="=customer.name" target="sender.name" />
                    <zeebe:input source="=customer.iban" target="sender.iban" />
                    <zeebe:output source="=paid" target="customer.status" />
                    <zeebe:output source="=receipt" target="order.payment.receipt" />
                  </zeebe:ioMapping>
                </bpmn:extensionElements>
                <bpmn:incoming>f1</bpmn:incoming><bpmn:outgoing>f2</bpmn:outgoing>
              </bpmn:userTask>
              <bpmn:endEvent id="End"><bpmn:incoming>f2</bpmn:incoming></bpmn:endEvent>
              <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Pay" />
              <bpmn:sequenceFlow id="f2" sourceRef="Pay" targetRef="End" />
            </bpmn:process>
          </bpmn:definitions>
        XML
      end
      let(:execution) { BPMN.new([xml]).start(variables: { customer: { name: "John", iban: "DE456" }, order: { id: 7 } }) }

      it "should build one local context from inputs into its keys" do
        _(execution.child_by_step_id("Pay").variables["sender"]).must_equal({ "name" => "John", "iban" => "DE456" })
      end

      it "should set an output's last key, keeping the context's others, and make the contexts on the way" do
        execution.child_by_step_id("Pay").signal(paid: "paid", receipt: "r-1")
        _(execution.variables["customer"]).must_equal({ "name" => "John", "iban" => "DE456", "status" => "paid" })
        _(execution.variables["order"]).must_equal({ "id" => 7, "payment" => { "receipt" => "r-1" } })
      end

      it "should replace a value on the path that isn't a context, as Zeebe merges only into one" do
        execution = BPMN.new([xml]).start(variables: { customer: "Bob", order: { id: 7 } })
        execution.child_by_step_id("Pay").signal(paid: "paid", receipt: "r-1")
        _(execution.variables["customer"]).must_equal({ "status" => "paid" })
      end

      it "should keep local the flat variable an earlier engine made of a path input" do
        pay = execution.child_by_step_id("Pay")
        pay.variables["sender.name"] = "John" # as 1.x saved it
        pay.signal(paid: "paid", receipt: "r-1")
        _(execution.variables).wont_include "sender.name"
      end

      it "should keep the context an input makes local to the step" do
        execution.child_by_step_id("Pay").signal(paid: "paid", receipt: "r-1")
        _(execution.variables).wont_include "sender"
        _(execution.variables).wont_include "customer.status"
      end
    end

    # As Zeebe 8.10 applies inputs: in order, each seeing the earlier ones.
    describe "inputs that read what earlier ones mapped" do
      def inputs(*mappings, variables:)
        entries = mappings.map { |source, target| %(<zeebe:input source="#{source.gsub('"', "&quot;")}" target="#{target}" />) }.join
        xml = <<~XML
          <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" xmlns:zeebe="http://camunda.org/schema/zeebe/1.0" id="d">
            <bpmn:process id="P" isExecutable="true">
              <bpmn:startEvent id="Start" />
              <bpmn:userTask id="Look"><bpmn:extensionElements><zeebe:ioMapping>#{entries}</zeebe:ioMapping></bpmn:extensionElements></bpmn:userTask>
              <bpmn:sequenceFlow id="f1" sourceRef="Start" targetRef="Look" />
            </bpmn:process>
          </bpmn:definitions>
        XML
        BPMN.new([xml]).start(variables: variables).child_by_step_id("Look").variables
      end

      let(:order) { { id: 1, item: "pen", customer: { name: "Ann", tier: "gold" } } }

      it "should see an earlier input's value" do
        _(inputs(["=2", "a"], ["=a * 10", "b"], variables: { a: 1 })["b"]).must_equal 20
      end

      it "should see the keys an earlier input set over the scope's value, at every level" do
        local = inputs(["=7", "order.id"], ['="Bo"', "order.customer.name"], ["=order", "snapshot"], variables: { order: order })
        _(local["snapshot"]).must_equal({ "id" => 7, "item" => "pen", "customer" => { "name" => "Bo", "tier" => "gold" } })
        _(local["order"]).must_equal({ "id" => 7, "customer" => { "name" => "Bo" } }) # kept as the inputs built it
      end

      it "should not see the scope's value under one an earlier input assigned whole" do
        local = inputs(["={id: 7}", "order"], ['="Bo"', "order.customer.name"], ["=order", "snapshot"], variables: { order: order })
        _(local["snapshot"]).must_equal({ "id" => 7, "customer" => { "name" => "Bo" } })
        local = inputs(['={name: "Bo"}', "order.customer"], ["=order", "snapshot"], variables: { order: order })
        _(local["snapshot"]).must_equal({ "id" => 1, "item" => "pen", "customer" => { "name" => "Bo" } })
      end
    end
  end
end
