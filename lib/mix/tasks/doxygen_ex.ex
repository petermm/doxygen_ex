defmodule Mix.Tasks.DoxygenEx do
  @moduledoc """
  Generate C documentation from Doxygen XML files.

  This task converts Doxygen XML files to HTML documentation using DoxygenEx.

  ## Usage

      mix doxygen_ex --xml-dir path/to/xml --output-dir docs/api [--fail-on-empty] [--mermaid]

  By default, converts XML files from `doc/xml/` to HTML documentation in `doc/api/`.
  Pass `--mermaid` to export struct collaboration graphs as linked `.mmd` files.
  """

  use Mix.Task

  @shortdoc "Generate C documentation from Doxygen XML"

  def run(args) do
    Mix.Task.run("app.start")

    {opts, positional, invalid} =
      OptionParser.parse(args,
        strict: [
          xml_dir: :string,
          output_dir: :string,
          fail_on_empty: :boolean,
          mermaid: :boolean
        ],
        aliases: [x: :xml_dir, o: :output_dir]
      )

    if positional != [] or invalid != [] do
      Mix.raise(
        "Invalid arguments. Usage: mix doxygen_ex --xml-dir path/to/xml --output-dir path/to/output [--fail-on-empty] [--mermaid]"
      )
    end

    xml_path = Keyword.get(opts, :xml_dir, "doc/xml/")
    output_path = Keyword.get(opts, :output_dir, "doc/api")

    Mix.shell().info("Generating documentation from Doxygen XML...")
    Mix.shell().info("Source: #{xml_path}")
    Mix.shell().info("Output: #{output_path}")

    unless File.dir?(xml_path), do: Mix.raise("XML directory does not exist: #{xml_path}")

    try do
      DoxygenEx.convert(xml_path, output_path, Keyword.take(opts, [:fail_on_empty, :mermaid]))
    rescue
      e in DoxygenEx.ParseError -> Mix.raise(Exception.message(e))
    end

    Mix.shell().info("Documentation generated successfully!")
    Mix.shell().info("Open #{output_path}/index.html to view the documentation.")
  end
end
