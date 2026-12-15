require "../support/app"

private def post_json(path : String, body : String) : TestResponse
  response = call_request_on_app(HTTP::Request.new("POST", path,
    HTTP::Headers{"Content-Type" => "application/json"}, body))
  TestResponse.new(status: response.status_code, json: JSON.parse(response.body), headers: response.headers)
end

private def put_json(path : String, body : String) : TestResponse
  response = call_request_on_app(HTTP::Request.new("PUT", path,
    HTTP::Headers{"Content-Type" => "application/json"}, body))
  TestResponse.new(status: response.status_code, json: JSON.parse(response.body), headers: response.headers)
end

private def delete_req(path : String) : TestResponse
  response = call_request_on_app(HTTP::Request.new("DELETE", path))
  TestResponse.new(status: response.status_code, json: JSON.parse(response.body), headers: response.headers)
end

private def mini_flow(name : String) : String
  %({"name":"#{name}","description":"d","data":{"nodes":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}}})
end

describe "flow CRUD routes" do
  before_all do
    configure_test_app
    Crysflow::Components::Registry.boot!
  end

  it "creates, reads, lists, updates (with version token) and deletes flows" do
    created = post_json("/api/v1/flows", mini_flow("crud-flow"))
    created.status.should eq(201)
    id = created.json["flow"]["id"].as_s
    id.should_not be_empty

    fetched = json_request("GET", "/api/v1/flows/#{id}")
    fetched.status.should eq(200)
    fetched.json["name"].as_s.should eq("crud-flow")

    listed = json_request("GET", "/api/v1/flows?search=crud")
    listed.json["flows"].as_a.map { |f| f["name"].as_s }.should contain("crud-flow")

    stale = put_json("/api/v1/flows/#{id}", %({"name":"renamed","data":{"nodes":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}},"version_token":99}))
    stale.status.should eq(409)

    ok_put = put_json("/api/v1/flows/#{id}", %({"name":"renamed","data":{"nodes":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}},"version_token":1}))
    ok_put.status.should eq(200)
    json_request("GET", "/api/v1/flows/#{id}").json["name"].as_s.should eq("renamed")

    deleted = delete_req("/api/v1/flows/#{id}")
    deleted.status.should eq(200)
    json_request("GET", "/api/v1/flows/#{id}").status.should eq(404)
  end

  it "duplicates a flow under a new name and keeps versions" do
    created = post_json("/api/v1/flows", mini_flow("dup-source"))
    id = created.json["flow"]["id"].as_s

    copy = post_json("/api/v1/flows/#{id}/duplicate", %({"name":"dup-copy"}))
    copy.status.should eq(201)
    copy.json["flow"]["name"].as_s.should eq("dup-copy")
    copy.json["flow"]["id"].as_s.should_not eq(id)

    repo = Crysflow::FlowRoutes.repository
    repo.versions(id).map { |v| v[0] }.should eq([1])
    put_json("/api/v1/flows/#{id}", %({"name":"renamed-again","data":{"nodes":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}}}))
    repo.versions(id).map { |v| v[0] }.should eq([1, 2])
  end

  it "manages folders and unassigns flows on folder deletion" do
    folder = post_json("/api/v1/folders", %({"name":"my-folder","description":"d"}))
    folder.status.should eq(201)
    folder_id = folder.json["id"].as_s

    created = post_json("/api/v1/flows", %({"name":"in-folder","folder_id":"#{folder_id}","data":{"nodes":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}}}))
    flow_id = created.json["flow"]["id"].as_s

    in_folder = json_request("GET", "/api/v1/flows?folder_id=#{folder_id}")
    in_folder.json["flows"].as_a.map { |f| f["id"].as_s }.should contain(flow_id)

    delete_req("/api/v1/folders/#{folder_id}").status.should eq(200)
    after = json_request("GET", "/api/v1/flows/#{flow_id}")
    after.json["folder_id"].as_s?.should be_nil
  end

  it "imports a flow document and exports it back" do
    imported = post_json("/api/v1/flows/upload", mini_flow("imported-flow"))
    imported.status.should eq(200)
    imported.json["imported"].as_a.size.should eq(1)

    download = call_request_on_app(HTTP::Request.new("GET", "/api/v1/flows/#{imported.json["imported"][0].as_s}/download"))
    download.status_code.should eq(200)
    JSON.parse(download.body)["name"].as_s.should eq("imported-flow")
  end
end
