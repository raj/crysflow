require "json"

module Crysflow
  # OpenAPI 3.1 document for the CrysFlow HTTP API (IMPLEMENTATION_1_2.md §1.8).
  module OpenAPI
    # Embedded at compile time; the path is relative to the shard root
    # (the working directory crystal/shards builds from).
    FLOW_SCHEMA_JSON = {{ read_file("schemas/flow-v1.schema.json") }}

    DOCUMENT_JSON = <<-JSON
      {
        "openapi": "3.1.0",
        "info": {
          "title": "CrysFlow API",
          "version": "0.1.0",
          "description": "Visual flow builder for langchain.cr: build, run and share Langflow-style flows."
        },
        "servers": [{ "url": "http://localhost:3000", "description": "Local development" }],
        "paths": {
          "/health": {
            "get": {
              "summary": "Liveness and database reachability",
              "operationId": "getHealth",
              "responses": {
                "200": { "description": "Healthy", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Health" } } } },
                "503": { "description": "Degraded", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Health" } } } }
              }
            }
          },
          "/api/v1/version": {
            "get": {
              "summary": "Service and dependency versions",
              "operationId": "getVersion",
              "responses": {
                "200": { "description": "Version information", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Version" } } } }
              }
            }
          },
          "/api/v1/openapi.json": {
            "get": {
              "summary": "This OpenAPI document",
              "operationId": "getOpenAPI",
              "responses": {
                "200": { "description": "The OpenAPI document", "content": { "application/json": { "schema": { "type": "object" } } } }
              }
            }
          },
          "/api/v1/schemas/flow": {
            "get": {
              "summary": "The flow JSON schema (v1)",
              "operationId": "getFlowSchema",
              "responses": {
                "200": { "description": "JSON Schema for exported flows", "content": { "application/json": { "schema": { "type": "object" } } } }
              }
            }
          }
        },
        "components": {
          "securitySchemes": {
            "ApiKeyAuth": { "type": "apiKey", "in": "header", "name": "x-api-key" }
          },
          "schemas": {
            "Error": {
              "type": "object",
              "required": ["error"],
              "properties": {
                "error": {
                  "type": "object",
                  "required": ["type", "message", "details"],
                  "properties": {
                    "type": { "type": "string", "examples": ["validation_error", "not_found", "upstream_error"] },
                    "message": { "type": "string" },
                    "details": { "type": "object" }
                  }
                }
              }
            },
            "Health": {
              "type": "object",
              "required": ["status", "db", "version"],
              "properties": {
                "status": { "type": "string", "enum": ["ok", "degraded"] },
                "db": { "type": "string", "enum": ["ok", "error"] },
                "version": { "type": "string" }
              }
            },
            "Version": {
              "type": "object",
              "required": ["name", "version", "crystal", "langchain"],
              "properties": {
                "name": { "type": "string" },
                "version": { "type": "string" },
                "crystal": { "type": "string" },
                "langchain": { "type": "string" }
              }
            }
          }
        }
      }
      JSON

    def self.document : JSON::Any
      JSON.parse(DOCUMENT_JSON)
    end
  end
end
