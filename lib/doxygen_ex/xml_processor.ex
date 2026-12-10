defmodule DoxygenEx.XmlProcessor do
  @moduledoc """
  XML processing pipeline for DoxygenEx.

  This module provides efficient XML processing with:
  1. Single-pass element extraction instead of multiple filter operations
  2. Consolidated XPath queries to reduce XML traversal
  3. Optimized text extraction with minimal recursion
  4. Batch processing of similar elements
  """

  import SweetXml
  alias DoxygenEx.{Parser, DocBuilder}
  require Logger

  # Consolidated XPath for all public members in one query
  @all_members_xpath ~x"//memberdef[@prot='public']"l
  @struct_xpath ~x"//compounddef[@kind='struct']"l
  @compound_info_xpath ~x"//compounddef"o

  @doc """
  Optimized XML processing with single-pass element extraction.
  """
  def process_xml(xml_content, xml_path) do
    start_time = System.monotonic_time(:millisecond)

    try do
      xml_content = parse_xml(xml_content)
      compound_info = extract_compound_info_fast(xml_content)

      result =
        case compound_info.kind do
          "struct" -> extract_structs(xml_content)
          _ -> extract_all_elements(xml_content)
        end

      processing_time = System.monotonic_time(:millisecond) - start_time

      if processing_time > 100 do
        Logger.info(
          "Optimized processing of #{Path.basename(xml_path)} took #{processing_time}ms"
        )
      end

      result
    rescue
      e ->
        Logger.warning("Failed to process #{xml_path}: #{Exception.message(e)}")
        []
    end
  end

  @doc """
  Extract compound info with minimal XPath queries.
  """
  def extract_compound_info_fast(xml_content) do
    compound = xml_content |> xpath(@compound_info_xpath)

    if compound do
      %{
        name: compound |> xpath(~x"./compoundname/text()"s),
        kind: compound |> xpath(~x"./@kind"s)
      }
    else
      %{name: "", kind: ""}
    end
  end

  @doc """
  Single-pass extraction of all elements with type-based processing.
  """
  def extract_all_elements(xml_content) do
    xml_content = parse_xml(xml_content)
    # Index the file-level listing once, using Doxygen line numbers.
    file_source = xml_content |> xpath(~x"//compounddef/programlisting"o) |> index_source_lines()

    # Single XPath query to get all public members
    all_members = xml_content |> xpath(@all_members_xpath)

    # Process all members in a single pass, categorizing by kind
    all_members
    |> Enum.reduce(%{functions: [], enums: [], macros: [], typedefs: []}, fn member, acc ->
      kind = member |> xpath(~x"./@kind"s)
      categorize_member(member, kind, acc)
    end)
    |> build_elements_batch(file_source)
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
  end

  # Categorize members by kind in single pass
  defp categorize_member(member, "function", acc) do
    %{acc | functions: [member | acc.functions]}
  end

  defp categorize_member(member, "enum", acc) do
    %{acc | enums: [member | acc.enums]}
  end

  defp categorize_member(member, "define", acc) do
    name = member |> xpath(~x"./name/text()"s)
    allowed = Application.get_env(:doxygen_ex, :allowed_macros, :all)

    if allowed == :all or Enum.any?(allowed, &(to_string(&1) == name)) do
      %{acc | macros: [member | acc.macros]}
    else
      acc
    end
  end

  defp categorize_member(member, "typedef", acc) do
    %{acc | typedefs: [member | acc.typedefs]}
  end

  defp categorize_member(_member, _kind, acc), do: acc

  # Build elements in batches for better performance
  defp build_elements_batch(categorized, file_source) do
    [
      build_functions_batch(categorized.functions, file_source),
      build_enums_batch(categorized.enums),
      build_macros_batch(categorized.macros, file_source),
      build_typedefs_batch(categorized.typedefs, file_source)
    ]
  end

  # Batch process functions
  defp build_functions_batch(functions, file_source) do
    Enum.map(functions, fn function ->
      data = extract_function_data_fast(function, file_source)
      build_function_fast(data)
    end)
  end

  # Batch process enums
  defp build_enums_batch(enums) do
    Enum.map(enums, fn enum ->
      data = extract_enum_data_fast(enum)
      build_enum_fast(data)
    end)
  end

  # Batch process macros
  defp build_macros_batch(macros, file_source) do
    Enum.map(macros, fn macro ->
      data = extract_macro_data_fast(macro, file_source)
      build_macro_fast(data)
    end)
  end

  # Batch process typedefs
  defp build_typedefs_batch(typedefs, file_source) do
    Enum.map(typedefs, fn typedef ->
      data = extract_typedef_data_fast(typedef, file_source)
      build_typedef_fast(data)
    end)
  end

  # Fast function data extraction with minimal XPath calls
  defp extract_function_data_fast(element, file_source) do
    # Extract parameters in one go
    params =
      element
      |> xpath(~x"./param"l)
      |> Enum.map(fn param ->
        %{
          name: param |> xpath(~x"./declname/text()"s),
          type: extract_type_text_fast(param),
          linked_type: extract_linked_type_text_fast(param),
          array: param |> xpath(~x"./array"o) |> extract_raw_xml_text()
        }
      end)

    %{
      name: element |> xpath(~x"./name/text()"s),
      type: extract_type_text_fast(element),
      argsstring: element |> xpath(~x"./argsstring/text()"s),
      brief: element |> xpath(~x"./briefdescription"o),
      detailed: element |> xpath(~x"./detaileddescription"o),
      returns: element |> xpath(~x"./detaileddescription//simplesect[@kind='return']"o),
      notes: element |> xpath(~x"./detaileddescription//simplesect[@kind='note']"l),
      pre: element |> xpath(~x"./detaileddescription//simplesect[@kind='pre']"l),
      post: element |> xpath(~x"./detaileddescription//simplesect[@kind='post']"l),
      params: params,
      location: element |> xpath(~x"./location"o),
      source_code: element |> xpath(~x"./programlisting"o),
      file_source_code: file_source
    }
  end

  # Fast enum data extraction
  defp extract_enum_data_fast(element) do
    enumvalues =
      element
      |> xpath(~x"./enumvalue"l)
      |> Enum.map(fn enumvalue ->
        %{
          name: enumvalue |> xpath(~x"./name/text()"s),
          initializer: enumvalue |> xpath(~x"./initializer"o) |> extract_raw_xml_text(),
          brief: enumvalue |> xpath(~x"./briefdescription/para"o),
          detailed: enumvalue |> xpath(~x"./detaileddescription/para"o)
        }
      end)

    %{
      name: element |> xpath(~x"./name/text()"s),
      brief: element |> xpath(~x"./briefdescription"o),
      detailed: element |> xpath(~x"./detaileddescription"o),
      location: element |> xpath(~x"./location"o),
      enumvalues: enumvalues
    }
  end

  # Fast macro data extraction
  defp extract_macro_data_fast(element, file_source) do
    params =
      element
      |> xpath(~x"./param/defname/text()"ls)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    %{
      name: element |> xpath(~x"./name/text()"s),
      brief: element |> xpath(~x"./briefdescription"o),
      detailed: element |> xpath(~x"./detaileddescription"o),
      location: element |> xpath(~x"./location"o),
      params: params,
      initializer: element |> xpath(~x"./initializer"o) |> extract_raw_xml_text(),
      file_source_code: file_source
    }
  end

  # Fast typedef data extraction
  defp extract_typedef_data_fast(element, file_source) do
    %{
      name: element |> xpath(~x"./name/text()"s),
      type: extract_type_text_fast(element),
      brief: element |> xpath(~x"./briefdescription"o),
      detailed: element |> xpath(~x"./detaileddescription"o),
      location: element |> xpath(~x"./location"o),
      source_code: element |> xpath(~x"./programlisting"o),
      file_source_code: file_source
    }
  end

  defp extract_type_text_fast(parent_element) do
    case parent_element |> xpath(~x"./type"o) do
      nil ->
        []

      type_el ->
        case type_el |> Parser.extract_plain_text_content() |> String.trim() do
          "" -> []
          text -> [text]
        end
    end
  end

  defp extract_linked_type_text_fast(parent_element) do
    case parent_element |> xpath(~x"./type"o) do
      nil -> ""
      type_el -> type_el |> Parser.extract_text_content() |> String.trim()
    end
  end

  defp extract_raw_xml_text(nil), do: ""

  defp extract_raw_xml_text(element) do
    element
    |> extract_raw_xml_iodata()
    |> IO.iodata_to_binary()
    |> String.trim()
  end

  defp extract_raw_xml_iodata({:xmlText, _, _, _, text, _}), do: List.to_string(text)
  defp extract_raw_xml_iodata({:xmlElement, :sp, _, _, _, _, _, _, _, _, _, _}), do: " "

  defp extract_raw_xml_iodata({:xmlElement, _, _, _, _, _, _, _, children, _, _, _}) do
    Enum.map(children, &extract_raw_xml_iodata/1)
  end

  defp extract_raw_xml_iodata(_), do: ""

  # Optimized struct extraction
  def extract_structs(xml_content) do
    xml_content
    |> xpath(@struct_xpath)
    |> Enum.map(&extract_struct_data_fast/1)
    |> Enum.map(&build_struct_fast/1)
    |> Enum.reject(&is_nil/1)
  end

  # Fast struct data extraction
  defp extract_struct_data_fast(struct_element) do
    name = struct_element |> xpath(~x"./compoundname/text()"s)

    # Extract members in batch
    members =
      struct_element
      |> xpath(~x".//memberdef[@kind='variable' and @prot='public']"l)
      |> Enum.map(fn member ->
        %{
          name: member |> xpath(~x"./name/text()"s),
          type_element: member |> xpath(~x"./type"o),
          brief: member |> xpath(~x"./briefdescription/para"o),
          detailed: member |> xpath(~x"./detaileddescription/para"o)
        }
      end)
      |> Enum.with_index(1)
      |> Enum.map(fn {member, index} ->
        %{
          name: normalize_struct_member_name(member.name, index),
          type:
            member.type_element
            |> Parser.extract_text_content()
            |> sanitize_synthetic_identifiers(),
          plain_type:
            member.type_element
            |> Parser.extract_plain_text_content()
            |> sanitize_synthetic_identifiers(),
          brief: member.brief,
          detailed: member.detailed
        }
      end)

    %{
      name: name,
      brief: struct_element |> xpath(~x"./briefdescription/para"o),
      detailed: struct_element |> xpath(~x"./detaileddescription"o),
      location: struct_element |> xpath(~x"./location"o),
      members: members
    }
  end

  # Fast builders using existing logic but with optimized data
  defp build_function_fast(data) do
    return_type = Enum.join(data.type, " ")
    signature = sanitize_synthetic_identifiers("#{return_type} #{data.name}#{data.argsstring}")

    brief = Parser.extract_text_content(data.brief)
    detailed = Parser.extract_text_content(data.detailed)
    returns = if data.returns, do: Parser.extract_text_content(data.returns), else: ""

    param_descriptions = extract_param_descriptions_fast(data.detailed)
    merged_params = merge_param_descriptions_fast(data.params, param_descriptions)
    simple_sections = extract_simple_sections_fast(data)

    source_code =
      extract_source_code_fast(data.source_code) ||
        extract_function_source_code_from_file_fast(
          data.file_source_code,
          data.name,
          data.location
        )

    doc_content =
      DocBuilder.build_doc_content(
        brief,
        detailed,
        merged_params,
        returns,
        source_code,
        simple_sections
      )
      |> sanitize_synthetic_identifiers()

    %{
      name: String.to_atom(data.name),
      type: :function,
      signature: signature,
      doc: doc_content,
      source: build_source_info_fast(data.location)
    }
  end

  defp build_enum_fast(data) do
    enum_name = normalize_enum_name(data.name, data.location)
    brief = Parser.extract_text_content(data.brief)
    detailed = Parser.extract_text_content(data.detailed)

    enum_values =
      Enum.map(data.enumvalues, fn value ->
        value_brief = value.brief |> Parser.extract_text_content() |> String.trim()
        clean_init = value.initializer |> String.trim() |> then(&Regex.replace(~r/^=\s*/, &1, ""))

        init_part =
          if clean_init != "" do
            " = #{String.replace(clean_init, "`", "\\`")}"
          else
            ""
          end

        brief_part = if value_brief != "", do: " - #{value_brief}", else: ""
        "- `#{String.replace(value.name, "`", "\\`")}#{init_part}`#{brief_part}"
      end)

    values_section =
      if length(enum_values) > 0 do
        "\n\n## Values\n\n" <> Enum.join(enum_values, "\n")
      else
        ""
      end

    doc_content =
      (DocBuilder.build_brief_and_detailed(brief, detailed) <> values_section)
      |> sanitize_synthetic_identifiers()

    %{
      name: String.to_atom(enum_name),
      type: :enum,
      signature: "#{enum_name}()",
      doc: doc_content,
      source: build_source_info_fast(data.location)
    }
  end

  defp normalize_enum_name(name, location) when is_binary(name) do
    trimmed_name = String.trim(name)

    if trimmed_name == "" or String.starts_with?(trimmed_name, "@") do
      file_part =
        location
        |> xpath(~x"./@file"s)
        |> Path.basename()
        |> Path.rootname()
        |> String.replace(~r/[^a-zA-Z0-9_]/, "_")

      line_part = location |> xpath(~x"./@line"s)

      suffix =
        [file_part, line_part]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join("_")

      if suffix == "", do: "anonymous_enum", else: "anonymous_enum_#{suffix}"
    else
      trimmed_name
    end
  end

  defp normalize_enum_name(_name, _location), do: "anonymous_enum"

  defp build_macro_fast(data) do
    brief = Parser.extract_text_content(data.brief)
    detailed = Parser.extract_text_content(data.detailed)
    params = Map.get(data, :params, [])
    param_part = if params != [], do: "(#{Enum.join(params, ", ")})", else: ""

    signature =
      cond do
        params != [] ->
          "#define #{data.name}#{param_part}"

        data.initializer != "" and not String.contains?(data.initializer, "\n") and
            String.length(data.initializer) <= 80 ->
          "#define #{data.name} #{data.initializer}"

        true ->
          "#define #{data.name}"
      end

    source_code =
      cond do
        data.initializer != "" and
            (params != [] or String.contains?(data.initializer, "\n") or
               String.length(data.initializer) > 80) ->
          "#define #{data.name}#{param_part} #{data.initializer}"

        (brief == "" or is_nil(brief)) and (detailed == "" or is_nil(detailed)) ->
          extract_macro_source_code_from_file_fast(
            data.file_source_code,
            data.name,
            data.location
          )

        true ->
          nil
      end

    doc_content =
      DocBuilder.build_doc_content(brief, detailed, [], "", source_code)
      |> sanitize_synthetic_identifiers()

    %{
      name: String.to_atom(data.name),
      type: :macro,
      signature: sanitize_synthetic_identifiers(signature),
      doc: doc_content,
      source: build_source_info_fast(data.location)
    }
  end

  defp build_typedef_fast(data) do
    type_str = Enum.join(data.type, " ")
    signature = sanitize_synthetic_identifiers("#{data.name} :: #{type_str}")

    brief = Parser.extract_text_content(data.brief)
    detailed = Parser.extract_text_content(data.detailed)

    source_code = extract_source_code_fast(data.source_code)

    doc_content =
      DocBuilder.build_doc_content(brief, detailed, [], "", source_code)
      |> sanitize_synthetic_identifiers()

    %{
      name: String.to_atom(data.name),
      type: :type,
      signature: signature,
      doc: doc_content,
      source: build_source_info_fast(data.location)
    }
  end

  defp build_struct_fast(data) do
    if data.name == "", do: nil, else: build_struct_impl_fast(data)
  end

  defp build_struct_impl_fast(data) do
    brief = Parser.extract_text_content(data.brief)
    detailed = Parser.extract_text_content(data.detailed)

    doc_content =
      build_struct_doc_content_fast(brief, detailed, data.members, data.name)
      |> sanitize_synthetic_identifiers()

    type_definition =
      build_struct_type_definition_fast(data.name, data.members)
      |> sanitize_synthetic_identifiers()

    %{
      name: String.to_atom(data.name),
      type: :type,
      signature: type_definition,
      doc: doc_content,
      source: build_source_info_fast(data.location)
    }
  end

  # Helper functions for parameter processing
  defp extract_param_descriptions_fast(detailed) do
    if detailed do
      # Simple parameter extraction - can be optimized further
      detailed
      |> xpath(~x".//parameterlist[@kind='param']/parameteritem"l)
      |> Enum.reduce(%{}, fn param_item, acc ->
        name = param_item |> xpath(~x"./parameternamelist/parametername/text()"s)
        desc = param_item |> xpath(~x"./parameterdescription"o)

        if name != "" do
          Map.put(acc, name, Parser.extract_text_content(desc))
        else
          acc
        end
      end)
    else
      %{}
    end
  end

  defp merge_param_descriptions_fast(params, descriptions) do
    Enum.map(params, fn param ->
      desc = Map.get(descriptions, param.name, "")
      Map.put(param, :description, desc)
    end)
  end

  defp extract_simple_sections_fast(data) do
    %{
      notes: extract_simplesect_entries_fast(Map.get(data, :notes, [])),
      pre: extract_simplesect_entries_fast(Map.get(data, :pre, [])),
      post: extract_simplesect_entries_fast(Map.get(data, :post, []))
    }
  end

  defp extract_simplesect_entries_fast(elements) when is_list(elements) do
    elements
    |> Enum.map(&Parser.extract_text_content/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp extract_simplesect_entries_fast(_), do: []

  defp extract_source_code_fast(nil), do: nil

  defp extract_source_code_fast(source) do
    if source do
      source
      |> xpath(~x".//codeline"l)
      |> Enum.map(&extract_codeline_content_fast/1)
      |> Enum.join("\n")
    else
      nil
    end
  end

  defp extract_function_source_code_from_file_fast(file_source, _name, location) do
    if location do
      file = xpath(location, ~x"./@file"s)
      bodyfile = xpath(location, ~x"./@bodyfile"s)

      with true <- bodyfile == "" or bodyfile == file,
           {start_line, ""} <- Integer.parse(xpath(location, ~x"./@bodystart"s)),
           {end_line, ""} <- Integer.parse(xpath(location, ~x"./@bodyend"s)),
           true <- start_line > 0 and end_line >= start_line do
        source =
          start_line..end_line
          |> Enum.flat_map(fn line ->
            case Map.fetch(file_source, line) do
              {:ok, text} -> [text]
              :error -> []
            end
          end)
          |> Enum.join("\n")

        if String.trim(source) != "", do: source
      else
        _ -> nil
      end
    end
  end

  defp extract_macro_source_code_from_file_fast(file_source, macro_name, location) do
    if location do
      with {line, ""} <- Integer.parse(xpath(location, ~x"./@line"s)),
           source when is_binary(source) <- Map.get(file_source, line),
           true <- String.contains?(source, "#define #{macro_name}") do
        source
      else
        _ -> nil
      end
    end
  end

  defp index_source_lines(nil), do: %{}

  defp index_source_lines(listing) do
    listing
    |> xpath(~x"./codeline"l)
    |> Enum.reduce(%{}, fn codeline, lines ->
      case Integer.parse(xpath(codeline, ~x"./@lineno"s)) do
        {line, ""} -> Map.put(lines, line, extract_codeline_content_fast(codeline))
        _ -> lines
      end
    end)
  end

  defp parse_xml(xml) when is_binary(xml), do: SweetXml.parse(xml)
  defp parse_xml(xml), do: xml

  defp extract_codeline_content_fast(codeline) do
    highlights = codeline |> xpath(~x".//highlight"l)

    highlights
    |> Enum.map(&extract_highlight_with_spaces_fast/1)
    |> Enum.join("")
  end

  defp extract_highlight_with_spaces_fast(highlight) do
    case highlight do
      {:xmlElement, _, _, _, _, _, _, _, children, _, _, _} ->
        children
        |> Enum.map(&extract_node_content_fast/1)
        |> Enum.join("")

      _ ->
        ""
    end
  end

  defp extract_node_content_fast({:xmlText, _, _, _, text, _}), do: to_string(text)
  defp extract_node_content_fast({:xmlElement, :sp, _, _, _, _, _, _, _, _, _, _}), do: " "

  defp extract_node_content_fast({:xmlElement, _, _, _, _, _, _, _, children, _, _, _}) do
    children |> Enum.map(&extract_node_content_fast/1) |> Enum.join("")
  end

  defp extract_node_content_fast(_), do: ""

  defp build_source_info_fast(location) do
    if location do
      %{
        file: location |> xpath(~x"./@file"s),
        line: location |> xpath(~x"./@line"i)
      }
    else
      %{file: "", line: 0}
    end
  end

  defp build_struct_doc_content_fast(brief, detailed, members, _struct_name) do
    brief_section = if brief && brief != "", do: brief, else: ""
    detailed_section = if detailed && detailed != "", do: "\n\n" <> detailed, else: ""
    members_section = build_struct_members_section_fast(members)

    brief_section <> detailed_section <> members_section
  end

  defp build_struct_type_definition_fast(struct_name, members) do
    if length(members) > 0 do
      member_types =
        Enum.map(members, fn member ->
          "#{member.name}: #{member.plain_type}"
        end)

      "%#{struct_name}{" <> Enum.join(member_types, ", ") <> "}"
    else
      "%#{struct_name}{}"
    end
  end

  defp build_struct_members_section_fast(members) do
    if length(members) > 0 do
      member_docs =
        Enum.map(members, fn member ->
          member_name = String.replace(member.name, "`", "\\`")

          type_str =
            if String.contains?(member.type, "](") do
              "(#{member.type})"
            else
              "(`#{String.replace(member.plain_type, "`", "\\`")}`)"
            end

          brief_text =
            if member.brief do
              case Parser.extract_text_content(member.brief) |> String.trim() do
                "" -> ""
                text -> " - " <> text
              end
            else
              ""
            end

          "- `#{member_name}` #{type_str}#{brief_text}"
        end)

      "\n\n## Members\n\n" <> Enum.join(member_docs, "\n")
    else
      ""
    end
  end

  defp sanitize_synthetic_identifiers(text) when is_binary(text) do
    Regex.replace(~r/@\d{8,}/, text, "anonymous_symbol")
  end

  defp sanitize_synthetic_identifiers(text), do: text

  defp normalize_struct_member_name(name, index) when is_binary(name) do
    trimmed_name = String.trim(name)

    if trimmed_name == "" or String.starts_with?(trimmed_name, "@") do
      "anonymous_field_#{index}"
    else
      trimmed_name
    end
  end

  defp normalize_struct_member_name(_name, index), do: "anonymous_field_#{index}"
end
