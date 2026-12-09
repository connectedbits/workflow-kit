# frozen_string_literal: true

module BPMN
  class ExecutionPrinter
    attr_accessor :execution

    def initialize(execution)
      @execution = execution
    end

    def print(io = $stdout)
      @io = io
      puts
      puts "#{execution.step.id}#{name(execution.step)} #{execution.status} * #{execution.tokens.join(', ')}"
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
      str = "#{index} #{child.step.class.name.split("::").last} #{child.step.id}#{name(child.step)}: #{child.status} #{JSON.pretty_generate(child.variables, { indent: '', object_nl: ' ' }) unless child.variables.empty? }".strip
      str = "#{str} * in: #{child.tokens_in.join(', ')}" unless child.tokens_in.empty?
      str = "#{str} * out: #{child.tokens_out.join(', ')}" unless child.tokens_out.empty?
      puts str
      child.children.each_with_index do |grandchild, grandindex|
        print_child(grandchild, "#{index}.#{grandindex}")
      end
    end

    # A step's name, quoted after its id, unless it has none or it's the
    # id again; a label's line breaks become spaces.
    def name(step)
      name = step.name.to_s.gsub(/\s+/, " ").strip
      name.empty? || name == step.id ? "" : %( "#{name}")
    end

    def puts(*lines)
      @io.puts(*lines)
    end

    def print_variables
      puts
      puts JSON.pretty_generate(execution.variables)
    end
  end
end
