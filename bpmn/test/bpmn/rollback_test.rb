# frozen_string_literal: true

require "test_helper"

module BPMN
  # An app that rolls back from bpmn 2.x to 1.x must go on running the
  # instances 2.x saved, or refuse, plainly, those 1.x can't run as 2.x meant.
  #
  # The states in test/fixtures/saved_by_2_x were saved by 2.0.0. They need
  # making again with the latest 2.x whenever 2.x changes what it saves: see
  # generate.rb there, and BPMN::Migrations.
  describe "states saved by 2.x" do
    let(:dir) { File.expand_path("../fixtures/saved_by_2_x", __dir__) }
    let(:index) { JSON.parse(File.read(File.join(dir, "index.json"))) }

    def state(name)
      File.read(File.join(dir, "#{name}.json"))
    end

    def sources(name)
      index.fetch(name).fetch("sources").map { |file| File.read(File.join(dir, file)) }
    end

    def restore(name)
      BPMN.restore(sources(name), execution_state: state(name))
    end

    it "should restore those 1.x can run, and save them again as 1.x does" do
      index.select { |_, entry| entry["restores"] }.each_key do |name|
        execution = restore(name)
        saved = JSON.parse(execution.serialize)
        _(saved.keys).wont_include "version", name
        _(JSON.parse(BPMN.restore(sources(name), execution_state: execution.serialize).serialize)).must_equal saved, name
      end
    end

    it "should give back variables as 1.x would have saved them" do
      variables = restore("hello_world_waiting").variables
      _(variables.slice("name", "formal", "nothing", "count", "ratio")).must_equal(
        { "name" => "Eric", "formal" => false, "nothing" => nil, "count" => 3, "ratio" => 0.25 },
      )
      _(variables.slice("price", "third", "due_on", "due_at", "stamped_at", "reminded_at", "wait", "grace")).must_equal(
        {
          "price"       => "19.99",
          "third"       => "1/3",
          "due_on"      => "2026-04-01",
          "due_at"      => "2026-04-01T17:00:00.000-04:00",
          "stamped_at"  => "2026-03-07T14:30:00.000Z",
          "reminded_at" => "2026-03-08T09:00:00.000+01:00",
          "wait"        => 7200,
          "grace"       => 2_629_746,
        },
      )
      _(variables.slice("feel_moment", "feel_offset", "feel_local", "feel_time", "feel_days", "feel_months")).must_equal(
        {
          "feel_moment" => "2026-03-07T09:30:00.000+01:00",
          "feel_offset" => "2026-03-07T09:30:00.000+01:00",
          "feel_local"  => "2026-03-07T09:30:00.000+00:00",
          "feel_time"   => "09:30:00",
          "feel_days"   => 183_600,
          "feel_months" => 36_816_444,
        },
      )
      _(variables["tagged"]).must_equal({ "$type" => "someone else's", "value" => 1 })
      _(variables["customer"]).must_equal({ "id" => 42, "tags" => %w[vip net-30], "address" => { "city" => "Rome", "since" => "2020-01-02" } })
      _(variables["items"]).must_equal [{ "sku" => "A1", "qty" => 2, "price" => "5.5" }, { "sku" => "B2", "qty" => 1 }]
    end

    it "should leave a waiting task waiting, and its boundary timer armed" do
      execution = restore("hello_world_waiting")
      _(execution.child_by_step_id("IntroduceYourself").waiting?).must_equal true
      _(execution.child_by_step_id("EggTimer").timer_expires_at).wont_be_nil
    end

    it "should catch a message 2.x waited for by key, by its name, as 1.x does" do
      execution = restore("keyed_message_waiting")
      execution.throw_message("Paid")
      execution.child_by_step_id("Ship").signal
      _(execution.completed?).must_equal true
    end

    it "should finish one that was past its keyed message" do
      execution = restore("keyed_message_caught")
      execution.child_by_step_id("Ship").signal
      _(execution.completed?).must_equal true
    end

    it "should join the branches of a parallel gateway" do
      execution = restore("parallel_waiting")
      execution.child_by_step_id("TaskA").signal
      execution.child_by_step_id("TaskB").signal
      _(execution.completed?).must_equal true
    end

    {
      "incident_waiting"       => 'ExclusiveGateway "Route" has an incident',
      "multi_instance_waiting" => 'UserTask "Review" is a multi-instance activity',
      "signal_waiting"         => 'IntermediateCatchEvent "WaitForGo" waits for a signal',
      "timer_cycle_waiting"    => 'BoundaryEvent "Nag" has a repeating timer',
      "receive_task_waiting"   => 'ReceiveTask "WaitForPayment" is a kind of step 1.x doesn\'t have',
    }.each do |name, reason|
      it "should refuse #{name}, saying why, and leave its state as saved" do
        _(index.fetch(name)["restores"]).must_equal false
        saved = JSON.parse(state(name))
        error = _ { Migrations.downgrade(saved) }.must_raise ExecutionError
        _(error.message).must_include reason
        _(error.message).must_include "Restore it with 2.x"
        _(saved).must_equal JSON.parse(state(name))
      end
    end

    it "should refuse one through restore too" do
      error = _ { restore("incident_waiting") }.must_raise ExecutionError
      _(error.message).must_include "has an incident"
    end

    it "should refuse a state from a newer 2.x than it knows" do
      saved = JSON.parse(state("timer_waiting")).merge("version" => 3)
      error = _ { Migrations.downgrade(saved) }.must_raise ExecutionError
      _(error.message).must_include "version 3"
    end

    it "should take back what 2.x knows an ended execution by, as history" do
      saved = JSON.parse(state("keyed_message_caught"))
      caught = saved["children"].find { |child| child["step_id"] == "WaitForPayment" }
      _(caught["correlation_key"]).must_equal "7"
      caught["incident"] = { "message" => "long resolved" }
      downgraded = Migrations.downgrade(saved)
      _(downgraded["children"].find { |child| child["step_id"] == "WaitForPayment" }.keys).wont_include "incident"
    end

    it "should leave a state given parsed as it was" do
      saved = JSON.parse(state("hello_world_waiting"))
      BPMN.restore(sources("hello_world_waiting"), execution_state: saved)
      _(saved).must_equal JSON.parse(state("hello_world_waiting"))
    end
  end
end
