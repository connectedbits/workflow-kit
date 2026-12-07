# frozen_string_literal: true

require "cgi/escape"
require "ox"
require "stringio"

module DMN
  # Parses DMN and BPMN XML into a hash: element and attribute names in snake
  # case, as symbols, without namespaces; an element's text, or its
  # attributes and children; children of one name grouped into a list. This
  # is XmlHasher's shape (github.com/cerner/xmlhasher, MIT), from which Node
  # and Handler come, with text kept as written: XmlHasher let Ox collapse
  # whitespace, so a newline in an expression became a space, and
  # `1 + // comment` followed by `1` on the next line read as one comment
  # (DMN TCK 0073-feel-comments).
  module XmlParser
    class Node
      attr_accessor :name, :attributes, :children, :text

      def initialize(name)
        @name = name
        @attributes = {}
        @children = []
      end

      def to_hash
        content = text && !text.empty? ? text : attributes_to_hash.merge(children_to_hash)
        { name => content.empty? ? nil : content }
      end

      private

      def attributes_to_hash
        attributes.reject { |_name, value| value.to_s.empty? }
      end

      def children_to_hash
        return children.first.to_hash if children.size == 1

        children.group_by(&:name).each_with_object({}) do |(name, nodes), hash|
          if nodes.one?
            hash.merge!(nodes.first.to_hash)
          else
            hash[name] = nodes.map { |node| node.to_hash[name] }
          end
        end
      end
    end

    # An element whose children may be different elements in an order that
    # matters, like a DMN `<list>` of a literal expression and a context.
    # Node groups children by name, so this holds them, in order, under
    # `items:`, each as a hash of its own name: `{ list: { items: [{
    # literal_expression: ... }, { context: ... }] } }`.
    class OrderedNode < Node
      def to_hash
        { name => attributes_to_hash.merge(items: children.map(&:to_hash)) }
      end
    end

    # Keeps text whole, but ignores whitespace between elements, which
    # would otherwise replace an element's children.
    class Handler < Ox::Sax
      def initialize(ordered = [])
        super()
        @ordered = ordered
        @stack = []
        @names = {}
      end

      def to_hash
        @hash || {}
      end

      def start_element(name)
        name = transform(name)
        @stack.push((@ordered.include?(name) ? OrderedNode : Node).new(name))
      end

      def attr(name, value)
        return if @stack.empty? || name.to_s.start_with?("xmlns", "xsi")

        @stack.last.attributes[transform(name)] = CGI.unescapeHTML(value)
      end

      def text(value)
        return if value.strip.empty? || @stack.empty?

        node = @stack.last
        node.text = "#{node.text}#{CGI.unescapeHTML(value)}"
      end

      def cdata(value)
        return if @stack.empty?

        @stack.last.text = CGI.unescapeHTML(value)
      end

      def end_element(_name)
        node = @stack.pop
        @stack.empty? ? @hash = node.to_hash : @stack.last.children << node
      end

      # Ox reads on past what isn't well-formed XML: a file cut short, an
      # element closed with another's name. Read on, a model would lose what
      # follows, as a decision table its last rules, and still load.
      def error(message, line, column)
        line = [line, 1].max # Ox counts 0 before the first element
        raise SyntaxError.new("Invalid XML at line #{line}, column #{column}: #{message}", line: line, column: column)
      end

      private

      # `bpmn:sequenceFlow` is `:sequence_flow`.
      def transform(name)
        @names[name] ||= name.to_s.split(":").last
          .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z])([A-Z])/, '\1_\2')
          .downcase.tr("-", "_").to_sym
      end
    end

    module_function

    # `ordered` names the elements (as snake case symbols) whose children are
    # kept in order: see OrderedNode.
    def parse(xml, ordered: [])
      handler = Handler.new(ordered)
      Ox.sax_parse(handler, xml.respond_to?(:read) ? xml : StringIO.new(xml.to_s), skip: :skip_none)
      handler.to_hash.tap { |hash| raise SyntaxError, "Not an XML document: it has no root element." if hash.empty? }
    end
  end
end
