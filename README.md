# DoxygenEx

DoxygenEx converts Doxygen XML from C projects into searchable ExDoc HTML
documentation. It groups declarations by source module, merges `.c` and `.h`
definitions, and renders functions, structs, enums, macros, and typedefs with C
syntax highlighting.

## Requirements and setup

- Elixir 1.19 or later in the 1.x series, with a compatible Erlang/OTP installation.
- Doxygen if you need to generate XML from C sources.

From this checkout:

```sh
mix deps.get
mix test
```

The converter uses ExDoc ~> 0.40.5, SweetXml ~> 0.7, and Makeup C ~> 0.1. The lockfile records the
tested dependency versions. This repository does not assume a published Hex
package; use the checkout directly or as a local path dependency.

## Generate XML and HTML

For example, configure your C project's `Doxyfile` with:

```text
INPUT = src include
RECURSIVE = YES
FILE_PATTERNS = *.c *.h
OUTPUT_DIRECTORY = doc
GENERATE_XML = YES
XML_OUTPUT = xml
XML_PROGRAMLISTING = YES
GENERATE_HTML = NO
GENERATE_LATEX = NO
```

Adjust `INPUT` to your source layout. `XML_PROGRAMLISTING = YES` is optional:
enable it to include full source/macro listings from XML; with
`XML_PROGRAMLISTING = NO`, declarations, parameters, structs, enums, and macro
initializers are still extracted. See the
[Doxygen configuration reference](https://www.doxygen.nl/manual/config.html#cfg_generate_xml).

```sh
doxygen Doxyfile
mix doxygen_ex
```

The task reads `doc/xml/` and writes `doc/api/`. Open `doc/api/index.html` to
browse the result. Both directories are ignored by Git and must be generated
locally; the test suite uses committed XML fixtures instead.

For a C project outside this checkout:

```sh
mix doxygen_ex --xml-dir /path/to/c-project/doc/xml --output-dir doc/api
```

Short options are `-x` for the XML directory and `-o` for the output directory.
Pass `--fail-on-empty` in CI to fail if no documentable C modules are found.
Unknown flags and positional arguments are rejected. A missing XML directory
is an error. The library entrypoint is:

```elixir
DoxygenEx.convert("/path/to/xml", "/path/to/html")
# => :ok

DoxygenEx.convert("/path/to/xml", "/path/to/html", fail_on_empty: true)
```

## Mermaid collaboration diagrams

Run `mix doxygen_ex --mermaid` or pass `mermaid: true` to `DoxygenEx.convert/3`
to export `diagrams/<module>.<struct>.mmd` files and link them from the struct
documentation. Open a file in a Mermaid viewer or paste its contents into a
`mermaid` Markdown fence. The HTML does not load a JavaScript renderer.

Each arrow points from a struct to a type it uses. Labels show the member names
when Doxygen supplies them. The outlined node is the documented struct.
The converter reads `<collaborationgraph>` directly from the XML. Structs without
a graph have no diagram link.

Custom documentation builds can use the `:mermaid` field on parsed structs
without enabling file export:

```elixir
struct = DoxygenEx.ParseStructs.parse_struct_file("doc/xml/struct_context.xml")
if struct.mermaid, do: File.write!("Context.mmd", struct.mermaid)
```

## Project settings

Add configuration in the consuming Mix project's `config/config.exs`:

```elixir
import Config

config :doxygen_ex, :exdoc,
  project: "My C Library",
  version: "1.2.0",
  source_url: "https://github.com/example/my-c-library",
  source_ref: "v1.2.0",
  source_root: "/path/to/my-c-library",
  main: "api-reference",
  groups_for_modules: [
    Core: ~r/^(context|memory)$/,
    Other: ~r/.*/
  ]
```

The defaults are `DoxygenEx Project`, version `0.1.0`, no source URL, source
revision `main`, and the current directory as the source root. Without custom
groups, modules are listed alphabetically. Without `main`, the first module is
the landing page, or `api-reference` if there are no modules. `homepage_url`,
`logo`, and `cover` are also configurable. Output is HTML.

`source_root` is the repository root used to turn Doxygen's absolute source
paths into repository-relative links. Set it to the C project root when running
this converter from a separate checkout. ExDoc handles source link patterns for
the repository host. The existing `config :doxygen_ex, source_url: "..."` setting
is still supported; `:exdoc` settings take precedence.

For the original AtomVM sidebar grouping, use
`DoxygenEx.Config.atomvm_groups()` at runtime, after the project has compiled:

```elixir
Application.put_env(:doxygen_ex, :exdoc,
  groups_for_modules: DoxygenEx.Config.atomvm_groups()
)
DoxygenEx.convert("doc/xml", "doc/api")
```

All public macros are included by default. To restrict them, configure an
explicit list of names (strings or atoms); an empty list disables macros:

```elixir
config :doxygen_ex, :allowed_macros, ["ATOM_STR", "GET_LIST_ENTRY"]
```

## Development and validation

```sh
mix format --check-formatted
mix compile --warnings-as-errors
mix test
mix doxygen_ex --fail-on-empty
```

Spot-check `doc/api/index.html` and affected module pages after changing the
parser or Markdown assembly. GitHub Actions uses
[setup-beam](https://github.com/erlef/setup-beam) to run formatting, compilation,
tests, and a documentation smoke check from committed fixtures on Elixir
1.19/OTP 28 and Elixir 1.20/OTP 29.

## Current limitations

- Input focuses on Doxygen file XML for `.c`/`.h` files and struct XML. Standalone
  union, group, directory, and C++ class compounds are not supported.
- Malformed or unreadable XML files fail fast with `DoxygenEx.ParseError` (and cause
  `mix doxygen_ex` to exit with a `Mix.Error` naming the offending file); missing
  optional XML fields are tolerated.
- XML symbol names become atoms. Use XML from trusted projects; this is not a
  service for accepting arbitrary uploads.
- Description formatting supports a subset of Doxygen markup.
