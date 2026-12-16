require "json"
require "digest/sha256"
require "uuid"

module Crysflow
  # Run/vertex recording sink (IMPLEMENTATION_3_14.md §11): consumes the
  # executor's RunEvent stream and persists rows. Attached by routes.
  class RunRecorder
    Log = ::Log.for("crysflow.recorder")
    @started_at : String
    @vertex_started : Hash(String, Time)
    @inputs : Hash(String, JSON::Any)

    def initialize(@db : ::DB::Database, @flow_id : String, @run_id : String, @session_id : String?)
      @started_at = Time.utc.to_rfc3339
      @vertex_started = {} of String => Time
      @inputs = {} of String => JSON::Any
    end

    def call(event : Engine::RunEvent) : Nil
      case event.kind
      when .run_started?
        @db.exec("INSERT INTO runs (id, flow_id, session_id, status, inputs, outputs, error, tokens_in, tokens_out, cost, started_at, finished_at) VALUES (?, ?, ?, 'running', ?, NULL, NULL, 0, 0, NULL, ?, NULL)",
          @run_id, @flow_id, @session_id, event.data.to_json, @started_at)
      when .vertex_started?
        if vid = event.vertex_id
          @vertex_started[vid] = event.ts
          @inputs[vid] = event.data["inputs"]? || JSON::Any.new(nil)
        end
      when .vertex_completed?
        if vid = event.vertex_id
          started = @vertex_started.delete(vid) || event.ts
          duration_ms = (event.ts - started).total_milliseconds.to_i64
          usage = event.data["usage"]?
          tokens_in = usage.try { |u| u["prompt_tokens"]?.try(&.as_i64?) } || 0
          tokens_out = usage.try { |u| u["completion_tokens"]?.try(&.as_i64?) } || 0
          @db.exec("INSERT INTO vertex_logs (id, run_id, vertex_id, component_type, inputs, outputs, duration_ms, error, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)",
            UUID.random.to_s, @run_id, vid,
            (event.data["component"]?.try(&.as_s?) || ""),
            (@inputs[vid]?.try(&.to_json) || "{}"),
            event.data["output"]?.try(&.to_json) || "null",
            duration_ms, event.ts.to_rfc3339)
          @tokens_in += tokens_in
          @tokens_out += tokens_out
        end
      when .run_completed?
        @db.exec("UPDATE runs SET status='success', outputs=?, tokens_in=?, tokens_out=?, finished_at=? WHERE id=?",
          event.data["outputs"]?.try(&.to_json) || "{}", @tokens_in, @tokens_out,
          event.ts.to_rfc3339, @run_id)
      when .run_failed?
        error_text = event.data["error"]?.try { |e| e["message"]?.try(&.as_s?) } || "run failed"
        @db.exec("UPDATE runs SET status='error', error=?, tokens_in=?, tokens_out=?, finished_at=? WHERE id=?",
          error_text, @tokens_in, @tokens_out, event.ts.to_rfc3339, @run_id)
      when .run_cancelled?
        @db.exec("UPDATE runs SET status='cancelled', tokens_in=?, tokens_out=?, finished_at=? WHERE id=?",
          @tokens_in, @tokens_out, event.ts.to_rfc3339, @run_id)
      else
        # token/tool events are not persisted individually (v1)
      end
      nil
    rescue ex : Exception
      # Recording must never break a run — but never vanish silently either.
      Log.warn(exception: ex) { "run recorder dropped an event" }
      nil
    end

    @tokens_in : Int64 = 0
    @tokens_out : Int64 = 0
  end

  # GET /api/v1/runs — monitor listing + detail (IMPLEMENTATION_3_14.md §11).
  module MonitorRoutes
    def self.list(req_flow_id : String?, status_filter : String?) : Array(Hash(String, JSON::Any))
      db = Server.database
      rows = if req_flow_id && status_filter
               db.query_all("SELECT id, flow_id, session_id, status, tokens_in, tokens_out, started_at, finished_at FROM runs WHERE flow_id = ? AND status = ? ORDER BY started_at DESC LIMIT 100",
                 req_flow_id, status_filter, as: {String, String, String?, String, Int64, Int64, String?, String?})
             elsif req_flow_id
               db.query_all("SELECT id, flow_id, session_id, status, tokens_in, tokens_out, started_at, finished_at FROM runs WHERE flow_id = ? ORDER BY started_at DESC LIMIT 100",
                 req_flow_id, as: {String, String, String?, String, Int64, Int64, String?, String?})
             elsif status_filter
               db.query_all("SELECT id, flow_id, session_id, status, tokens_in, tokens_out, started_at, finished_at FROM runs WHERE status = ? ORDER BY started_at DESC LIMIT 100",
                 status_filter, as: {String, String, String?, String, Int64, Int64, String?, String?})
             else
               db.query_all("SELECT id, flow_id, session_id, status, tokens_in, tokens_out, started_at, finished_at FROM runs ORDER BY started_at DESC LIMIT 100",
                 as: {String, String, String?, String, Int64, Int64, String?, String?})
             end
      rows.map do |(id, flow_id, session_id, status, tin, tout, started, finished)|
        {
          "id"          => JSON::Any.new(id),
          "flow_id"     => JSON::Any.new(flow_id),
          "session_id"  => session_id ? JSON::Any.new(session_id) : JSON::Any.new(nil),
          "status"      => JSON::Any.new(status),
          "tokens_in"   => JSON::Any.new(tin),
          "tokens_out"  => JSON::Any.new(tout),
          "started_at"  => started ? JSON::Any.new(started) : JSON::Any.new(nil),
          "finished_at" => finished ? JSON::Any.new(finished) : JSON::Any.new(nil),
        }
      end
    end
  end
