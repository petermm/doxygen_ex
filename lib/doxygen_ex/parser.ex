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

  # Parse all XML files in directory
  def parse_xml_directory(xml_dir) do
    configure_xml_dir(xml_dir)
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
      xml_files
      |> Enum.split_with(fn path -> Config.is_struct_file?(Path.basename(path)) end)

    Logger.info(
      "Found #{length(function_files)} function files and #{length(struct_files)} struct files"
    )

    # Parse function files and group by module
    func_parse_start = System.monotonic_time(:millisecond)

    function_modules =
      function_files
      |> Enum.flat_map(&parse_xml_file/1)
      |> DoxygenEx.group_by_module()

    func_parse_time = System.monotonic_time(:millisecond) - func_parse_start
    Logger.info("Function file parsing took #{func_parse_time}ms")

    # Parse struct files and group them by their source module
    struct_parse_start = System.monotonic_time(:millisecond)

    struct_modules =
      struct_files
      |> Enum.flat_map(&parse_struct_file_with_source/1)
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
  defp parse_struct_file_with_source(xml_path) do
    case ParseStructs.parse_struct_file(xml_path) do
      nil ->
        []

      struct_data ->
        # Extract the source file information from the struct
        source_module = extract_source_module_from_struct(struct_data, xml_path)
        [{source_module, [struct_data]}]
    end
  end

  # Extract source module name from struct data or XML path
  defp extract_source_module_from_struct(struct_data, xml_path) do
    # Try to get source from struct data first
    case struct_data.source do
      %{file: file} when is_binary(file) ->
        DoxygenEx.generate_module_name(file)

      _ ->
        # Fallback to extracting from XML filename
        xml_path
        |> Path.basename()
        |> String.replace(~r/^struct_?/, "")
        |> String.replace(~r/\.xml$/, "")
        |> DoxygenEx.generate_module_name()
    end
  end

  # Merge function and struct modules, combining items for the same module
  defp merge_modules(function_modules, struct_modules) do
    all_modules = function_modules ++ struct_modules

    all_modules
    |> Enum.group_by(fn {module_name, _items} -> module_name end)
    |> Enum.map(fn {module_name, module_groups} ->
      all_items =
        module_groups
        |> Enum.flat_map(fn {_name, items} -> items end)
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

  def parse_xml_file(xml_path) do
    case File.read(xml_path) do
      {:ok, xml_content} ->
        parse_start = System.monotonic_time(:millisecond)
        result = parse_xml_content(xml_content, xml_path)
        parse_time = System.monotonic_time(:millisecond) - parse_start

        Logger.info("File #{Path.basename(xml_path)}: parse=#{parse_time}ms")

        result

      {:error, reason} ->
        Logger.warning("Failed to read #{xml_path}: #{reason}")
        []
    end
  end

  # Parse XML content and extract functions or structs
  def parse_xml_content(xml_content, xml_path) do
    try do
      parsed_xml = if is_binary(xml_content), do: SweetXml.parse(xml_content), else: xml_content
      file_name = parsed_xml |> xpath(~x"//compounddef/compoundname/text()"s)
      compound_kind = parsed_xml |> xpath(~x"//compounddef/@kind"s)

      if file_name == "" do
        []
      else
        items = parse_xml_content_by_kind(parsed_xml, compound_kind)
        module_name = DoxygenEx.generate_module_name(file_name)
        [{module_name, items}]
      end
    rescue
      e ->
        Logger.warning("Failed to parse #{xml_path}: #{Exception.message(e)}")
        []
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

  # Handle ref elements and convert them to ExDoc links
  def extract_text_recursive({:xmlElement, :ref, _, _, _, _, _, attributes, children, _, _, _}) do
    # Extract the refid attribute to determine the link target
    refid = get_attribute_value(attributes, :refid)

    # Get the text content of the ref element
    text_content =
      children
      |> Enum.map(&extract_text_recursive/1)
      |> Enum.join("")

    # Generate correct link based on type mapping
    link_target = get_type_link_target(text_content, refid)
    "[#{text_content}](#{link_target})"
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

  # Handle ref elements and convert them to ExDoc links
  def extract_main_description_recursive(
        {:xmlElement, :ref, _, _, _, _, _, attributes, children, _, _, _}
      ) do
    # Extract the refid attribute to determine the link target
    refid = get_attribute_value(attributes, :refid)

    # Get the text content of the ref element
    text_content =
      children
      |> Enum.map(&extract_main_description_recursive/1)
      |> Enum.join("")

    # Generate correct link based on type mapping
    link_target = get_type_link_target(text_content, refid)
    "[#{text_content}](#{link_target})"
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

  # Generate the correct link target for a type reference
  def get_type_link_target(text_content, refid) do
    # Get cached type mapping
    type_mapping = get_cached_type_mapping()

    # Try to find the type in our mapping
    case Map.get(type_mapping, text_content) do
      nil ->
        # Fallback: try to determine from refid
        case refid do
          "struct" <> struct_name ->
            "#{module_name_from_struct(String.trim_leading(struct_name, "_"))}.html##{text_content}"

          "term__typedef_8h_" <> _ ->
            "term.html##{text_content}"

          _ ->
            "#{text_content}.html##{text_content}"
        end

      module_name ->
        "#{module_name}.html##{text_content}"
    end
  end

  # Get cached type mapping, building it once if not already cached
  def get_cached_type_mapping() do
    case :ets.lookup(:doxygenex_cache, :type_mapping) do
      [{:type_mapping, mapping}] ->
        mapping

      [] ->
        start_time = System.monotonic_time(:millisecond)
        mapping = build_type_mapping()
        build_time = System.monotonic_time(:millisecond) - start_time

        if build_time > 100 do
          Logger.info("Type mapping build took #{build_time}ms")
        end

        :ets.insert(:doxygenex_cache, {:type_mapping, mapping})
        mapping
    end
  rescue
    ArgumentError ->
      # ETS table doesn't exist, create it and try again
      :ets.new(:doxygenex_cache, [:named_table, :public, :set])
      get_cached_type_mapping()
  end

  # Build a mapping of type names to their module files by scanning XML files
  defp build_type_mapping() do
    scan_xml_files_for_types()
  end

  # Scan XML files to build dynamic type mapping
  defp scan_xml_files_for_types() do
    xml_dir = configured_xml_dir()

    if File.exists?(xml_dir) do
      xml_files =
        xml_dir
        |> File.ls!()
        |> Enum.filter(&String.ends_with?(&1, ".xml"))

      # Process non-struct files first (higher priority)
      non_struct_files = Enum.reject(xml_files, &Config.is_struct_file?/1)
      struct_files = Enum.filter(xml_files, &Config.is_struct_file?/1)

      # Build mapping with non-struct files taking priority
      initial_mapping =
        Enum.reduce(non_struct_files, %{}, fn filename, acc ->
          xml_path = Path.join(xml_dir, filename)
          extract_types_from_xml_file(xml_path, acc)
        end)

      # Add struct files only if types are not already mapped
      Enum.reduce(struct_files, initial_mapping, fn filename, acc ->
        xml_path = Path.join(xml_dir, filename)
        extract_types_from_xml_file_if_not_exists(xml_path, acc)
      end)
    else
      # Fallback to minimal static mapping if XML directory not found
      %{
        "term" => "term",
        "GlobalContext" => "globalcontext",
        "Context" => "context"
      }
    end
  end

  # Extract type definitions from a single XML file
  defp extract_types_from_xml_file(xml_path, acc) do
    try do
      case File.read(xml_path) do
        {:ok, xml_content} ->
          filename = Path.basename(xml_path, ".xml")
          module_name = derive_module_name_from_filename(filename)

          xml_content = SweetXml.parse(xml_content)

          # Extract struct definitions
          struct_types = extract_struct_types_from_xml(xml_content)

          # Extract typedef definitions
          typedef_types = extract_typedef_types_from_xml(xml_content)

          # Extract enum definitions
          enum_types = extract_enum_types_from_xml(xml_content)

          # Extract innerclass references (for types used but defined elsewhere)
          innerclass_types = extract_innerclass_types_from_xml(xml_content)

          # Add all found types to the mapping
          all_types = struct_types ++ typedef_types ++ enum_types ++ innerclass_types

          Enum.reduce(all_types, acc, fn type_name, mapping ->
            Map.put(mapping, type_name, module_name)
          end)

        {:error, _} ->
          acc
      end
    rescue
      _ -> acc
    end
  end

  # Extract type definitions from a single XML file only if they don't already exist
  defp extract_types_from_xml_file_if_not_exists(xml_path, acc) do
    try do
      case File.read(xml_path) do
        {:ok, xml_content} ->
          filename = Path.basename(xml_path, ".xml")
          xml_content = SweetXml.parse(xml_content)
          source_file = xpath(xml_content, ~x"//compounddef/location/@file"s)

          module_name =
            if source_file == "",
              do: derive_module_name_from_filename(filename),
              else: DoxygenEx.generate_module_name(source_file)

          # Extract struct definitions
          struct_types = extract_struct_types_from_xml(xml_content)

          # Extract typedef definitions
          typedef_types = extract_typedef_types_from_xml(xml_content)

          # Extract enum definitions
          enum_types = extract_enum_types_from_xml(xml_content)

          # Extract innerclass references (for types used but defined elsewhere)
          innerclass_types = extract_innerclass_types_from_xml(xml_content)

          # Add only types that don't already exist in the mapping
          all_types = struct_types ++ typedef_types ++ enum_types ++ innerclass_types

          Enum.reduce(all_types, acc, fn type_name, mapping ->
            case Map.has_key?(mapping, type_name) do
              # Type already exists, don't override
              true -> mapping
              false -> Map.put(mapping, type_name, module_name)
            end
          end)

        {:error, _} ->
          acc
      end
    rescue
      _ -> acc
    end
  end

  # Extract struct type names from XML content
  defp extract_struct_types_from_xml(xml_content) do
    try do
      xml_content
      |> xpath(~x"//compounddef[@kind='struct']/compoundname/text()"ls)
      |> Enum.map(&normalize_xpath_text/1)
    rescue
      _ -> []
    end
  end

  # Extract typedef type names from XML content
  def extract_typedef_types_from_xml(xml_content) do
    try do
      xml_content
      |> xpath(~x"//memberdef[@kind='typedef']/name/text()"ls)
      |> Enum.map(&normalize_xpath_text/1)
    rescue
      _ -> []
    end
  end

  # Extract enum type names from XML content
  defp extract_enum_types_from_xml(xml_content) do
    try do
      xml_content
      |> xpath(~x"//memberdef[@kind='enum']/name/text()"ls)
      |> Enum.map(&normalize_xpath_text/1)
    rescue
      _ -> []
    end
  end

  # Extract innerclass type names from XML content (types referenced but defined elsewhere)
  defp extract_innerclass_types_from_xml(xml_content) do
    try do
      xml_content
      |> xpath(~x"//innerclass/text()"ls)
      |> Enum.map(&normalize_xpath_text/1)
    rescue
      _ -> []
    end
  end

  # Derive module name from XML filename
  defp derive_module_name_from_filename(filename) do
    simple_filename_to_module(filename)
  end

  # Derive module name from struct name dynamically by checking XML files
  defp derive_module_name_from_struct_name(struct_name) do
    # Get cached struct-to-module mapping
    struct_mapping = get_cached_struct_mapping()

    # Try to find the struct in our mapping
    case Map.get(struct_mapping, struct_name) do
      # Fallback to struct name if not found
      nil -> struct_name
      module_name -> module_name
    end
  end

  # Get cached struct-to-module mapping, building it once if not already cached
  defp get_cached_struct_mapping() do
    case :ets.lookup(:doxygenex_cache, :struct_mapping) do
      [{:struct_mapping, mapping}] ->
        mapping

      [] ->
        start_time = System.monotonic_time(:millisecond)
        mapping = build_struct_to_module_mapping()
        build_time = System.monotonic_time(:millisecond) - start_time

        if build_time > 100 do
          Logger.info("Struct mapping build took #{build_time}ms")
        end

        :ets.insert(:doxygenex_cache, {:struct_mapping, mapping})
        mapping
    end
  rescue
    ArgumentError ->
      # ETS table doesn't exist, create it and try again
      :ets.new(:doxygenex_cache, [:named_table, :public, :set])
      get_cached_struct_mapping()
  end

  # Build a mapping of struct names to their containing module files
  defp build_struct_to_module_mapping() do
    xml_dir = configured_xml_dir()

    if File.exists?(xml_dir) do
      xml_dir
      |> File.ls!()
      |> Enum.filter(&String.ends_with?(&1, ".xml"))
      |> Enum.reduce(%{}, fn filename, acc ->
        xml_path = Path.join(xml_dir, filename)
        extract_struct_to_module_mapping(xml_path, acc)
      end)
    else
      # Fallback to empty mapping if XML directory not found
      %{}
    end
  end

  # Extract struct-to-module mappings from a single XML file
  defp extract_struct_to_module_mapping(xml_path, acc) do
    try do
      case File.read(xml_path) do
        {:ok, xml_content} ->
          filename = Path.basename(xml_path, ".xml")
          module_name = simple_filename_to_module(filename)

          # Extract struct names defined in this file
          struct_names = extract_struct_names_from_xml(xml_content)

          # Map each struct to this module
          Enum.reduce(struct_names, acc, fn struct_name, mapping ->
            # Convert struct name to lowercase with underscores for consistency
            normalized_name =
              struct_name
              |> String.downcase()
              |> String.replace(~r/([a-z])([A-Z])/, "\\1_\\2")
              |> String.replace(~r/\s+/, "_")

            Map.put(mapping, normalized_name, module_name)
          end)

        {:error, _} ->
          acc
      end
    rescue
      _ -> acc
    end
  end

  # Extract struct names from XML content
  defp extract_struct_names_from_xml(xml_content) do
    try do
      xml_content = if is_binary(xml_content), do: SweetXml.parse(xml_content), else: xml_content

      # Extract from compounddef elements (main struct definitions)
      main_structs =
        xml_content
        |> xpath(~x"//compounddef[@kind='struct']/compoundname/text()"ls)
        |> Enum.map(&normalize_xpath_text/1)

      # Extract from memberdef elements (nested struct definitions)
      nested_structs =
        xml_content
        |> xpath(~x"//memberdef[@kind='variable']/type/text()"ls)
        |> Enum.map(&normalize_xpath_text/1)
        |> Enum.filter(&String.starts_with?(&1, "struct "))
        |> Enum.map(&String.replace_prefix(&1, "struct ", ""))
        |> Enum.map(&String.trim/1)

      (main_structs ++ nested_structs)
      |> Enum.uniq()
      |> Enum.reject(&(&1 == ""))
    rescue
      _ -> []
    end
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

  # Helper to extract module name from struct name (kept for backward compatibility)
  defp module_name_from_struct(struct_name) do
    derive_module_name_from_struct_name(struct_name)
  end

  defp configure_xml_dir(xml_dir) when is_binary(xml_dir) do
    Application.put_env(:doxygen_ex, :xml_dir, xml_dir)
    # A new run must see regenerated XML even when the directory is unchanged.
    clear_type_mapping_cache()
  end

  defp configure_xml_dir(_), do: :ok

  defp configured_xml_dir do
    Application.get_env(:doxygen_ex, :xml_dir, "doc/xml")
  end

  defp clear_type_mapping_cache do
    :ets.delete(:doxygenex_cache, :type_mapping)
    :ets.delete(:doxygenex_cache, :struct_mapping)
  rescue
    ArgumentError -> :ok
  end

  defp normalize_xpath_text(value) when is_binary(value), do: value
  defp normalize_xpath_text(value) when is_list(value), do: List.to_string(value)
  defp normalize_xpath_text(value), do: to_string(value)
end
