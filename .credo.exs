%{
  configs: [
    %{
      name: "default",
      files: %{
        included: ["lib/", "test/"],
        excluded: []
      },
      checks: %{
        extra: [
          # NIF stubs mirror the Rust function signatures one-to-one.
          {Credo.Check.Refactor.FunctionArity, files: %{excluded: ["lib/muninn/native.ex"]}}
        ]
      }
    }
  ]
}
