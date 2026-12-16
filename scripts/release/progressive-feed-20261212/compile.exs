Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")
modules = for file <- ~w(public_reads.ex legacy_content_migration.ex queries.ex read_plane_controller.ex router.ex), {module, beam} <- Code.compile_file(file) do
  File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
  module
end
expected = [AnsibleRelay.PublicReads, AnsibleRelay.LegacyContentMigration, AnsibleRelay.ReadModel.Queries, AnsibleRelay.Web.Controllers.ReadPlaneController, AnsibleRelay.Web.Router]
unless Enum.sort(modules) == Enum.sort(expected), do: raise("Unexpected compiled modules")
[app_file] = Path.wildcard("/runtime/lib/ansible_relay-*/ebin/ansible_relay.app")
{:ok, [{:application, :ansible_relay, spec}]} = :file.consult(app_file)
unless Enum.all?(modules, &(&1 in Keyword.fetch!(spec, :modules))), do: raise("Unexpected new boot module")
IO.puts("Compiled five existing progressive feed modules")
