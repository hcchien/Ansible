Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")
modules = for file <- ["queries.ex", "account_notifications.ex"], {module, beam} <- Code.compile_file(file) do
  File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
  module
end
unless Enum.sort(modules) == Enum.sort([AnsibleRelay.AccountNotifications, AnsibleRelay.ReadModel.Queries]), do: raise("Unexpected patched modules")
