Code.prepend_paths(Path.wildcard("/runtime/lib/*/ebin"))
Code.compiler_options(ignore_module_conflict: true)
File.mkdir_p!("ebin")
modules = Code.compile_file("hosted_content_store.ex")
unless Enum.map(modules, &elem(&1, 0)) == [AnsibleRelay.HostedContentStore], do: raise("Unexpected patch modules")
for {module, beam} <- modules do
  File.write!(Path.join("ebin", Atom.to_string(module) <> ".beam"), beam)
end
IO.puts("Compiled HostedContentStore only; existing boot/module list retained")
