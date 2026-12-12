defmodule DoxygenEx do
  @moduledoc """
  Converts Doxygen XML documentation to ExDoc format.

  Simple converter that parses Doxygen XML and generates ExDoc-compatible documentation.
  """

  require Logger
  alias DoxygenEx.{Parser, Config}
  alias DoxygenEx.ParseStructs

  @doc """
  Converts Doxygen XML to ExDoc documentation.

  ## Parameters

  - `xml_dir` - Directory containing Doxygen XML files
  - `output_dir` - Output directory for generated documentation
  - `opts` - `:fail_on_empty` rejects empty input; `:mermaid` exports and links
    Mermaid collaboration diagrams for structs. Both default to `false`.

  ## Example

      DoxygenEx.convert("doctest/xml", "docs/api")
  """
  def convert(xml_dir, output_dir, opts \\ []) do
    start_time = System.monotonic_time(:millisecond)
    fail_on_empty? = Keyword.get(opts, :fail_on_empty, false)
    Logger.info("Converting Doxygen XML from #{xml_dir} to #{output_dir}")

    # Parse XML files and extract modules
    parse_start_time = System.monotonic_time(:millisecond)
    modules = Parser.parse_xml_directory(xml_dir)
    parse_time = System.monotonic_time(:millisecond) - parse_start_time
    Logger.info("XML parsing took #{parse_time}ms")

    if fail_on_empty? and modules == [] do
      raise DoxygenEx.ParseError,
        path: xml_dir,
        reason: :empty,
        message: "No documentable C modules found in XML directory: #{xml_dir}"
    end

    # Generate ExDoc documentation
    doc_start_time = System.monotonic_time(:millisecond)
    result = generate_documentation(modules, output_dir, opts)
    doc_time = System.monotonic_time(:millisecond) - doc_start_time
    Logger.info("Documentation generation took #{doc_time}ms")

    total_time = System.monotonic_time(:millisecond) - start_time
    Logger.info("Total conversion time: #{total_time}ms")

    result
  end

  # Generate ExDoc documentation
  defp generate_documentation(modules, output_dir, opts) do
    {modules, assets} =
      if opts[:mermaid], do: link_diagrams(modules), else: {modules, %{}}

    # Create ExDoc configuration using centralized config
    base_config = Config.exdoc_config()

    config =
      ExDoc.Config.build(
        groups_for_modules: base_config.groups_for_modules,
        source_url: base_config.source_url,
        source_ref: base_config.source_ref
      )

    # Build module nodes
    module_nodes = ParseStructs.build_module_node(modules, config)
    main_page = base_config.main || default_main_page(module_nodes)

    formatter_config =
      ExDoc.Formatter.Config.build(base_config.project, base_config.version,
        output: output_dir,
        assets: assets,
        source_url: base_config.source_url,
        homepage_url: base_config.homepage_url,
        main: main_page,
        logo: base_config.logo,
        cover: base_config.cover,
        formatters: base_config.formatters
      )

    # Apply final backtick fix to all module nodes before HTML generation
    fixed_module_nodes = fix_backticks_in_module_nodes(module_nodes)

    # ExDoc selects sidebar assets by wildcard. Older untracked assets left by
    # earlier builds must not be selected instead of the newly generated file.
    output_dir
    |> Path.join("dist/sidebar_items-*.js")
    |> Path.wildcard()
    |> Enum.each(&File.rm!/1)

    # Run the formatter pipeline (autolink + highlight + render).
    ExDoc.Formatter.run(
      ExDoc.Formatter.HTML,
      formatter_config,
      fixed_module_nodes,
      fixed_module_nodes,
      []
    )

    apply_makeup_signature_highlighting(output_dir)

    Logger.info("Documentation generated in #{output_dir}")
    :ok
  end

  defp link_diagrams(modules) do
    {modules, files} =
      Enum.map_reduce(modules, [], fn {module, items}, files ->
        {items, files} =
          Enum.map_reduce(items, files, fn
            %{mermaid: graph} = item, acc when is_binary(graph) ->
              filename = URI.encode("#{module}.#{item.name}", &URI.char_unreserved?/1) <> ".mmd"
              link = "[Collaboration diagram (Mermaid source)](diagrams/#{URI.encode(filename)})"
              {%{item | doc: item.doc <> "\n\n" <> link}, [{filename, graph} | acc]}

            item, acc ->
              {item, acc}
          end)

        {{module, items}, files}
      end)

    {modules, if(files == [], do: %{}, else: %{files => "diagrams"})}
  end

  defp default_main_page([%ExDoc.ModuleNode{id: id} | _]) when is_binary(id), do: id
  defp default_main_page(_), do: "api-reference"

  # Final safety check to fix any remaining unclosed backticks in module nodes
  defp fix_backticks_in_module_nodes(module_nodes) when is_list(module_nodes) do
    Enum.map(module_nodes, &fix_backticks_in_module_node/1)
  end

  defp fix_backticks_in_module_node(%ExDoc.ModuleNode{} = module_node) do
    # Fix docs in the module node's doc groups
    fixed_groups =
      Enum.map(module_node.docs_groups, fn group ->
        fixed_docs = Enum.map(group.docs, &fix_backticks_in_doc_node/1)
        %{group | docs: fixed_docs}
      end)

    %{module_node | docs_groups: fixed_groups}
  end

  defp fix_backticks_in_doc_node(%ExDoc.DocNode{} = doc_node) do
    # Fix the doc AST by processing any remaining text content
    fixed_doc = fix_backticks_in_ast(doc_node.doc)
    %{doc_node | doc: fixed_doc}
  end

  defp fix_backticks_in_ast(ast) when is_list(ast) do
    Enum.map(ast, &fix_backticks_in_ast/1)
  end

  defp fix_backticks_in_ast({tag, attrs, content}) when is_list(content) do
    {tag, attrs, fix_backticks_in_ast(content)}
  end

  defp fix_backticks_in_ast({tag, attrs, content}) when is_binary(content) do
    fixed_content = fix_unclosed_backticks_in_text(content)
    {tag, attrs, fixed_content}
  end

  defp fix_backticks_in_ast(content) when is_binary(content) do
    fix_unclosed_backticks_in_text(content)
  end

  defp fix_backticks_in_ast(other), do: other

  # Helper function to fix unclosed backticks in text content
  defp fix_unclosed_backticks_in_text(text) when is_binary(text) do
    # Split content by triple backticks to separate code blocks from regular text
    parts = String.split(text, "```")

    # Check backticks only in non-code-block parts (even indices)
    non_code_parts =
      parts
      |> Enum.with_index()
      |> Enum.filter(fn {_, i} -> rem(i, 2) == 0 end)
      |> Enum.map(&elem(&1, 0))

    non_code_content = Enum.join(non_code_parts, "")

    # Count backticks only in non-code content
    backtick_count = String.graphemes(non_code_content) |> Enum.count(&(&1 == "`"))

    # If odd number of backticks in non-code content, escape backticks only in non-code parts
    if rem(backtick_count, 2) == 1 do
      parts
      |> Enum.with_index()
      |> Enum.map(fn {part, index} ->
        if rem(index, 2) == 0 do
          # Non-code part: escape backticks
          String.replace(part, "`", "\\`")
        else
          # Code block part: leave unchanged
          part
        end
      end)
      |> Enum.join("```")
    else
      text
    end
  end

  defp apply_makeup_signature_highlighting(output_dir) do
    output_dir
    |> Path.join("*.html")
    |> Path.wildcard()
    |> Enum.each(fn html_file ->
      content = File.read!(html_file)

      highlighted_content =
        Regex.replace(
          ~r/<h1 class="signature" translate="no">([^<]+)<\/h1>/,
          content,
          fn full, signature ->
            if c_function_signature?(signature) do
              highlighted_signature =
                signature
                |> html_unescape()
                |> Makeup.highlight_inner_html(lexer: Makeup.Lexers.CLexer)

              ~s(<h1 class="signature" translate="no"><code class="makeup c" translate="no">#{highlighted_signature}</code></h1>)
            else
              full
            end
          end
        )

      if highlighted_content != content do
        File.write!(html_file, highlighted_content)
      end
    end)
  end

  defp html_unescape(value) when is_binary(value) do
    value
    |> String.replace("&amp;", "&")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
  end

  defp c_function_signature?(signature) when is_binary(signature) do
    normalized =
      signature
      |> html_unescape()
      |> String.trim()

    String.contains?(normalized, "(") and
      String.contains?(normalized, ")") and
      not String.contains?(normalized, "{") and
      not String.contains?(normalized, "}") and
      not String.contains?(normalized, "::")
  end

  # Group functions by module and deduplicate
  def group_by_module(parsed_data) do
    parsed_data
    |> Enum.group_by(fn {module_name, _functions} -> module_name end)
    |> Enum.map(fn {module_name, module_data} ->
      all_functions =
        module_data
        |> Enum.flat_map(fn {_name, functions} -> functions end)
        |> deduplicate_functions()
        |> Enum.sort_by(& &1.name)

      {module_name, all_functions}
    end)
  end

  # Deduplicate items by {type, name, arity}.
  # Prefer full struct definitions over typedefs, .c implementations over .h declarations,
  # and populated docs over placeholder fallback text.
  def deduplicate_functions(functions) do
    functions
    |> Enum.group_by(fn func ->
      type = Map.get(func, :type, :function)
      sig = Map.get(func, :signature, "")

      arity =
        if type in [:function, :macro] do
          ParseStructs.count_params(sig)
        else
          0
        end

      {type, func.name, arity}
    end)
    |> Enum.map(fn {_key, duplicate_functions} ->
      duplicate_functions
      |> Enum.sort_by(&deduplication_priority/1)
      |> List.first()
    end)
  end

  defp deduplication_priority(item) do
    type = Map.get(item, :type, :function)
    sig = to_string(Map.get(item, :signature, ""))
    doc = to_string(Map.get(item, :doc, ""))

    kind_rank =
      if type == :type do
        if String.starts_with?(sig, "%") or String.starts_with?(sig, "struct "), do: 0, else: 1
      else
        0
      end

    file_rank =
      case Map.get(item, :source) do
        %{file: file} when is_binary(file) ->
          cond do
            String.ends_with?(file, ".c") -> 0
            String.ends_with?(file, ".h") -> 1
            true -> 2
          end

        _ ->
          3
      end

    doc_rank = if doc not in ["", "No description available"], do: 0, else: 1

    {kind_rank, file_rank, doc_rank}
  end

  # Generate module name from file name
  def generate_module_name(file_name) do
    base_name =
      file_name
      |> Path.basename()
      |> String.replace(~r/\.[ch]$/, "")
      |> String.replace(~r/[^a-zA-Z0-9_]/, "_")

    # Convert to PascalCase for module name
    module_name = base_name

    "#{module_name}"
  end
end
