# GET /api/v1/components — registry listing (IMPLEMENTATION_3_14.md §3.3).
get "/api/v1/components" do |env|
  env.response.content_type = "application/json"
  categories = {} of String => JSON::Any
  Crysflow::Components::Registry.by_category.each do |name, definitions|
    categories[name] = JSON::Any.new(definitions.map { |d| JSON::Any.new(d.to_json_object) })
  end
  {
    "components" => JSON::Any.new(
      Crysflow::Components::Registry.all.map { |d| JSON::Any.new(d.to_json_object) }),
    "categories" => JSON::Any.new(categories),
  }.to_json
end

get "/api/v1/components/:type" do |env|
  env.response.content_type = "application/json"
  type = env.params.url["type"]
  definition = Crysflow::Components::Registry.get(type) ||
               (raise Crysflow::NotFoundError.new("component #{type.inspect} not found"))
  definition.to_json_object.to_json
end
