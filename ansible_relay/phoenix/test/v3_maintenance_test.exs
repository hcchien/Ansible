defmodule AnsibleRelay.V3MaintenanceTest do
  use ExUnit.Case, async: true
  import Plug.Test

  test "maintenance permits liveness while blocking reads and writes" do
    health = AnsibleRelay.Web.Maintenance.call(conn(:get, "/health"), [])
    assert health.status == 200
    assert Jason.decode!(health.resp_body)["status"] == "maintenance"

    for {method, path} <- [{:get, "/readyz"}, {:post, "/api/v3/content"}, {:post, "/api/v1/ops"}] do
      response = AnsibleRelay.Web.Maintenance.call(conn(method, path), [])
      assert response.status == 503
      assert Plug.Conn.get_resp_header(response, "retry-after") == ["60"]
    end
  end
end
