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

    # Keeps text whole, but ignores whitespace between elements, which
    # would otherwise replace an element's children.
    class Handler < XmlHasher::Handler
      def text(value)
        return if value.strip.empty?

        node = @stack.last
        node.text = node.text ? node.text + escape(value) : escape(value)
      end
    end

    module_function

    def parse(xml)
      handler = Handler.new(OPTIONS)
      Ox.sax_parse(handler, xml.respond_to?(:read) ? xml : StringIO.new(xml), skip: :skip_none)
      handler.to_hash
    end
  end
end
