# frozen_string_literal: true

module DMN
  class Configuration
    attr_accessor :functions, :strict

    def initialize
      @functions = {}
      @strict = false
    end
  end
end
