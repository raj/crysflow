require "json"

module Crysflow
  # Starter flow templates seeded on first boot (§7/§14 of the plan).
  # Files live in templates/ and are embedded at compile time.
  module Templates
    FILES = %w[
      simple-agent.flow.json
      basic-rag.flow.json
      chat-with-memory.flow.json
      webhook-agent.flow.json
      sql-agent.flow.json
      mcp-client-agent.flow.json
    ]

    def self.json_for(filename : String) : String
      case filename
      when "simple-agent.flow.json"
        {{ read_file("templates/simple-agent.flow.json") }}
      when "basic-rag.flow.json"
        {{ read_file("templates/basic-rag.flow.json") }}
      when "chat-with-memory.flow.json"
        {{ read_file("templates/chat-with-memory.flow.json") }}
      when "webhook-agent.flow.json"
        {{ read_file("templates/webhook-agent.flow.json") }}
      when "sql-agent.flow.json"
        {{ read_file("templates/sql-agent.flow.json") }}
      when "mcp-client-agent.flow.json"
        {{ read_file("templates/mcp-client-agent.flow.json") }}
      else
        raise "unknown template #{filename.inspect}"
      end
    end

    def self.all : Array(NamedTuple(name: String, json: String))
      FILES.map do |filename|
        json = json_for(filename)
        {name: Flow::Flow.from_json(json).name, json: json}
      end
    end

    STARTERS = all
  end
end
