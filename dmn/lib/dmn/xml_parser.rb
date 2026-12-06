# frozen_string_literal: true

require "stringio"
require "xmlhasher"

module DMN
  # Parses DMN and BPMN XML into a hash, as XmlHasher does, with our own
  # settings, and with text kept as written. XmlHasher lets Ox collapse
  # whitespace, so a newline in an expression became a space, and
  # `1 + // comment` followed by `1` on the next line read as one comment
  # (DMN TCK 0073-feel-comments). XmlHasher.configure would change every
  # XmlHasher user's settings, and has no effect after its first parse.
  module XmlParser
    OPTIONS = { snakecase: true, ignore_namespaces: true, string_keys: false }.freeze

    # An element whose children may be different elements in an order that
    # matters, like a DMN `<list>` of a literal expression and a context.
    # XmlHasher groups children by name, so this holds them, in order, under
    # `items:`, each as a hash of its own name: `{ list: { items: [{
    # literal_expression: ... }, { context: ... }] } }`.
    class OrderedNode < XmlHasher::Node
      def to_hash
        { name => attributes.reject { |_, value| value.to_s.empty? }.merge(items: children.map(&:to_hash)) }
      end
    end

    # Keeps text whole, but ignores whitespace between elements, which
    # would otherwise replace an element's children.
    class Handler < XmlHasher::Handler
      def initialize(options, ordered = [])
        super(options)
        @ordered = ordered
      end

      def start_element(name)
        name = transform(name)
        @stack.push((@ordered.include?(name) ? OrderedNode : XmlHasher::Node).new(name))
      end

      def text(value)
        return if value.strip.empty?

        node = @stack.last
        node.text = node.text ? node.text + escape(value) : escape(value)
      end
    end

    module_function

    # `ordered` names the elements (as snake case symbols) whose children are
    # kept in order: see OrderedNode.
    def parse(xml, ordered: [])
      handler = Handler.new(OPTIONS, ordered)
      Ox.sax_parse(handler, xml.respond_to?(:read) ? xml : StringIO.new(xml), skip: :skip_none)
      handler.to_hash
    end
  end
end
