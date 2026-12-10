defmodule DoxygenEx.Parser do
  @moduledoc """
  XML parsing foundation and text processing utilities for DoxygenEx.

  This module handles the core XML parsing functionality and provides utilities
  for extracting text content from XML elements.
  """

  require Logger
  import SweetXml
  alias DoxygenEx

  alias DoxygenEx.{
    ParseFunctions,
    ParseStructs,
    Config,
    XmlProcessor,
    OptimizedTextExtractor,
    DocBuilder
  }

  @doc """
  Safely parses XML content, returning `{:ok, doc}` or `{:error, reason}` even when
  the underlying XML scanner raises or exits.
  """
  def safe_parse_xml(xml) when is_binary(xml) do
    try do
      {:ok, SweetXml.parse(xml)}
    rescue
      e -> {:error, e}
    catch
      :exit, reason -> {:error, {:exit, reason}}
    end
  end

  def safe_parse_xml(xml), do: {:ok, xml}

  @doc """
  Parses XML content or raises `DoxygenEx.ParseError` with file path context.
  """
  def parse_xml!(xml, path \\ nil) do
    case safe_parse_xml(xml) do
      {:ok, parsed} ->
        parsed

      {:error, reason} ->
        raise DoxygenEx.ParseError,
          path: path,
          reason: reason,
          message: format_parse_error_message(path, reason)
    end
  end

  defp format_parse_error_message(path, reason) when is_binary(path) and path != "" do
    "Failed to parse XML #{path}: #{format_parse_error_reason(reason)}"
  end

  defp format_parse_error_message(_path, reason) do
    "Failed to parse XML: #{format_parse_error_reason(reason)}"
  end

  defp format_parse_error_reason({:exit, {:fatal, {detail, _, {:line, line}, {:col, col}}}}) do
    "#{inspect(detail)} at line #{line}, column #{col}"
  end

  defp format_parse_error_reason(%{__exception__: true} = err), do: Exception.message(err)
  defp format_parse_error_reason(reason), do: inspect(reason)

  # Parse all XML files in directory
  def parse_xml_directory(xml_dir) do
    start_time = System.monotonic_time(:millisecond)

    file_scan_start = System.monotonic_time(:millisecond)

    xml_files =
      xml_dir
      |> File.ls!()
      |> Enum.filter(&String.ends_with?(&1, ".xml"))
      |> Enum.filter(&is_source_file?/1)
      |> Enum.map(&Path.join(xml_dir, &1))

    file_scan_time = System.monotonic_time(:millisecond) - file_scan_start
    Logger.info("File scanning took #{file_scan_time}ms, found #{length(xml_files)} XML files")

    # Separate struct files from function files
    {struct_files, function_files} =
      Enum.split_with(xml_files, fn path -> Config.is_struct_file?(Path.basename(path)) end)

    Logger.info(
      "Found #{length(function_files)} function files and #{length(struct_files)} struct files"
    )

    # Build a process-scoped reference index (and disambiguated module map) before
    # extracting descriptions so <ref> elements resolve without mutating global state.
    ref_index = build_ref_index(xml_dir)

    Process.put(:doxygen_ex_ref_context, %{
      xml_dir: xml_dir,
      ref_index: ref_index,
      app_xml_dir: Application.get_env(:doxygen_ex, :xml_dir)
    })

    # Parse function files and group by module
    func_parse_start = System.monotonic_time(:millisecond)

    function_modules =
      function_files
      |> Enum.flat_map(&parse_xml_file(&1, ref_index.file_to_module))
      |> DoxygenEx.group_by_module()

    func_parse_time = System.monotonic_time(:millisecond) - func_parse_start
    Logger.info("Function file parsing took #{func_parse_time}ms")

    # Parse struct files and group them by their source module
    struct_parse_start = System.monotonic_time(:millisecond)

    struct_modules =
      struct_files
      |> Enum.flat_map(&parse_struct_file_with_source(&1, ref_index.path_to_module))
      |> DoxygenEx.group_by_module()

    struct_parse_time = System.monotonic_time(:millisecond) - struct_parse_start
    Logger.info("Struct file parsing took #{struct_parse_time}ms")

    # Merge function and struct modules
    merge_start = System.monotonic_time(:millisecond)
    result = merge_modules(function_modules, struct_modules)
    merge_time = System.monotonic_time(:millisecond) - merge_start
    Logger.info("Module merging took #{merge_time}ms")

    total_parse_time = System.monotonic_time(:millisecond) - start_time
    Logger.info("Total XML directory parsing took #{total_parse_time}ms")

    result
  end

  # Parse struct file and extract source information for proper grouping
  defp parse_struct_file_with_source(xml_path, path_to_module) do
    case ParseStructs.parse_struct_file(xml_path) do
      nil ->
        []

      struct_data ->
        source_module = extract_source_module_from_struct(struct_data, xml_path, path_to_module)
        [{source_module, [struct_data]}]
    end
  end

  # Extract source module name from struct data or XML path
  defp extract_source_module_from_struct(struct_data, xml_path, path_to_module) do
    case struct_data.source do
      %{file: file} when is_binary(file) and file != "" ->
        Map.get(path_to_module, file) || DoxygenEx.generate_module_name(file)

      _ ->
        # Fallback to extracting from XML filename
        xml_path
        |> Path.basename()
        |> String.replace(~r/^struct_?/, "")
        |> String.replace(~r/\.xml$/, "")
        |> DoxygenEx.generate_module_name()
    end
  end

  # Merge function and struct modules, combining and deduplicating items per module
  defp merge_modules(function_modules, struct_modules) do
    all_modules = function_modules ++ struct_modules

    all_modules
    |> Enum.group_by(fn {module_name, _items} -> module_name end)
    |> Enum.map(fn {module_name, module_groups} ->
      all_items =
        module_groups
        |> Enum.flat_map(fn {_name, items} -> items end)
        |> DoxygenEx.deduplicate_functions()
        |> drop_redundant_enum_typedefs()
        |> Enum.sort_by(fn item ->
          # Sort by type first (functions, then types, then enums, then macros)
          case item.type do
            :function -> {0, item.name}
            :type -> {1, item.name}
            :enum -> {2, item.name}
            :macro -> {3, item.name}
            _ -> {4, item.name}
          end
        end)

      {module_name, all_items}
    end)
    |> Enum.reject(fn {_module_name, items} -> items == [] end)
    # Sort modules alphabetically by name for consistent sidebar ordering
    |> Enum.sort_by(fn {module_name, _items} -> String.downcase(module_name) end)
  end

  defp drop_redundant_enum_typedefs(items) do
    enum_names =
      items
      |> Enum.filter(&(&1.type == :enum))
      |> MapSet.new(& &1.name)

    Enum.reject(items, fn item ->
      item.type == :type and
        MapSet.member?(enum_names, item.name) and
        Regex.match?(~r/::\s*enum\b/, to_string(Map.get(item, :signature, "")))
    end)
  end

  def parse_xml_file(xml_path, file_to_module \\ %{}) do
    case File.read(xml_path) do
      {:ok, xml_content} ->
        parse_start = System.monotonic_time(:millisecond)
        result = parse_xml_content(xml_content, xml_path, file_to_module)
        parse_time = System.monotonic_time(:millisecond) - parse_start

        Logger.info("File #{Path.basename(xml_path)}: parse=#{parse_time}ms")

        result

      {:error, reason} ->
        raise DoxygenEx.ParseError,
          path: xml_path,
          reason: reason,
          message: "Failed to read XML #{xml_path}: #{inspect(reason)}"
    end
  end

  # Parse XML content and extract functions or structs
  def parse_xml_content(xml_content, xml_path, file_to_module \\ %{}) do
    parsed_xml = parse_xml!(xml_content, xml_path)

    try do
      file_name = parsed_xml |> xpath(~x"//compounddef/compoundname/text()"s)
      compound_kind = parsed_xml |> xpath(~x"//compounddef/@kind"s)
      loc_file = parsed_xml |> xpath(~x"//compounddef/location/@file"s)

      if file_name == "" do
        []
      else
        items = parse_xml_content_by_kind(parsed_xml, compound_kind)

        module_name =
          Map.get(file_to_module, xml_path) ||
            Map.get(file_to_module, loc_file) ||
            DoxygenEx.generate_module_name(file_name)

        [{module_name, items}]
      end
    rescue
      e in DoxygenEx.ParseError ->
        reraise e, __STACKTRACE__

      e ->
        raise DoxygenEx.ParseError,
          path: xml_path,
          reason: e,
          message: format_parse_error_message(xml_path, e)
    catch
      :exit, reason ->
        raise DoxygenEx.ParseError,
          path: xml_path,
          reason: {:exit, reason},
          message: format_parse_error_message(xml_path, {:exit, reason})
    end
  end

  # Parse XML content and extract functions, enums, macros, and typedefs
  def parse_xml_content_by_kind(xml_content, compound_kind) do
    # Check if optimized parsing is enabled (default: true)
    use_optimized = Application.get_env(:doxygen_ex, :use_optimized_parsing, true)

    if use_optimized do
      parse_xml_content_optimized(xml_content, compound_kind)
    else
      parse_xml_content_original(xml_content, compound_kind)
    end
  end

  # Optimized parsing implementation
  defp parse_xml_content_optimized(xml_content, compound_kind) do
    case compound_kind do
      "struct" ->
        XmlProcessor.extract_structs(xml_content)

      _ ->
        # Use optimized single-pass extraction instead of multiple filter operations
        XmlProcessor.extract_all_elements(xml_content)
    end
  end

  # Original parsing implementation for comparison
  defp parse_xml_content_original(xml_content, compound_kind) do
    case compound_kind do
      "struct" ->
        XmlProcessor.extract_structs(xml_content)

      _ ->
        # Original approach: Extract different types of elements separately
        functions = ParseFunctions.extract_functions(xml_content)
        enums = ParseFunctions.extract_enums(xml_content)
        macros = ParseFunctions.extract_macros(xml_content)
        typedefs = ParseFunctions.extract_typedefs(xml_content)
        # Combine all elements
        functions ++ enums ++ macros ++ typedefs
    end
  end

  # Filter for relevant source files
  def is_source_file?(filename) do
    Config.is_source_file?(filename)
  end

  # Helper function to extract text content from XML elements, handling ref elements
  def extract_text_content(nil), do: ""
  def extract_text_content([]), do: ""
  def extract_text_content([element | _]), do: OptimizedTextExtractor.extract_text_fast(element)

  def extract_text_content(
        {:xmlElement, :detaileddescription, _, _, _, _, _, _, children, _, _, _}
      ) do
    OptimizedTextExtractor.extract_main_description_fast(
      {:xmlElement, :detaileddescription, nil, nil, nil, nil, nil, nil, children, nil, nil, nil}
    )
  end

  def extract_text_content({:xmlElement, _, _, _, _, _, _, _, _, _, _, _} = element) do
    OptimizedTextExtractor.extract_text_fast(element)
  end

  def extract_text_content(text) when is_binary(text) do
    text
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
    |> String.replace("`", "\\`")
  end

  def extract_text_content(_), do: ""

  # Helper function to extract plain text content from XML elements, without markdown links
  def extract_plain_text_content(nil), do: ""
  def extract_plain_text_content([]), do: ""

  def extract_plain_text_content([element | _]) do
    OptimizedTextExtractor.extract_plain_text_fast(element)
  end

  def extract_plain_text_content({:xmlElement, _, _, _, _, _, _, _, _, _, _, _} = element) do
    OptimizedTextExtractor.extract_plain_text_fast(element)
  end

  def extract_plain_text_content(text) when is_binary(text) do
    text
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
    |> String.replace("`", "\\`")
  end

  def extract_plain_text_content(_), do: ""

  # Extract only the main description text, stopping at parameterlist or simplesect
  def extract_main_description_content(nil), do: ""
  def extract_main_description_content([]), do: ""

  def extract_main_description_content([element | _]) do
    OptimizedTextExtractor.extract_main_description_fast(element)
  end

  def extract_main_description_content(
        {:xmlElement, :detaileddescription, _, _, _, _, _, _, children, _, _, _}
      ) do
    OptimizedTextExtractor.extract_main_description_fast(
      {:xmlElement, :detaileddescription, nil, nil, nil, nil, nil, nil, children, nil, nil, nil}
    )
  end

  def extract_main_description_content(text) when is_binary(text), do: String.trim(text)
  def extract_main_description_content(_), do: ""

  # Recursively extract text from XML elements preserving order
  def extract_text_recursive({:xmlText, _, _, _, text, _}) do
    text_content = List.to_string(text)
    # Fix unclosed backticks by ensuring they are properly paired
    fix_unclosed_backticks(text_content)
  end

  # Handle ref elements and convert them to ExDoc links when resolvable
  def extract_text_recursive({:xmlElement, :ref, _, _, _, _, _, attributes, children, _, _, _}) do
    refid = get_attribute_value(attributes, :refid)

    text_content =
      children
      |> Enum.map(&extract_text_recursive/1)
      |> Enum.join("")

    case get_type_link_target(text_content, refid) do
      nil -> text_content
      link_target -> "[#{text_content}](#{link_target})"
    end
  end

  def extract_text_recursive({:xmlElement, _, _, _, _, _, _, _, children, _, _, _}) do
    children
    |> Enum.map(&extract_text_recursive/1)
    |> Enum.join("")
  end

  def extract_text_recursive(_), do: ""

  # Recursively extract plain text from XML elements without markdown links
  def extract_plain_text_recursive({:xmlText, _, _, _, text, _}) do
    text_content = List.to_string(text)
    # Fix unclosed backticks by ensuring they are properly paired
    fix_unclosed_backticks(text_content)
  end

  # Handle ref elements and extract only the text content (no markdown links)
  def extract_plain_text_recursive(
        {:xmlElement, :ref, _, _, _, _, _, _attributes, children, _, _, _}
      ) do
    # Get only the text content of the ref element
    children
    |> Enum.map(&extract_plain_text_recursive/1)
    |> Enum.join("")
  end

  def extract_plain_text_recursive({:xmlElement, _, _, _, _, _, _, _, children, _, _, _}) do
    children
    |> Enum.map(&extract_plain_text_recursive/1)
    |> Enum.join("")
  end

  def extract_plain_text_recursive(_), do: ""

  # Recursively extract text but stop at parameterlist or simplesect elements
  def extract_main_description_recursive({:xmlText, _, _, _, text, _}) do
    text_content = List.to_string(text)
    # Fix unclosed backticks by ensuring they are properly paired
    fix_unclosed_backticks(text_content)
  end

  # Stop extraction at parameterlist or simplesect elements
  def extract_main_description_recursive(
        {:xmlElement, :parameterlist, _, _, _, _, _, _, _, _, _, _}
      ) do
    ""
  end

  def extract_main_description_recursive({:xmlElement, :simplesect, _, _, _, _, _, _, _, _, _, _}) do
    ""
  end

  # Handle ref elements and convert them to ExDoc links when resolvable
  def extract_main_description_recursive(
        {:xmlElement, :ref, _, _, _, _, _, attributes, children, _, _, _}
      ) do
    refid = get_attribute_value(attributes, :refid)

    text_content =
      children
      |> Enum.map(&extract_main_description_recursive/1)
      |> Enum.join("")

    case get_type_link_target(text_content, refid) do
      nil -> text_content
      link_target -> "[#{text_content}](#{link_target})"
    end
  end

  def extract_main_description_recursive({:xmlElement, _, _, _, _, _, _, _, children, _, _, _}) do
    children
    |> Enum.map(&extract_main_description_recursive/1)
    |> Enum.join("")
  end

  def extract_main_description_recursive(_), do: ""

  # Extract text content that comes before parameterlist or simplesect elements
  def extract_text_before_nested_elements(children) do
    children
    |> Enum.reduce_while("", fn child, acc ->
      case child do
        # Stop when we encounter these elements
        {:xmlElement, :parameterlist, _, _, _, _, _, _, _, _, _, _} ->
          {:halt, acc}

        {:xmlElement, :simplesect, _, _, _, _, _, _, _, _, _, _} ->
          {:halt, acc}

        # Extract text content
        {:xmlText, _, _, _, text, _} ->
          text_content = List.to_string(text)
          fixed_text = fix_unclosed_backticks(text_content)
          {:cont, acc <> fixed_text}

        # Handle ref elements
        {:xmlElement, :ref, _, _, _, _, _, _attributes, ref_children, _, _, _} ->
          ref_text =
            ref_children
            |> Enum.map(fn
              {:xmlText, _, _, _, text, _} -> List.to_string(text)
              _ -> ""
            end)
            |> Enum.join("")
            |> String.replace("`", "\\`")

          {:cont, acc <> "`#{ref_text}`"}

        # Skip other elements that might contain nested content
        _ ->
          {:cont, acc}
      end
    end)
  end

  # Helper function to fix unclosed backticks in text content
  defp fix_unclosed_backticks(text) do
    # Count backticks in the text
    backtick_count = String.graphemes(text) |> Enum.count(&(&1 == "`"))

    # If odd number of backticks, escape all backticks to prevent unclosed issues
    if rem(backtick_count, 2) == 1 do
      DocBuilder.escape_backticks(text)
    else
      text
    end
  end

  # Helper function to extract attribute values
  def get_attribute_value(attributes, name) do
    case Enum.find(attributes, fn {:xmlAttribute, attr_name, _, _, _, _, _, _, _value, _} ->
           attr_name == name
         end) do
      {:xmlAttribute, _, _, _, _, _, _, _, value, _} -> List.to_string(value)
      _ -> nil
    end
  end

  # Generate the link target for a symbol/type reference, or nil if unknown
  def get_type_link_target(text_content, refid) do
    ref_index = get_current_ref_index()

    cond do
      is_binary(refid) and refid != "" and Map.has_key?(ref_index.by_refid, refid) ->
        Map.fetch!(ref_index.by_refid, refid)

      Map.has_key?(ref_index.type_mapping, text_content) ->
        "#{Map.fetch!(ref_index.type_mapping, text_content)}.html##{text_content}"

      Map.has_key?(ref_index.by_name, text_content) ->
        Map.fetch!(ref_index.by_name, text_content)

      true ->
        nil
    end
  end

  # Returns the type mapping for the current conversion context
  def get_cached_type_mapping do
    get_current_ref_index().type_mapping
  end

  defp get_current_ref_index do
    env_xml_dir = Application.get_env(:doxygen_ex, :xml_dir)

    case Process.get(:doxygen_ex_ref_context) do
      %{ref_index: ref_index, app_xml_dir: ^env_xml_dir} ->
        ref_index

      _ ->
        build_ref_index(env_xml_dir || "doc/xml")
    end
  end

  defp empty_ref_index do
    %{
      by_refid: %{},
      by_name: %{},
      type_mapping: %{},
      file_to_module: %{},
      path_to_module: %{}
    }
  end

  defp build_ref_index(xml_dir) do
    if is_binary(xml_dir) and File.dir?(xml_dir) do
      xml_files =
        xml_dir
        |> File.ls!()
        |> Enum.filter(&(String.ends_with?(&1, ".xml") and Config.is_source_file?(&1)))

      {struct_files, non_struct_files} =
        Enum.split_with(xml_files, &Config.is_struct_file?/1)

      # Sort non-struct files so header declarations (.h) take priority over .c implementations
      sorted_non_struct =
        Enum.sort_by(non_struct_files, fn filename ->
          cond do
            String.ends_with?(filename, "_8h.xml") -> {0, filename}
            String.ends_with?(filename, "_8c.xml") -> {1, filename}
            true -> {2, filename}
          end
        end)

      parsed_non_struct =
        sorted_non_struct
        |> Enum.flat_map(fn filename ->
          xml_path = Path.join(xml_dir, filename)
          read_and_parse_xml(xml_path, filename)
        end)

      {file_to_module, path_to_module} = compute_module_name_maps(parsed_non_struct)

      ref_index = %{
        empty_ref_index()
        | file_to_module: file_to_module,
          path_to_module: path_to_module
      }

      after_non_struct =
        Enum.reduce(parsed_non_struct, ref_index, fn {xml_path, filename, parsed_xml}, acc ->
          module_name =
            Map.get(file_to_module, xml_path) ||
              simple_filename_to_module(Path.basename(filename, ".xml"))

          index_file_compound(parsed_xml, module_name, acc)
        end)

      struct_files
      |> Enum.sort()
      |> Enum.reduce(after_non_struct, fn filename, acc ->
        xml_path = Path.join(xml_dir, filename)

        case read_and_parse_xml(xml_path, filename) do
          [{^xml_path, ^filename, parsed_xml}] ->
            index_struct_compound(parsed_xml, filename, path_to_module, acc)

          _ ->
            acc
        end
      end)
    else
      empty_ref_index()
    end
  end

  defp read_and_parse_xml(xml_path, filename) do
    case File.read(xml_path) do
      {:ok, raw} ->
        [{xml_path, filename, parse_xml!(raw, xml_path)}]

      {:error, reason} ->
        raise DoxygenEx.ParseError,
          path: xml_path,
          reason: reason,
          message: "Failed to read XML #{xml_path}: #{inspect(reason)}"
    end
  end

  defp compute_module_name_maps(parsed_non_struct) do
    entries =
      Enum.flat_map(parsed_non_struct, fn {xml_path, filename, parsed_xml} ->
        kind = xpath(parsed_xml, ~x"//compounddef/@kind"s)
        compoundname = xpath(parsed_xml, ~x"//compounddef/compoundname/text()"s)
        loc_file = xpath(parsed_xml, ~x"//compounddef/location/@file"s)

        if kind == "file" and compoundname != "" do
          source_path = if loc_file != "", do: loc_file, else: compoundname
          base_module = DoxygenEx.generate_module_name(compoundname)
          ext = source_path |> Path.extname() |> String.downcase()

          dir_segments =
            source_path
            |> Path.dirname()
            |> Path.split()
            |> Enum.reject(&(&1 in [".", "/"]))

          [
            %{
              xml_path: xml_path,
              filename: filename,
              loc_file: loc_file,
              base_module: base_module,
              ext: ext,
              dir_segments: dir_segments
            }
          ]
        else
          []
        end
      end)

    entries
    |> Enum.group_by(&{&1.base_module, &1.ext})
    |> Enum.reduce({%{}, %{}}, fn {_key, group}, {f_map, p_map} ->
      distinct_dirs = group |> Enum.map(& &1.dir_segments) |> Enum.uniq()
      non_empty_dirs = Enum.reject(distinct_dirs, &(&1 == []))

      resolved_entries =
        if length(distinct_dirs) > 1 and non_empty_dirs != [] do
          prefix_len = smallest_unique_dir_depth(distinct_dirs)

          Enum.map(group, fn entry ->
            prefix = dir_prefix(entry.dir_segments, prefix_len)

            mod =
              if prefix == "" do
                entry.base_module
              else
                "#{prefix}_#{entry.base_module}"
              end

            {entry, mod}
          end)
        else
          Enum.map(group, &{&1, &1.base_module})
        end

      Enum.reduce(resolved_entries, {f_map, p_map}, fn {entry, mod}, {f_acc, p_acc} ->
        f_acc = Map.put(f_acc, entry.xml_path, mod)

        if entry.loc_file != "" do
          {Map.put(f_acc, entry.loc_file, mod), Map.put(p_acc, entry.loc_file, mod)}
        else
          {f_acc, p_acc}
        end
      end)
    end)
  end

  defp smallest_unique_dir_depth(distinct_dirs) do
    max_len = distinct_dirs |> Enum.map(&length/1) |> Enum.max(fn -> 1 end)

    Enum.find(1..max(max_len, 1), max_len, fn k ->
      prefixes = Enum.map(distinct_dirs, &dir_prefix(&1, k))
      length(Enum.uniq(prefixes)) == length(distinct_dirs)
    end)
  end

  defp dir_prefix([], _k), do: ""

  defp dir_prefix(segments, k) do
    segments
    |> Enum.take(-k)
    |> Enum.join("_")
    |> String.replace(~r/[^a-zA-Z0-9_]/, "_")
    |> String.trim("_")
  end

  defp index_file_compound(parsed_xml, module_name, acc) do
    if xpath(parsed_xml, ~x"//compounddef/@kind"s) != "file" do
      acc
    else
      do_index_file_compound(parsed_xml, module_name, acc)
    end
  end

  defp do_index_file_compound(parsed_xml, module_name, acc) do
    compound_id = xpath(parsed_xml, ~x"//compounddef/@id"s)

    acc =
      if compound_id != "" do
        put_in(acc.by_refid[compound_id], "#{module_name}.html")
      else
        acc
      end

    allowed_macros = Application.get_env(:doxygen_ex, :allowed_macros, :all)

    acc =
      parsed_xml
      |> xpath(~x"//memberdef[@prot='public']"l)
      |> Enum.reduce(acc, fn member, m_acc ->
        kind = xpath(member, ~x"./@kind"s)
        id = xpath(member, ~x"./@id"s)
        name = xpath(member, ~x"./name/text()"s)

        case kind do
          "function" when name != "" ->
            argsstring = xpath(member, ~x"./argsstring/text()"s)
            arity = ParseStructs.count_params(argsstring)
            target = "#{module_name}.html##{name}/#{arity}"
            put_symbol_target(m_acc, id, name, target)

          "define" when name != "" ->
            if allowed_macros == :all or Enum.any?(allowed_macros, &(to_string(&1) == name)) do
              arity = member |> xpath(~x"./param"l) |> length()
              target = "#{module_name}.html##{name}/#{arity}"
              put_symbol_target(m_acc, id, name, target)
            else
              m_acc
            end

          "typedef" when name != "" ->
            target = "#{module_name}.html##{name}"

            m_acc
            |> put_symbol_target(id, name, target)
            |> put_type_module(name, module_name)

          "enum" ->
            location = xpath(member, ~x"./location"o)
            enum_name = XmlProcessor.normalize_enum_name(name, location)
            target = "#{module_name}.html##{enum_name}"

            m_acc =
              m_acc
              |> put_symbol_target(id, if(name != "", do: enum_name, else: ""), target)
              |> then(fn s ->
                if name != "", do: put_type_module(s, enum_name, module_name), else: s
              end)

            member
            |> xpath(~x"./enumvalue"l)
            |> Enum.reduce(m_acc, fn ev, e_acc ->
              ev_id = xpath(ev, ~x"./@id"s)
              ev_name = xpath(ev, ~x"./name/text()"s)
              put_symbol_target(e_acc, ev_id, ev_name, target)
            end)

          _ ->
            m_acc
        end
      end)

    parsed_xml
    |> xpath(~x"//innerclass"l)
    |> Enum.reduce(acc, fn inner, i_acc ->
      ic_refid = xpath(inner, ~x"./@refid"s)
      ic_name = xpath(inner, ~x"./text()"s) |> normalize_xpath_text() |> String.trim()

      if ic_name != "" and (ic_refid == "" or String.starts_with?(ic_refid, "struct")) do
        target = "#{module_name}.html##{ic_name}"

        i_acc
        |> put_symbol_target(ic_refid, ic_name, target)
        |> put_type_module(ic_name, module_name)
      else
        i_acc
      end
    end)
  end

  defp index_struct_compound(parsed_xml, filename, path_to_module, acc) do
    kind = xpath(parsed_xml, ~x"//compounddef/@kind"s)

    if kind == "struct" do
      compound_id = xpath(parsed_xml, ~x"//compounddef/@id"s)
      struct_name = xpath(parsed_xml, ~x"//compounddef/compoundname/text()"s) |> String.trim()
      source_file = xpath(parsed_xml, ~x"//compounddef/location/@file"s)

      module_name =
        cond do
          source_file != "" ->
            Map.get(path_to_module, source_file) || DoxygenEx.generate_module_name(source_file)

          true ->
            simple_filename_to_module(Path.basename(filename, ".xml"))
        end

      if struct_name != "" do
        target = "#{module_name}.html##{struct_name}"

        acc =
          acc
          |> put_new_symbol_target(compound_id, struct_name, target)
          |> put_new_type_module(struct_name, module_name)

        parsed_xml
        |> xpath(~x".//memberdef[@kind='variable' and @prot='public']"l)
        |> Enum.reduce(acc, fn field, f_acc ->
          field_id = xpath(field, ~x"./@id"s)

          if field_id != "" do
            %{f_acc | by_refid: Map.put_new(f_acc.by_refid, field_id, target)}
          else
            f_acc
          end
        end)
      else
        acc
      end
    else
      acc
    end
  end

  defp put_symbol_target(acc, id, name, target) do
    acc =
      if is_binary(id) and id != "" do
        %{acc | by_refid: Map.put(acc.by_refid, id, target)}
      else
        acc
      end

    if is_binary(name) and name != "" do
      %{acc | by_name: Map.put_new(acc.by_name, name, target)}
    else
      acc
    end
  end

  defp put_new_symbol_target(acc, id, name, target) do
    acc =
      if is_binary(id) and id != "" do
        %{acc | by_refid: Map.put_new(acc.by_refid, id, target)}
      else
        acc
      end

    if is_binary(name) and name != "" do
      %{acc | by_name: Map.put_new(acc.by_name, name, target)}
    else
      acc
    end
  end

  defp put_type_module(acc, type_name, module_name) do
    %{acc | type_mapping: Map.put(acc.type_mapping, type_name, module_name)}
  end

  defp put_new_type_module(acc, type_name, module_name) do
    %{acc | type_mapping: Map.put_new(acc.type_mapping, type_name, module_name)}
  end

  # Simple filename to module conversion without recursion (for mapping building)
  defp simple_filename_to_module(filename) do
    cond do
      Config.is_struct_file?(filename <> ".xml") ->
        filename |> String.replace(~r/^struct_?/, "") |> String.replace("__", "_")

      String.ends_with?(filename, "_8h") or String.ends_with?(filename, "_8c") ->
        filename
        |> String.replace(~r/_8[ch]$/, "")
        |> String.replace("__", "_")

      true ->
        filename
    end
  end

  defp normalize_xpath_text(value) when is_binary(value), do: value
  defp normalize_xpath_text(value) when is_list(value), do: List.to_string(value)
  defp normalize_xpath_text(value), do: to_string(value)
end
