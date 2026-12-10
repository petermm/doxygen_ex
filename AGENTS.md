# AGENTS Guide

## Project Overview

`doxygen_ex` is an Elixir library and Mix task (`mix doxygen_ex`) that converts Doxygen XML output from C projects (`.c`/`.h` file compounds and struct XML) into searchable ExDoc HTML documentation.

- Main CLI/library entrypoint: `DoxygenEx.convert/2` (reads `doc/xml/` by default and writes `doc/api/`)
- Reusable pipeline modules: `DoxygenEx.Parser` and `DoxygenEx.ParseStructs` can also be called directly to embed C API `ExDoc.ModuleNode` entries into custom ExDoc builds

## Repository Layout

- `lib/doxygen_ex.ex` - top-level conversion pipeline, ExDoc invocation, and Makeup C signature highlighting
- `lib/doxygen_ex/config.ex` - configuration defaults (`:doxygen_ex, :exdoc`), file patterns, and optional `atomvm_groups/0` preset
- `lib/doxygen_ex/parse_error.ex` - `DoxygenEx.ParseError` exception raised on malformed or unreadable XML input
- `lib/doxygen_ex/parser.ex` - XML directory scanning, fail-fast XML parsing (`parse_xml!/2`), module merging/disambiguation, and process-scoped `refid` reference resolution
- `lib/doxygen_ex/xml_processor.ex` - single-pass XML extraction: document-order C types, `linked_type`, `<array>` suffixes, macro/enum initializers, and `bodyfile == file` source extraction guards
- `lib/doxygen_ex/optimized_text_extractor.ex` - inline Doxygen markup extraction (`<computeroutput>`, `<emphasis>`, `<bold>`, `<ulink>`, `<sp>`)
- `lib/doxygen_ex/doc_builder.ex` - Markdown section assembly and `fix_unclosed_backticks/1`
- `lib/doxygen_ex/parse_functions.ex` - function signature and parameter parsing helpers
- `lib/doxygen_ex/parse_structs.ex` - `ExDoc.ModuleNode` and `ExDoc.DocNode` construction
- `lib/doxygen_ex/language_c.ex` - `ExDoc.Language` implementation for C
- `lib/doxygen_ex/performance_benchmark.ex` - local benchmarking helpers
- `lib/mix/tasks/doxygen_ex.ex` - `mix doxygen_ex` CLI task (`--xml-dir` / `-x`, `--output-dir` / `-o`, `--fail-on-empty`)
- `test/` - ExUnit suite, including `test/doxygenex/fixtures/` and `test/doxygenex/regression_test.exs`
- `.github/workflows/ci.yml` - CI workflow (formatting, strict compile, `mix test`, fixture docs check)

Note: `doc/xml/` and `doc/api/` are gitignored local working directories and are not committed to the repository.

## Common Commands

1. Install dependencies:
```sh
mix deps.get
```

2. Format and static checks:
```sh
mix format --check-formatted
mix compile --warnings-as-errors
```

3. Run ExUnit tests:
```sh
mix test
```

4. Generate docs (default paths or explicit paths; pass `--fail-on-empty` in CI):
```sh
mix doxygen_ex
mix doxygen_ex --xml-dir path/to/xml --output-dir path/to/output --fail-on-empty
```

5. Fixture smoke check (matches CI):
```sh
mkdir -p tmp/ci-xml
cp test/doxygenex/fixtures/complete_module.xml tmp/ci-xml/complete_module_8c.xml
cp test/doxygenex/fixtures/sample_struct.xml tmp/ci-xml/struct_sample.xml
mix doxygen_ex --xml-dir tmp/ci-xml --output-dir tmp/ci-docs
test -s tmp/ci-docs/index.html && test -s tmp/ci-docs/complete_module.html
rm -rf tmp/ci-xml tmp/ci-docs
```

## Expected Workflow & Notes for Agents

1. Make changes under `lib/` and pair parser, type-extraction, or Markdown fixes with targeted tests in `test/doxygenex/regression_test.exs` (or the relevant `test/doxygenex/*_test.exs` file).
2. Run `mix format --check-formatted`, `mix compile --warnings-as-errors`, and `mix test` before finishing.
3. Key module boundaries when debugging generated docs:
   - Malformed C signatures, parameter arrays (`[]`), macro/enum initializers, or wrong function source snippets: check `lib/doxygen_ex/xml_processor.ex`.
   - Lost inline code or formatting in descriptions: check `lib/doxygen_ex/optimized_text_extractor.ex`.
   - Section Markdown, parameter lists, or backtick escaping: check `lib/doxygen_ex/doc_builder.ex`.
   - Module grouping, `doc_line`, anchors, or ExDoc node structure: check `lib/doxygen_ex/parse_structs.ex`.
4. Reference resolution indexes symbols per `DoxygenEx.Parser.parse_xml_directory/1` call in process-local state (using Doxygen `refid` first, then type/name fallbacks, or plain text when unresolved) so concurrent conversions stay isolated.
5. Invalid or unreadable XML raises `DoxygenEx.ParseError` (caught and converted to `Mix.Error` by `mix doxygen_ex`) so CI builds fail instead of silently dropping modules.
