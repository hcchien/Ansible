Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")
modules = for file <- ~w(board_subscriptions.ex board_subscriptions_controller.ex queries.ex read_plane_controller.ex router.ex), {module, beam} <- Code.compile_file(file) do
  File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
  module
end
expected = [AnsibleRelay.BoardSubscriptions, AnsibleRelay.Web.Controllers.BoardSubscriptionsController, AnsibleRelay.ReadModel.Queries, AnsibleRelay.Web.Controllers.ReadPlaneController, AnsibleRelay.Web.Router]
unless Enum.sort(modules) == Enum.sort(expected), do: raise("Unexpected compiled modules")
[app_file] = Path.wildcard("/runtime/lib/ansible_relay-*/ebin/ansible_relay.app")
{:ok, [{:application, :ansible_relay, spec}]} = :file.consult(app_file)
old_modules = Keyword.fetch!(spec, :modules)
new_modules = modules -- old_modules
unless Enum.sort(new_modules) == Enum.sort([AnsibleRelay.BoardSubscriptions, AnsibleRelay.Web.Controllers.BoardSubscriptionsController]), do: raise("Unexpected added modules")
spec = Keyword.put(spec, :modules, Enum.uniq(old_modules ++ modules))
File.write!("ebin/ansible_relay.app", :io_lib.format("~p.~n", [{:application, :ansible_relay, spec}]))
IO.puts("Compiled five subscription modules; registered two new modules")

# Embedded OTP releases preload modules from their boot instruction lists.
# Updating .app alone cannot make newly added modules callable in that mode.
# Preserve every existing instruction; extend only this application's module lists.
boot_files = Path.wildcard("/runtime/releases/*/*.boot")
patched_files = Enum.flat_map(boot_files, fn file ->
  {:script, identity, instructions} = :erlang.binary_to_term(File.read!(file))
  instructions = Enum.map(instructions, fn
    {:primLoad, loaded} = instruction ->
      if AnsibleRelay.Web.Router in loaded,
        do: {:primLoad, Enum.uniq(loaded ++ new_modules)}, else: instruction
    {:apply, {:application, :load, [{:application, :ansible_relay, app_spec}]}} ->
      app_spec = Keyword.update!(app_spec, :modules, &Enum.uniq(&1 ++ new_modules))
      {:apply, {:application, :load, [{:application, :ansible_relay, app_spec}]}}
    instruction -> instruction
  end)
  patched = {:script, identity, instructions}
  if patched == :erlang.binary_to_term(File.read!(file)) do
    []
  else
    relative = Path.relative_to(file, "/runtime/releases")
    output = Path.join("boot", relative)
    File.mkdir_p!(Path.dirname(output))
    File.write!(output, :erlang.term_to_binary(patched))
    File.write!(Path.rootname(output) <> ".script", :io_lib.format("~p.~n", [patched]))
    [relative]
  end
end)
unless Enum.any?(patched_files, &String.ends_with?(&1, "/start.boot")), do: raise("Production boot modules were not updated")
IO.puts("Registered new modules in embedded boot files: #{inspect(patched_files)}")
