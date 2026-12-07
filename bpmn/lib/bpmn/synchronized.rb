# frozen_string_literal: true

require "monitor"

module BPMN
  # Makes the named methods hold their context's lock (Context#synchronize)
  # while they run, so threads sharing a context act on it one at a time.
  module Synchronized
    def synchronized(*names)
      prepend(Module.new do
        names.each do |name|
          define_method(name) do |*args, **kwargs, &block|
            synchronize { super(*args, **kwargs, &block) }
          end
        end
      end)
    end
  end
end
