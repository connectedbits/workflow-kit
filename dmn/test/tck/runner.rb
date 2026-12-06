# frozen_string_literal: true

require "dmn"
require "nokogiri"
require "bigdecimal"
require "timeout"

module DMN
  #
  # Runs the test cases of the DMN TCK (https://github.com/dmn-tck/tck)
  # through DMN.decide, the way an application evaluates a model. See
  # test/tck/README.md.
  #
  # Adapted from the TCK runner by Dmitry Arkhipov (@ekzobrain) in
  # https://github.com/ekzobrain/workflow-kit, which translates the models into
  # FEEL instead of evaluating them with DMN.
  #
  module TCK
    Result = Struct.new(:folder, :file, :id, :status, :details) do
      def key = "#{folder}/#{file}##{id}"
    end

    # The longest a decision may take before it counts as an error.
    TIMEOUT = 5

    module_function

    # Runs the test cases in `root` (the TestCases directory of the TCK).
    def run(root, filter: nil)
      Dir[File.join(root, "compliance-level-{2,3}", "*")].select { |dir| File.directory?(dir) }.sort.flat_map do |dir|
        next [] if filter && !dir.include?(filter)

        Dir[File.join(dir, "*-test-*.xml")].sort.flat_map { |file| run_file(root, dir, file) }
      end
    end

    def run_file(root, dir, file)
      folder = dir.delete_prefix("#{root}/")
      name = File.basename(file, ".xml")
      doc = Nokogiri::XML(File.read(file))
      doc.remove_namespaces!
      model = load_model(File.join(dir, doc.at_xpath("//modelName").text.strip))

      doc.xpath("//testCase").map do |test_case|
        status, details = run_test_case(model, test_case)
        Result.new(folder, name, test_case["id"], status, details)
      end
    end

    # The definitions and the parsed XML of a model, or the error loading it.
    # The other models in its folder are given to it and to each other, for
    # their imports.
    def load_model(path)
      xml = File.read(path)
      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!
      definitions = DMN.definitions_from_xml(xml)
      others = (Dir[File.join(File.dirname(path), "*.dmn")] - [path]).filter_map do |other|
        DMN.definitions_from_xml(File.read(other))
      rescue StandardError
        nil
      end
      models = [definitions, *others]
      models.each { |model| model.import(*models) }
      [definitions, doc]
    rescue StandardError => e
      e
    end

    # The variables for the test case's input nodes. An input of an imported
    # model, named by its namespace, goes under the names of the imports
    # that lead to it.
    def inputs_for(definitions, test_case)
      test_case.xpath("inputNode").each_with_object({}) do |node, inputs|
        path = node["namespace"] ? import_path(definitions, node["namespace"]) || [] : []
        target = path.reduce(inputs) { |hash, name| hash[name] ||= {} }
        target[node["name"]] = parse_value(node)
      end
    end

    # The names of the imports from a model to the one with the namespace;
    # an import without a name adds none.
    def import_path(definitions, namespace, seen = Set.new)
      return [] if definitions.namespace == namespace
      return nil unless seen.add?(definitions.namespace)

      definitions.imports.each do |import|
        model = definitions.imported_model(import) or next
        rest = import_path(model, namespace, seen) or next
        return (import.name.blank? ? [] : [import.name]) + rest
      end
      nil
    end

    def run_test_case(model, test_case)
      return ["ERROR", "loading the model: #{e_message(model)}"] if model.is_a?(Exception)
      definitions, doc = model
      inputs = inputs_for(definitions, test_case)
      status = "SUCCESS"
      details = []
      test_case.xpath("resultNode").each do |node|
        expected = parse_value(node.at_xpath("expected"))
        error_result = node["errorResult"] == "true"
        begin
          actual = Timeout.timeout(TIMEOUT) do
            if (service = test_case["invocableName"])
              service_output(DMN.decide(service, definitions: definitions, variables: inputs.dup)[service], node["name"])
            else
              decision = doc.xpath("//decision").find { |el| el["name"] == node["name"] }
              raise "no decision named #{node["name"]}" unless decision

              # decide merges the results of required decisions into the variables.
              value_of(DMN.decide(decision["id"] || decision["name"], definitions: definitions, variables: inputs.dup))
            end
          end
          next if (error_result && actual.nil?) || same?(expected, actual)

          status = "FAILURE"
          details << "#{node["name"]}: expected #{describe(expected)}, got #{describe(actual)}"
        rescue StandardError, SystemStackError => e
          next if error_result

          status = "ERROR"
          details << "#{node["name"]}: #{e_message(e)}"
        end
      end
      [status, details.join(" | ")]
    end

    # DMN.decide returns a literal expression's value under the decision's
    # variable name, and the outputs of a decision table's rules as hashes:
    # unwrap them into the value of the decision.
    def value_of(result)
      case result
      when Hash
        hash = result.to_h
        hash.size == 1 ? hash.values.first : hash
      when Array then result.map { |item| value_of(item) }
      else result
      end
    end

    # A decision service's value is its single output decision's, or a
    # context of each output decision's.
    def service_output(result, name)
      result.is_a?(Hash) && result.key?(name) ? result[name] : result
    end

    # A value of a test case: a value, a list or a context (components).
    def parse_value(el)
      return nil if el.nil?

      if (value = el.at_xpath("value"))
        value["nil"] == "true" ? nil : scalar(value)
      elsif (list = el.at_xpath("list"))
        list["nil"] == "true" ? nil : list.xpath("item").map { |item| parse_value(item) }
      elsif el.xpath("component").any?
        el.xpath("component").to_h { |component| [component["name"], parse_value(component)] }
      end
    end

    def scalar(value)
      text = value.text.strip
      case value["type"].to_s.sub(/\A.*:/, "")
      when "decimal", "double", "integer", "long", "int"
        number = BigDecimal(text)
        number.frac.zero? ? number.to_i : number
      when "boolean" then text == "true"
      when "date" then feel_value("date", text)
      when "dateTime" then feel_value("date and time", text)
      when "time" then feel_value("time", text)
      when "duration" then feel_value("duration", text)
      else value.text
      end
    rescue ArgumentError
      text
    end

    # A temporal value as FEEL builds it, or the text when FEEL can't.
    def feel_value(function, text)
      FEEL.evaluate("#{function}(#{text.inspect})") || text
    rescue StandardError
      text
    end

    # Compares as the TCK runners do: numbers with a difference below 0.00000001.
    def same?(expected, actual)
      return actual.nil? if expected.nil?
      return false if actual.nil?

      case expected
      when Array then actual.is_a?(Array) && actual.size == expected.size && expected.zip(actual).all? { |e, a| same?(e, a) }
      when Hash
        actual = actual.to_h.transform_keys(&:to_s) if actual.is_a?(Hash)
        actual.is_a?(Hash) && actual.keys.sort == expected.keys.sort && expected.all? { |k, v| same?(v, actual[k]) }
      when Integer, BigDecimal
        actual.is_a?(Numeric) && (BigDecimal(actual.to_s) - expected).abs < BigDecimal("0.00000001")
      else actual == expected
      end
    rescue StandardError
      false
    end

    def describe(value)
      value.inspect[0, 150]
    end

    def e_message(error)
      "#{error.class.name} #{error.message.lines.first.to_s.strip[0, 200]}"
    end
  end
end
