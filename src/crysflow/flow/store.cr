require "json"
require "mutex"

module Crysflow
  # In-memory flow store (TODO §7 CRUD lands later on DB::Database; the
  # executor/routes only depend on this tiny contract).
  class FlowStore
    def initialize
      @flows = {} of String => Flow::Flow
      @mutex = Mutex.new
    end

    def save(flow : Flow::Flow) : Flow::Flow
      key = flow.id || flow.name
      flow.id ||= key
      @mutex.synchronize { @flows[key] = flow }
      flow
    end

    def get(id : String) : Flow::Flow?
      @mutex.synchronize { @flows[id]? }
    end

    def all : Array(Flow::Flow)
      @mutex.synchronize { @flows.values }
    end

    def delete(id : String) : Bool
      @mutex.synchronize { !@flows.delete(id).nil? }
    end
  end
end
