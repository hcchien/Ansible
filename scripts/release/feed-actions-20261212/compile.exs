Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")
modules = for file <- ~w(hosted_content_store.ex queries.ex read_plane_controller.ex), {module, beam} <- Code.compile_file(file) do
 File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
 module
end
unless Enum.sort(modules) == Enum.sort([AnsibleRelay.HostedContentStore, AnsibleRelay.ReadModel.Queries, AnsibleRelay.Web.Controllers.ReadPlaneController]), do: raise("Unexpected modules")
IO.puts("Compiled three existing engagement modules")
