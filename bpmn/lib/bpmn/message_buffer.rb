# frozen_string_literal: true

module BPMN
  # Messages published with a time to live, kept until they expire so a
  # catcher that starts waiting later can still get them, as in Zeebe. A
  # message reaches at most one catcher in each process (by BPMN process
  # id). The buffer is the context's; a host that keeps processes between
  # calls keeps it too (see Context#serialize_message_buffer).
  class MessageBuffer
    Message = Struct.new(:name, :correlation_key, :variables, :expires_at, :message_id, :process_ids, keyword_init: true) do
      def expired?(now = Time.current)
        expires_at <= now
      end

      def as_json(*)
        to_h.transform_keys(&:to_s).merge("expires_at" => expires_at.iso8601(6))
      end
    end

    def initialize(messages = [])
      @messages = messages
    end

    def self.from_json(json)
      json = JSON.parse(json) if json.is_a?(String)
      new(Array(json).map do |attributes|
        attributes = attributes.symbolize_keys
        Message.new(**attributes.slice(*Message.members), expires_at: Time.iso8601(attributes[:expires_at]))
      end)
    end

    # The messages still alive, oldest first.
    def messages
      @messages.reject!(&:expired?)
      @messages
    end

    def include?(name, message_id)
      message_id.present? && messages.any? { |message| message.name == name && message.message_id == message_id }
    end

    def add(message)
      @messages << message
    end

    def next_expires_at
      messages.map(&:expires_at).min
    end

    def as_json(*)
      messages.map(&:as_json)
    end
  end
end
