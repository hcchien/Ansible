# Compile only the reviewed modules against the exact production dependencies.
# No credentials, runtime config, dependency fetch, database or network access.
Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")

modules =
  for file <- ["public_reads.ex", "legacy_content_migration.ex", "queries.ex", "release.ex"],
      {module, beam} <- Code.compile_file(file) do
    File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
    module
  end

[app_file] = Path.wildcard("/runtime/lib/ansible_relay-*/ebin/ansible_relay.app")
{:ok, [{:application, :ansible_relay, spec}]} = :file.consult(app_file)
spec = Keyword.update!(spec, :modules, &Enum.uniq(&1 ++ modules))
File.write!("ebin/ansible_relay.app", :io_lib.format(~c"~tp.~n", [{:application, :ansible_relay, spec}]))

# Production starts in embedded mode: updating .app alone does not add new
# modules to the release's precomputed boot load instructions. Keep all original
# instructions and insert the new module into the existing application load.
patch_boot = fn recurse, term ->
  case term do
    {:primLoad, loaded} when is_list(loaded) ->
      if AnsibleRelay.PublicReads in loaded,
        do: {:primLoad, Enum.uniq(loaded ++ [AnsibleRelay.LegacyContentMigration])},
        else: term

    {:application, :ansible_relay, _old_spec} ->
      {:application, :ansible_relay, spec}

    tuple when is_tuple(tuple) ->
      tuple |> Tuple.to_list() |> Enum.map(&recurse.(recurse, &1)) |> List.to_tuple()

    list when is_list(list) ->
      Enum.map(list, &recurse.(recurse, &1))

    other ->
      other
  end
end

changed =
  for boot <- Path.wildcard("/runtime/releases/*/*.boot"),
      original = boot |> File.read!() |> :erlang.binary_to_term(),
      patched = patch_boot.(patch_boot, original),
      patched != original do
    target = Path.join("releases", Path.relative_to(boot, "/runtime/releases"))
    File.mkdir_p!(Path.dirname(target))
    File.write!(target, :erlang.term_to_binary(patched))
    File.write!(Path.rootname(target) <> ".script", :io_lib.format(~c"~tp.~n", [patched]))
    {:script, _, instructions} = patched

    unless Enum.any?(instructions, fn
             {:primLoad, loaded} -> AnsibleRelay.LegacyContentMigration in loaded
             _ -> false
           end),
           do: raise("Patched application boot must preload the migration module")

    target
  end

if changed == [], do: raise("No application boot file was patched")
IO.inspect(changed, label: "Updated embedded boot files")
IO.puts("Compiled four reviewed legacy adoption modules against the pinned production release.")
