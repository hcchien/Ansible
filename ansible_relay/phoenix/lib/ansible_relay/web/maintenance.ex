defmodule AnsibleRelay.Web.Maintenance do
  @moduledoc "HTTP-only maintenance listener; no database or background writers start."
  import Plug.Conn
  def init(opts), do: opts

  def call(%{method: "GET", request_path: "/health"} = conn, _opts) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, ~s({"status":"maintenance","content_storage":"direct"}))
  end

  def call(conn, _opts) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("retry-after", "60")
    |> send_resp(503, ~s({"error":"maintenance","retry_after_seconds":60}))
  end
end
