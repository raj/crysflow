require "json"
require "uuid"

module Crysflow
  # Database-backed flow persistence (IMPLEMENTATION_3_14.md §7).
  # The graph JSON is stored verbatim; `data` round-trips through the
  # v1 schema. Version counter drives optimistic concurrency (409).
  class FlowRepository
    class Conflict < Exception
    end

    def initialize(@db : ::DB::Database, @store : Config::Store)
    end

    INSERT_SQL = "INSERT INTO flows (id, name, description, tags, data, version, is_component, locked, mcp_enabled, webhook, a2a_enabled, flow_type, endpoint_name, icon, icon_bg_color, folder_id, owner_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
    UPDATE_SQL = "UPDATE flows SET name=?, description=?, tags=?, data=?, version=?, is_component=?, locked=?, mcp_enabled=?, webhook=?, a2a_enabled=?, flow_type=?, endpoint_name=?, icon=?, icon_bg_color=?, folder_id=?, updated_at=? WHERE id=?"

    def create(flow : Flow::Flow) : Flow::Flow
      id = flow.id || UUID.random.to_s
      flow.id = id
      now = Time.utc.to_rfc3339
      @db.exec(INSERT_SQL,
        id, flow.name, flow.description, flow.tags.to_json, flow.to_json, 1,
        flow.is_component, flow.locked, flow.mcp_enabled, flow.webhook, flow.a2a_enabled,
        flow.flow_type, flow.endpoint_name, flow.icon, flow.icon_bg_color, flow.folder_id, nil, now, now)
      write_version(id, flow, 1)
      flow
    end

    def update(flow : Flow::Flow, expected_version : Int32? = nil) : Flow::Flow
      row = fetch_row(flow.id.not_nil!)
      current_version = row.version
      if expected_version && expected_version != current_version
        raise Conflict.new("flow #{flow.id} was modified (version #{current_version}, expected #{expected_version})")
      end
      new_version = current_version + 1
      now = Time.utc.to_rfc3339
      if expected_version
        # Atomic compare-and-swap: exactly one writer wins per version.
        result = @db.exec(UPDATE_SQL + " AND version = ?",
          flow.name, flow.description, flow.tags.to_json, flow.to_json, new_version,
          flow.is_component, flow.locked, flow.mcp_enabled, flow.webhook, flow.a2a_enabled,
          flow.flow_type, flow.endpoint_name, flow.icon, flow.icon_bg_color, flow.folder_id, now, flow.id, expected_version)
        if result.rows_affected == 0
          raise Conflict.new("flow #{flow.id} was modified concurrently (version #{current_version})")
        end
      else
        @db.exec(UPDATE_SQL,
          flow.name, flow.description, flow.tags.to_json, flow.to_json, new_version,
          flow.is_component, flow.locked, flow.mcp_enabled, flow.webhook, flow.a2a_enabled,
          flow.flow_type, flow.endpoint_name, flow.icon, flow.icon_bg_color, flow.folder_id, now, flow.id)
      end
      write_version(flow.id.not_nil!, flow, new_version)
      flow
    end

    def get(id : String) : Flow::Flow?
      row = fetch_row?(id)
      row ? flow_from_row(row) : nil
    end

    def version_of(id : String) : Int32?
      fetch_row?(id).try(&.version)
    end

    def list(search : String? = nil, folder_id : String? = nil) : Array(Flow::Flow)
      search_term = search && !search.empty? ? search : nil
      ids =
        if search_term && folder_id
          @db.query_all("SELECT id FROM flows WHERE (name LIKE ? OR description LIKE ?) AND folder_id = ? ORDER BY updated_at DESC",
            "%#{search_term}%", folder_id, as: String)
        elsif search_term
          @db.query_all("SELECT id FROM flows WHERE name LIKE ? OR description LIKE ? ORDER BY updated_at DESC",
            "%#{search_term}%", as: String)
        elsif folder_id
          @db.query_all("SELECT id FROM flows WHERE folder_id = ? ORDER BY updated_at DESC",
            folder_id, as: String)
        else
          @db.query_all("SELECT id FROM flows ORDER BY updated_at DESC", as: String)
        end
      ids.compact_map { |id| get(id) }
    end

    def delete(id : String) : Bool
      @db.exec("DELETE FROM flow_versions WHERE flow_id = ?", id)
      @db.exec("DELETE FROM flows WHERE id = ?", id).rows_affected > 0
    end

    def duplicate(id : String, new_name : String? = nil) : Flow::Flow?
      source = get(id) || return nil
      doc = source.to_json_object
      doc["name"] = JSON::Any.new(new_name || "#{source.name} (copy)")
      copy = Flow::Flow.from_json(JSON::Any.new(doc))
      copy.id = UUID.random.to_s
      create(copy)
    end

    def versions(id : String) : Array(Tuple(Int32, String))
      @db.query_all("SELECT version, created_at FROM flow_versions WHERE flow_id = ? ORDER BY version",
        id, as: {Int32, String})
    end

    def restore(id : String, version : Int32) : Flow::Flow?
      row = @db.query_one?("SELECT data FROM flow_versions WHERE flow_id = ? AND version = ?",
        id, version, as: String)
      return nil unless row

      flow = Flow::Flow.from_json(row)
      flow.id = id
      update(flow)
    end

    # --- folders ---------------------------------------------------------

    def create_folder(name : String, description : String = "") : String
      id = UUID.random.to_s
      now = Time.utc.to_rfc3339
      @db.exec("INSERT INTO folders (id, name, description, owner_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
        id, name, description, nil, now, now)
      id
    end

    def list_folders : Array(Tuple(String, String, String?))
      @db.query_all("SELECT id, name, description FROM folders ORDER BY name",
        as: {String, String, String?})
    end

    def delete_folder(id : String) : Bool
      @db.exec("UPDATE flows SET folder_id = NULL WHERE folder_id = ?", id)
      @db.exec("DELETE FROM folders WHERE id = ?", id).rows_affected > 0
    end

    private record Row,
      id : String,
      name : String,
      version : Int32,
      data : String,
      folder_id : String?

    private def fetch_row(id : String) : Row
      fetch_row?(id) || raise NotFoundError.new("flow #{id.inspect} not found")
    end

    private def fetch_row?(id : String) : Row?
      result = @db.query_one?("SELECT id, name, version, data, folder_id FROM flows WHERE id = ?",
        id, as: {String, String, Int32, String, String?})
      return nil unless result

      Row.new(result[0], result[1], result[2], result[3], result[4])
    end

    private def flow_from_row(row : Row) : Flow::Flow
      flow = Flow::Flow.from_json(row.data)
      flow.id = row.id
      # The flows.folder_id column is authoritative (the embedded document
      # may be stale after a folder was deleted).
      flow.folder_id = row.folder_id
      flow
    end

    private def write_version(flow_id : String, flow : Flow::Flow, version : Int32) : Nil
      @db.exec("INSERT INTO flow_versions (id, flow_id, data, version, created_at) VALUES (?, ?, ?, ?, ?)",
        UUID.random.to_s, flow_id, flow.to_json, version, Time.utc.to_rfc3339)
      nil
    end
  end
end
