# frozen_string_literal: true

module FEEL
  # The names an expression sees: a few of its own (a loop's variable, a
  # filter's `item`, a function's parameters) over the scope around it, a
  # Hash or another Scope, which it reads through rather than copies. Copying
  # cost every item of a `for` or a filter a copy of everything in scope, the
  # built-in functions among it.
  #
  # The scope around is never changed through it, so a function defined in a
  # loop keeps the names it was defined with.
  class Scope
    include Enumerable

    def initialize(names, parent = nil)
      @names = names
      @parent = parent
    end

    def key?(name)
      @names.key?(name) || (!@parent.nil? && @parent.key?(name))
    end

    def [](name)
      return @names[name] if @names.key?(name)

      @parent && @parent[name]
    end

    # A scope with these names over this one.
    def merge(names)
      Scope.new(names, self)
    end

    # Every name and value, nearer ones over farther ones.
    def to_h
      @parent ? @parent.to_h.merge(@names) : @names.dup
    end

    def each(&block)
      to_h.each(&block)
    end
  end
end
