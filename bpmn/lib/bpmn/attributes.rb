# frozen_string_literal: true

module BPMN
  # Sets an element's attributes from a hash, by their writers. An attribute
  # without a writer raises NoMethodError.
  module Attributes
    def initialize(attributes = {})
      attributes&.each { |name, value| public_send(:"#{name}=", value) }
    end
  end
end
