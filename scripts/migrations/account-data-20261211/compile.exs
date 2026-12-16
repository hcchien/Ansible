# Compile only the allowlisted mapping modules against the deployed release.
Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")

files = ~w(legacy_account_mapping.ex legacy_follow_targets.ex public_reads.ex
  legacy_content_migration.ex hosted_content_store.ex projector.ex
  legacy_account_data_migration.ex release.ex)

modules = for file <- files, {module, beam} <- Code.compile_file(file) do
  File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
  module
end

[app_file] = Path.wildcard("/runtime/lib/ansible_relay-*/ebin/ansible_relay.app")
{:ok, [{:application, :ansible_relay, original_spec}]} = :file.consult(app_file)
new_modules = modules -- Keyword.fetch!(original_spec, :modules)
spec = Keyword.update!(original_spec, :modules, &Enum.uniq(&1 ++ modules))
File.write!("ebin/ansible_relay.app", :io_lib.format(~c"~tp.~n", [{:application, :ansible_relay, spec}]))

patch_boot = fn recurse, term ->
  case term do
    {:primLoad, loaded} when is_list(loaded) ->
      if AnsibleRelay.PublicReads in loaded,
        do: {:primLoad, Enum.uniq(loaded ++ new_modules)}, else: term
    {:application, :ansible_relay, _} -> {:application, :ansible_relay, spec}
    tuple when is_tuple(tuple) ->
      tuple |> Tuple.to_list() |> Enum.map(&recurse.(recurse, &1)) |> List.to_tuple()
    list when is_list(list) -> Enum.map(list, &recurse.(recurse, &1))
    other -> other
  end
end

changed = for boot <- Path.wildcard("/runtime/releases/*/*.boot"),
  original = boot |> File.read!() |> :erlang.binary_to_term(),
  patched = patch_boot.(patch_boot, original), patched != original do
  target = Path.join("releases", Path.relative_to(boot, "/runtime/releases"))
  File.mkdir_p!(Path.dirname(target))
  File.write!(target, :erlang.term_to_binary(patched))
  File.write!(Path.rootname(target) <> ".script", :io_lib.format(~c"~tp.~n", [patched]))
  {:script, _, instructions} = patched
  loaded = Enum.flat_map(instructions, fn
    {:primLoad, loaded} -> loaded
    _ -> []
  end)
  unless Enum.all?(new_modules, &(&1 in loaded)), do: raise("Missing embedded boot modules")
  target
end

if changed == [], do: raise("No application boot file patched")
IO.inspect(changed, label: "Patched embedded boot files")
IO.puts("Compiled eight allowlisted account data mapping modules")
