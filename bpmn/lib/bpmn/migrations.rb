# frozen_string_literal: true

module BPMN
  # Reads execution states saved by earlier versions of the engine. A state
  # names the version of its format at its root ("version"); one without is
  # version 1, as 0.5.0 and before saved it. Each step upgrades a state by
  # one version, so a state of any age comes up to the current one.
  #
  # An instance started under older rules can keep them for the rest of its
  # life, so that a model written for them still runs as it was meant: the
  # upgrade lists such rules in the root's "legacy" (see Execution#legacy?).
  module Migrations
    VERSION = 2

    STEPS = {
      # 0.5.0: variables were saved as their JSON, untyped, and they load as
      # just that, the plain values 0.5.0 itself gave back. A decision with a
      # single output gave a hash of it by name ({"greeting" => "Ciao"}),
      # where it now gives the value: the instance keeps the hash.
      1 => ->(state) { state.merge("legacy" => [*state["legacy"], "decision_outputs"].uniq) },
    }.freeze

    module_function

    # The state brought up to VERSION, without "version". Raises for a state
    # saved by a newer engine than this one.
    def upgrade(state)
      version = state.fetch("version", 1)
      raise ExecutionError, "The saved state's version #{version.inspect} isn't one this engine reads." unless version.is_a?(Integer) && version.positive?
      raise ExecutionError, "The saved state is version #{version}, newer than this engine reads (#{VERSION}): upgrade the bpmn gem." if version > VERSION

      (version...VERSION).reduce(state.except("version")) { |upgraded, from| STEPS.fetch(from).call(upgraded) }
    end
  end
end
