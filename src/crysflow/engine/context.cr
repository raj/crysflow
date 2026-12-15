require "json"
require "uuid"

module Crysflow::Engine
  # Raised through a run when the context is cancelled.
  class CancelledError < Crysflow::Error
    def initialize(message : String = "run cancelled", details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(499, message, details)
    end

    def error_type : String
      "run_cancelled"
    end
  end

  # Per-run state shared by every vertex (IMPLEMENTATION_1_2.md §2.4).
  class RunContext
    @deadline : Time?

    getter run_id : String
    getter flow_id : String
    getter session_id : String?
    getter tweaks : Hash(String, JSON::Any)
    getter variables : Hash(String, String)
    getter timeout : Time::Span?

    def initialize(
      @flow_id : String,
      @run_id : String = UUID.random.to_s,
      @session_id : String? = nil,
      @tweaks : Hash(String, JSON::Any) = {} of String => JSON::Any,
      @variables : Hash(String, String) = {} of String => String,
      @timeout : Time::Span? = nil,
    )
      @cancelled = false
      @cancel_channel = Channel(Nil).new(1)
      @deadline = @timeout.try { |span| Time.utc + span }
    end

    def cancel : Nil
      return if @cancelled

      @cancelled = true
      @cancel_channel.close
    end

    def cancelled? : Bool
      @cancelled
    end

    # Closed by `cancel`; receivers select on it to wake up immediately.
    # Receiving from the closed channel raises `Channel::ClosedError` —
    # that exception is the cancellation signal for selects.
    getter cancel_channel : Channel(Nil)

    def remaining : Time::Span?
      deadline = @deadline
      return nil unless deadline

      span = deadline - Time.utc
      span < 0.seconds ? 0.seconds : span
    end

    def expired? : Bool
      remaining.try { |span| span <= 0.seconds } || false
    end

    # Bridge to langchain.cr: the run timeout becomes the per-request socket
    # timeout the providers honor.
    def langchain_config : LangChain::Core::RunnableConfig
      LangChain::Core::RunnableConfig.new(timeout: timeout)
    end

    # Optional extensions wired by the executor/routes (nil outside runs):
    # frozen-vertex cache and validated per-node tweak overrides.
    property freeze_cache : FreezeCache? = nil
    property tweak_overrides : Hash(String, Hash(String, JSON::Any)) = {} of String => Hash(String, JSON::Any)
  end
end