end

get "/api/v1/runs" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  runs = Crysflow::MonitorRoutes.list(env.params.query["flow_id"]?, env.params.query["status"]?)
  {"runs" => JSON::Any.new(runs.map { |r| JSON::Any.new(r) })}.to_json
end

get "/api/v1/runs/:id" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  db = Crysflow::Server.database
  row = db.query_one?("SELECT id, flow_id, session_id, status, inputs, outputs, error, tokens_in, tokens_out, started_at, finished_at FROM runs WHERE id = ?", id,
    as: {String, String, String?, String, String?, String?, String?, Int64, Int64, String?, String?})
  unless row
    raise Crysflow::NotFoundError.new("run #{id.inspect} not found")
  end
  rid, flow_id, session_id, status, inputs, outputs, error, tin, tout, started, finished = row
  vertices = db.query_all("SELECT vertex_id, component_type, inputs, outputs, duration_ms, error FROM vertex_logs WHERE run_id = ? ORDER BY created_at, vertex_id",
    id, as: {String, String, String?, String?, Int64?, String?})
  {
    "id"          => JSON::Any.new(rid),
    "flow_id"     => JSON::Any.new(flow_id),
    "session_id"  => session_id ? JSON::Any.new(session_id) : JSON::Any.new(nil),
    "status"      => JSON::Any.new(status),
    "inputs"      => inputs ? JSON.parse(inputs) : JSON::Any.new(nil),
    "outputs"     => outputs ? JSON.parse(outputs) : JSON::Any.new(nil),
    "error"       => error ? JSON::Any.new(error) : JSON::Any.new(nil),
    "tokens_in"   => JSON::Any.new(tin),
    "tokens_out"  => JSON::Any.new(tout),
    "started_at"  => started ? JSON::Any.new(started) : JSON::Any.new(nil),
    "finished_at" => finished ? JSON::Any.new(finished) : JSON::Any.new(nil),
    "vertices"    => JSON::Any.new(vertices.map do |(vid, ctype, vin, vout, dur, verr)|
      vertex_obj = {
        "vertex_id"      => JSON::Any.new(vid),
        "component_type" => JSON::Any.new(ctype),
        "duration_ms"    => dur ? JSON::Any.new(dur) : JSON::Any.new(nil),
      }
      vertex_obj["inputs"] = vin ? JSON.parse(vin) : JSON::Any.new(nil)
      vertex_obj["outputs"] = vout ? JSON.parse(vout) : JSON::Any.new(nil)
      vertex_obj["error"] = verr ? JSON::Any.new(verr) : JSON::Any.new(nil)
      JSON::Any.new(vertex_obj)
    end),
  }.to_json
end
