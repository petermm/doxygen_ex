defmodule DoxygenEx.ParseStructs do
  @moduledoc """
  Struct parsing and documentation building for DoxygenEx.

  This module provides a simplified interface using the XmlProcessor.
  """

  require Logger
  alias DoxygenEx.XmlProcessor
  @default_markdown_processor {ExDoc.Markdown.Earmark, []}

  # Extract structs from XML directory
  def extract_structs(xml_dir) do
    xml_dir
    |> File.ls!()
    |> Enum.filter(&String.ends_with?(&1, ".xml"))
    |> Enum.filter(&DoxygenEx.Config.is_struct_file?/1)
    |> Enum.map(&parse_struct_file(Path.join(xml_dir, &1)))
    |> Enum.reject(&is_nil/1)
  end

  # Parse individual struct file
  def parse_struct_file(file_path) do
    case File.read(file_path) do
      {:ok, xml_content} ->
        parse_struct_content(xml_content, file_path)

      {:error, reason} ->
        Logger.warning("Failed to read struct file #{file_path}: #{reason}")
        nil
    end
  end

  # Parse struct content from XML
  def parse_struct_content(xml_content, _file_path) do
    try do
      parsed_xml = SweetXml.parse(xml_content)

      XmlProcessor.extract_structs(parsed_xml)
      |> List.first()
    rescue
      e ->
        Logger.warning("Failed to parse struct XML: #{Exception.message(e)}")
        nil
    end
  end

  # Build module node for ExDoc
  def build_module_node(grouped_items, config \\ %{}) do
    grouped_items
    |> Enum.map(fn {module_name, items} ->
      # Build module documentation
      module_doc = build_module_doc(module_name)

      # Build docs based on item types
      {docs, typespecs} = build_docs_and_typespecs(items)

      # Build doc group nodes with actual doc nodes inside
      docs_groups = build_doc_group_nodes(docs)

      # Determine module group from config
      group =
        if config_groups = Map.get(config, :groups_for_modules) do
          ExDoc.Config.match_module(config_groups, module_name, module_name, %{}) || nil
        end

      # Create module node
      %ExDoc.ModuleNode{
        id: module_name,
        title: module_name,
        nested_context: nil,
        nested_title: module_name,
        module: module_name,
        group: group,
        deprecated: nil,
        doc: module_doc,
        source_doc: nil,
        source_format: :markdown,
        moduledoc_line: 1,
        moduledoc_file: nil,
        source_path: nil,
        source_url: nil,
        docs_groups: docs_groups,
        typespecs: typespecs,
        type: :module,
        language: DoxygenEx.LanguageC,
        annotations: [],
        metadata: %{}
      }
    end)
    |> sort_modules_for_sidebar(config)
  end

  # Build ExDoc.DocGroupNode structs from sorted doc nodes
  defp build_doc_group_nodes(docs) do
    docs
    |> Enum.group_by(fn doc -> doc.group end)
    |> Enum.map(fn {group_name, group_docs} ->
      %ExDoc.DocGroupNode{
        title: group_name,
        docs: group_docs
      }
    end)
    |> Enum.sort_by(fn group ->
      case group.title do
        :Functions -> 0
        "Functions" -> 0
        :Types -> 1
        "Types" -> 1
        :Enums -> 2
        "Enums" -> 2
        :Macros -> 3
        "Macros" -> 3
        _ -> 4
      end
    end)
  end

  # Build docs and typespecs from items
  defp build_docs_and_typespecs(items) do
    docs = []
    typespecs = []

    items
    |> Enum.reduce({docs, typespecs}, fn item, {acc_docs, acc_typespecs} ->
      case item.type do
        :type ->
          type_node = build_type_node(item)
          {[type_node | acc_docs], acc_typespecs}

        :function ->
          function_node = build_function_node(item)
          {[function_node | acc_docs], acc_typespecs}

        :macro ->
          macro_node = build_macro_node(item)
          {[macro_node | acc_docs], acc_typespecs}

        :enum ->
          enum_node = build_enum_node(item)
          {[enum_node | acc_docs], acc_typespecs}

        _ ->
          {acc_docs, acc_typespecs}
      end
    end)
    |> then(fn {docs, typespecs} ->
      # Sort docs by type priority and then alphabetically within each type
      sorted_docs =
        docs
        |> Enum.sort_by(fn doc ->
          type_priority =
            case doc.type do
              :function -> 1
              :type -> 2
              :enum -> 3
              :macro -> 4
              _ -> 5
            end

          {type_priority, doc.id}
        end)

      {sorted_docs, Enum.reverse(typespecs)}
    end)
  end

  # Build module documentation
  def build_module_doc(module_name) do
    text =
      cond do
        module_name == "Types" ->
          "Type definitions extracted from C header files."

        String.ends_with?(module_name, ".c") or String.ends_with?(module_name, ".h") ->
          file_type = if String.ends_with?(module_name, ".c"), do: "source", else: "header"
          "Functions and definitions from the #{file_type} file `#{module_name}`."

        true ->
          "Documentation for #{module_name}."
      end

    fixed_text = fix_unclosed_backticks_in_content(text)
    ExDoc.Markdown.to_ast(fixed_text, markdown_options())
  end

  # Build function node for ExDoc
  def build_function_node(%{
        name: name,
        signature: signature,
        doc: doc_content,
        source: source
      }) do
    # Fix any remaining unclosed backticks before converting to AST
    fixed_doc_content = fix_unclosed_backticks_in_content(doc_content)
    # Convert markdown to AST
    doc_ast = ExDoc.Markdown.to_ast(fixed_doc_content, markdown_options())

    # Count parameters from signature
    arity = count_params(signature)

    %ExDoc.DocNode{
      id: "#{name}/#{arity}",
      name: name,
      arity: arity,
      group: :Functions,
      doc: doc_ast,
      doc_line: 1,
      defaults: [],
      specs: [],
      source_url: build_source_url(source),
      type: :function,
      annotations: [],
      deprecated: nil,
      signature: signature
    }
  end

  # Build type node for ExDoc
  def build_type_node(%{
        name: name,
        signature: signature,
        doc: doc_content,
        source: source
      }) do
    # Fix any remaining unclosed backticks before converting to AST
    fixed_doc_content = fix_unclosed_backticks_in_content(doc_content)
    # Convert markdown to AST
    doc_ast = ExDoc.Markdown.to_ast(fixed_doc_content, markdown_options())

    %ExDoc.DocNode{
      id: Atom.to_string(name),
      name: name,
      arity: 0,
      group: :Types,
      doc: doc_ast,
      doc_line: 1,
      defaults: [],
      specs: [],
      source_url: build_source_url(source),
      type: :type,
      annotations: [],
      deprecated: nil,
      signature: signature
    }
  end

  # Build enum node for ExDoc
  def build_enum_node(%{
        name: name,
        signature: signature,
        doc: doc_content,
        source: source
      }) do
    # Fix any remaining unclosed backticks before converting to AST
    fixed_doc_content = fix_unclosed_backticks_in_content(doc_content)
    # Convert markdown to AST
    doc_ast = ExDoc.Markdown.to_ast(fixed_doc_content, markdown_options())

    %ExDoc.DocNode{
      id: Atom.to_string(name),
      name: name,
      arity: 0,
      group: :Enums,
      doc: doc_ast,
      doc_line: 1,
      defaults: [],
      specs: [],
      source_url: build_source_url(source),
      type: :enum,
      annotations: [],
      deprecated: nil,
      signature: signature
    }
  end

  # Build macro node for ExDoc
  def build_macro_node(%{
        name: name,
        signature: signature,
        doc: doc_content,
        source: source
      }) do
    # Fix any remaining unclosed backticks before converting to AST
    fixed_doc_content = fix_unclosed_backticks_in_content(doc_content)
    # Convert markdown to AST
    doc_ast = ExDoc.Markdown.to_ast(fixed_doc_content, markdown_options())

    # Count parameters from signature
    arity = count_params(signature)

    %ExDoc.DocNode{
      id: "#{name}/#{arity}",
      name: name,
      arity: arity,
      group: :Macros,
      doc: doc_ast,
      doc_line: 1,
      defaults: [],
      specs: [],
      source_url: build_source_url(source),
      type: :macro,
      annotations: [],
      deprecated: nil,
      signature: signature
    }
  end

  # Count parameters in a signature
  def count_params(signature) do
    # Extract parameter list from signature
    case Regex.run(~r/\(([^)]*)\)/, signature) do
      [_, params_str] ->
        params_str
        |> String.trim()
        |> case do
          "" -> 0
          "void" -> 0
          params -> params |> String.split(",") |> length()
        end

      _ ->
        0
    end
  end

  # Helper function to fix unclosed backticks in final content
  defp fix_unclosed_backticks_in_content(content) when is_binary(content) do
    # Only check for unclosed backticks outside of code blocks
    # Split content by triple backticks to separate code blocks from regular text
    parts = String.split(content, "```")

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
      Logger.debug(
        "Found unclosed backticks in non-code content, escaping backticks in non-code parts only"
      )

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
      content
    end
  end

  defp fix_unclosed_backticks_in_content(content), do: content

  defp markdown_options do
    markdown_processor =
      Application.get_env(:doxygen_ex, :markdown_processor, @default_markdown_processor)

    [markdown_processor: markdown_processor]
  end

  defp sort_modules_for_sidebar(module_nodes, config) do
    group_order =
      config
      |> Map.get(:groups_for_modules, [])
      |> Enum.map(fn {group_name, _matcher} -> to_string(group_name) end)
      |> Enum.with_index()
      |> Map.new()

    max_group_index = map_size(group_order)

    Enum.sort_by(module_nodes, fn module_node ->
      group_name = if module_node.group, do: to_string(module_node.group), else: nil
      group_index = Map.get(group_order, group_name, max_group_index)
      {group_index, String.downcase(module_node.id)}
    end)
  end

  # Use ExDoc's repository URL handling and the configured source revision.
  def build_source_url(%{file: file, line: line})
      when is_binary(file) and file != "" and is_integer(line) and line > 0 do
    config = DoxygenEx.Config.exdoc_config()

    relative_path =
      Path.relative_to(Path.expand(file, config.source_root), Path.expand(config.source_root))

    if config.source_url not in [nil, ""] do
      source_config =
        ExDoc.Config.build(source_url: config.source_url, source_ref: config.source_ref)

      source_config.source_url_pattern.(relative_path, line)
    end
  end

  def build_source_url(%{path: path, line: line}), do: build_source_url(%{file: path, line: line})

  def build_source_url(_), do: nil

  @doc """
  Convert C types to Elixir types for documentation.
  """
  def convert_c_type_to_elixir(c_type) do
    trimmed_type = String.trim(c_type)

    case trimmed_type do
      "int" ->
        "integer()"

      "unsigned int" ->
        "non_neg_integer()"

      "long" ->
        "integer()"

      "unsigned long" ->
        "non_neg_integer()"

      "char *" ->
        "String.t()"

      "const char *" ->
        "String.t()"

      "char" ->
        "char()"

      "float" ->
        "float()"

      "double" ->
        "float()"

      "bool" ->
        "boolean()"

      "void *" ->
        "term()"

      "size_t" ->
        "non_neg_integer()"

      "uint32_t" ->
        "0..4294967295"

      "int*" ->
        "reference()"

      "void*" ->
        "reference()"

      "char*" ->
        "reference()"

      "CustomType" ->
        "CustomType"

      "struct MyStruct" ->
        "struct MyStruct"

      "enum MyEnum" ->
        "enum MyEnum"

      _ ->
        cond do
          String.ends_with?(trimmed_type, "*") ->
            "reference()"

          trimmed_type != "" and not String.contains?(trimmed_type, ["(", ")", "*"]) ->
            trimmed_type

          trimmed_type != "" ->
            "#{trimmed_type}()"

          true ->
            "term()"
        end
    end
  end
end
