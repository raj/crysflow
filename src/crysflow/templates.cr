require "json"

module Crysflow
  # Starter flow templates seeded on first boot (§7/§14 of the plan).
  module Templates
    STARTERS = [
      {name: "Simple Agent", json: {{ read_file("examples/flows/simple-agent.flow.json") }}},
      {name: "Echo Chat", json: <<-JSON},
        {"name":"Echo Chat","description":"Chat -> EchoLLM -> Chat Output (demo, no network).","crysflow_version":"1.0","data":{"nodes":[
          {"id":"ChatInput-1","type":"genericNode","position":{"x":100,"y":200},"data":{"id":"ChatInput-1","type":"ChatInput","showNode":true,"node":{"name":"ChatInput","display_name":"Chat Input","description":"Get chat inputs.","icon":"MessagesSquare","base_classes":["Message"],"field_order":["input_value"],"template":{"_type":"Component","input_value":{"_input_type":"MessageTextInput","name":"input_value","display_name":"Text","type":"str","value":"Hello"}},"outputs":[{"name":"message","display_name":"Output Message","method":"__output_message","types":["Message"]}]}}},
          {"id":"EchoLLM-1","type":"genericNode","position":{"x":480,"y":200},"data":{"id":"EchoLLM-1","type":"EchoLLM","showNode":true,"node":{"name":"EchoLLM","display_name":"Echo LLM","description":"Echoes input.","icon":"AudioLines","base_classes":["Message"],"field_order":["input_value"],"template":{"_type":"Component","input_value":{"_input_type":"HandleInput","name":"input_value","display_name":"Input","type":"other","input_types":["Message"]}},"outputs":[{"name":"out","display_name":"Output","method":"__output_out","types":["Message"]}]}}},
          {"id":"ChatOutput-1","type":"genericNode","position":{"x":860,"y":200},"data":{"id":"ChatOutput-1","type":"ChatOutput","showNode":true,"node":{"name":"ChatOutput","display_name":"Chat Output","description":"Display a chat message.","icon":"MessagesSquare","base_classes":["Message"],"field_order":["input_value"],"template":{"_type":"Component","input_value":{"_input_type":"HandleInput","name":"input_value","display_name":"Inputs","type":"other","input_types":["Message"]}},"outputs":[{"name":"message","display_name":"Output Message","method":"__output_message","types":["Message"]}]}}}
        ],"edges":[
          {"id":"e1","source":"ChatInput-1","target":"EchoLLM-1","sourceHandle":"{}","targetHandle":"{}","data":{"sourceHandle":{"dataType":"ChatInput","id":"ChatInput-1","name":"message","output_types":["Message"]},"targetHandle":{"fieldName":"input_value","id":"EchoLLM-1","inputTypes":["Message"],"type":"other"}}},
          {"id":"e2","source":"EchoLLM-1","target":"ChatOutput-1","sourceHandle":"{}","targetHandle":"{}","data":{"sourceHandle":{"dataType":"EchoLLM","id":"EchoLLM-1","name":"out","output_types":["Message"]},"targetHandle":{"fieldName":"input_value","id":"ChatOutput-1","inputTypes":["Message"],"type":"other"}}}
        ],"viewport":{"x":0,"y":0,"zoom":1}}}
        JSON
      {name: "Basic Prompting", json: <<-JSON},
        {"name":"Basic Prompting","description":"Prompt Template -> EchoLLM -> Chat Output.","crysflow_version":"1.0","data":{"nodes":[
          {"id":"ChatInput-1","type":"genericNode","position":{"x":100,"y":200},"data":{"id":"ChatInput-1","type":"ChatInput","showNode":true,"node":{"name":"ChatInput","display_name":"Chat Input","description":"Get chat inputs.","icon":"MessagesSquare","base_classes":["Message"],"field_order":["input_value"],"template":{"_type":"Component","input_value":{"_input_type":"MessageTextInput","name":"input_value","display_name":"Text","type":"str","value":"Explain Crystal in one sentence."}},"outputs":[{"name":"message","display_name":"Output Message","method":"__output_message","types":["Message"]}]}}},
          {"id":"PromptTemplate-1","type":"genericNode","position":{"x":460,"y":200},"data":{"id":"PromptTemplate-1","type":"PromptTemplate","showNode":true,"node":{"name":"PromptTemplate","display_name":"Prompt Template","description":"Render a prompt.","icon":"Braces","base_classes":["Message"],"field_order":["template","input_value"],"template":{"_type":"Component","template":{"_input_type":"PromptInput","name":"template","display_name":"Template","type":"prompt","value":"Summarize: {input_value}"},"input_value":{"_input_type":"HandleInput","name":"input_value","display_name":"input_value","type":"other","input_types":["Message"]}},"outputs":[{"name":"prompt","display_name":"Prompt","method":"__output_prompt","types":["Message"]}]}}},
          {"id":"ChatOutput-1","type":"genericNode","position":{"x":860,"y":200},"data":{"id":"ChatOutput-1","type":"ChatOutput","showNode":true,"node":{"name":"ChatOutput","display_name":"Chat Output","description":"Display a chat message.","icon":"MessagesSquare","base_classes":["Message"],"field_order":["input_value"],"template":{"_type":"Component","input_value":{"_input_type":"HandleInput","name":"input_value","display_name":"Inputs","type":"other","input_types":["Message"]}},"outputs":[{"name":"message","display_name":"Output Message","method":"__output_message","types":["Message"]}]}}}
        ],"edges":[
          {"id":"e1","source":"ChatInput-1","target":"PromptTemplate-1","sourceHandle":"{}","targetHandle":"{}","data":{"sourceHandle":{"dataType":"ChatInput","id":"ChatInput-1","name":"message","output_types":["Message"]},"targetHandle":{"fieldName":"input_value","id":"PromptTemplate-1","inputTypes":["Message"],"type":"other"}}},
          {"id":"e2","source":"PromptTemplate-1","target":"ChatOutput-1","sourceHandle":"{}","targetHandle":"{}","data":{"sourceHandle":{"dataType":"PromptTemplate","id":"PromptTemplate-1","name":"prompt","output_types":["Message"]},"targetHandle":{"fieldName":"input_value","id":"ChatOutput-1","inputTypes":["Message"],"type":"other"}}}
        ],"viewport":{"x":0,"y":0,"zoom":1}}}
        JSON
    ]
  end
end
