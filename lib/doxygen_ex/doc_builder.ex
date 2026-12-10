defmodule DoxygenEx.DocBuilder do
  @moduledoc """
  Common documentation building utilities for DoxygenEx.

  This module extracts common patterns from the build functions to reduce
  code duplication and provide a consistent documentation structure.
  """

  alias DoxygenEx.Parser

  @doc """
  Builds a standardized documentation structure with brief, detailed, and additional sections.

  The brief description is always placed first for ExDoc summary extraction.
  """
  def build_doc_structure(
        brief_element,
        detailed_element,
        additional_sections \\ [],
        fallback_brief \\ nil
      ) do
    # Clean brief description - handle binary, XML elements, and mock elements
    brief =
      case brief_element do
        text when is_binary(text) ->
          text |> String.trim() |> fix_unclosed_backticks() |> clean_brief_for_summary()

        # Mock element from legacy function
        %{text: text} ->
          clean_brief_for_summary(text)

        _ ->
          brief_element |> Parser.extract_text_content() |> clean_brief_for_summary()
      end

    # Build detailed documentation - handle binary, XML elements, and mock elements
    detailed =
      case detailed_element do
        text when is_binary(text) ->
          text |> String.trim() |> fix_unclosed_backticks()

        # Mock element from legacy function
        %{text: text} ->
          text

        _ ->
          detailed_element |> Parser.extract_text_content()
      end

    # Start with brief description (this MUST be the first line for ExDoc)
    first_paragraph =
      if brief == "", do: fallback_brief || "No description available", else: brief

    content_parts = []

    # Add detailed description if different from brief
    content_parts =
      if detailed != "" and detailed != brief do
        [detailed | content_parts]
      else
        content_parts
      end

    # Add additional sections
    content_parts = additional_sections ++ content_parts

    # Reverse content_parts since we built it backwards
    content_parts = Enum.reverse(content_parts)

    # Build final content: brief first, then other content separated by double newlines
    if length(content_parts) > 0 do
      first_paragraph <> "\n\n" <> Enum.join(content_parts, "\n\n")
    else
      first_paragraph
    end
  end

  @doc """
  Escapes backticks in text to prevent unclosed backtick warnings in markdown.
  """
  def escape_backticks(text) when is_binary(text) do
    String.replace(text, "`", "\\`")
  end

  def escape_backticks(_), do: ""

  @doc """
  Escapes backticks only when there is an odd (unclosed) number of backticks.
  """
  def fix_unclosed_backticks(text) when is_binary(text) do
    backtick_count = text |> String.graphemes() |> Enum.count(&(&1 == "`"))

    if rem(backtick_count, 2) == 1 do
      escape_backticks(text)
    else
      text
    end
  end

  def fix_unclosed_backticks(_), do: ""

  @doc """
  Builds a parameters section for documentation.
  """
  def build_params_section(params) do
    param_list =
      params
      |> Enum.map(fn param ->
        raw_type =
          case Map.get(param, :linked_type, "") do
            lt when is_binary(lt) and lt != "" -> String.trim(lt)
            _ -> param.type |> Enum.join(" ") |> String.trim()
          end

        array_suffix = param |> Map.get(:array, "") |> to_string() |> String.trim()

        param_type =
          if raw_type != "" and array_suffix != "" do
            raw_type <> array_suffix
          else
            raw_type
          end

        param_name = param.name
        param_description = Map.get(param, :description, "")

        # Escape backticks in identifier segments, and only unclosed backticks in prose
        escaped_param_name = escape_backticks(param_name)
        escaped_param_type = fix_unclosed_backticks(param_type)
        escaped_param_description = fix_unclosed_backticks(param_description)

        cond do
          escaped_param_name == "" and escaped_param_type != "" ->
            # Handle anonymous union/struct members - skip empty names
            if escaped_param_description != "" do
              "- (#{escaped_param_type}) - #{escaped_param_description}"
            else
              "- (#{escaped_param_type})"
            end

          escaped_param_type != "" and escaped_param_name != "" ->
            if escaped_param_description != "" do
              "- `#{escaped_param_name}` (#{escaped_param_type}) - #{escaped_param_description}"
            else
              "- `#{escaped_param_name}` (#{escaped_param_type})"
            end

          escaped_param_name != "" ->
            "- `#{escaped_param_name}`"

          true ->
            # Skip completely empty parameters
            nil
        end
      end)
      |> Enum.reject(&(is_nil(&1) or &1 == "- ``"))
      |> Enum.join("\n")

    if param_list != "" do
      "**Parameters:**\n#{param_list}"
    else
      ""
    end
  end

  @doc """
  Builds a source code section for documentation.
  """
  def build_source_section(source_code) do
    if source_code != nil and String.trim(source_code) != "" do
      trimmed_source = String.trim(source_code)

      # Check if source code contains triple backticks that would break markdown
      if String.contains?(trimmed_source, "```") do
        # Use 4-space indentation instead of code fences if source contains triple backticks
        indented_source =
          trimmed_source
          |> String.split("\n")
          |> Enum.map(&("    " <> &1))
          |> Enum.join("\n")

        "**Source Code:**\n\n#{indented_source}"
      else
        # Don't escape backticks in source code - they should be preserved in code blocks
        "```c\n#{trimmed_source}\n```"
      end
    else
      nil
    end
  end

  @doc """
  Builds a return type section for documentation.
  """
  def build_return_section(return_type, return_description \\ "") do
    if return_type != "" and return_type != "void" do
      # Escape only unclosed backticks so inline code spans render cleanly
      escaped_return_type = fix_unclosed_backticks(return_type)
      escaped_return_description = fix_unclosed_backticks(return_description)

      if escaped_return_description != "" do
        "**Returns:** #{escaped_return_type} - #{escaped_return_description}"
      else
        "**Returns:** #{escaped_return_type}"
      end
    else
      nil
    end
  end

  @doc """
  Builds source information from location data.
  """
  def build_source_info(location) do
    case location do
      %{file: file, line: line} when is_binary(file) and is_integer(line) ->
        %{file: file, line: line}

      %{file: file} when is_binary(file) ->
        %{file: file, line: 1}

      _ ->
        %{file: "unknown", line: 1}
    end
  end

  @doc """
  Cleans brief descriptions for ExDoc summary extraction.
  """
  def clean_brief_for_summary(brief) when is_binary(brief) do
    brief
    |> String.replace(~r/\.$/, "")
    |> String.trim()
  end

  def clean_brief_for_summary(_), do: ""

  @doc """
  Generates a fallback brief description when none is provided.
  """
  def generate_brief(name, type \\ :function) do
    case type do
      :function -> "Function #{name}"
      :enum -> "Enumeration #{name}"
      :macro -> "Macro #{name}"
      :type -> "Type definition #{name}"
      _ -> "#{name}"
    end
  end

  @doc """
  Builds complete documentation content with brief, detailed, params, returns, and source code.
  """
  def build_doc_content(brief, detailed, params, returns, source_code, simple_sections \\ %{}) do
    params_section =
      if length(params) > 0 do
        section = build_params_section(params)
        if section != "", do: section, else: nil
      end

    return_section =
      if returns != "" do
        build_return_section(returns)
      end

    notes_section = build_notes_section(Map.get(simple_sections, :notes, []))
    pre_section = build_simple_section("Pre", Map.get(simple_sections, :pre, []))
    post_section = build_simple_section("Post", Map.get(simple_sections, :post, []))
    source_section = if source_code, do: build_source_section(source_code), else: nil

    # build_doc_structure reverses additional sections, so this list is intentionally reversed
    additional_sections =
      [
        post_section,
        pre_section,
        params_section,
        notes_section,
        return_section,
        source_section
      ]
      |> Enum.reject(&is_nil/1)

    build_doc_structure(brief, detailed, additional_sections)
  end

  @doc """
  Builds simple documentation with just brief and detailed descriptions.
  """
  def build_brief_and_detailed(brief, detailed) do
    build_doc_structure(brief, detailed)
  end

  defp build_simple_section(_label, []), do: nil

  defp build_simple_section(label, entries) do
    section_body =
      entries
      |> Enum.map(&fix_unclosed_backticks/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&("- " <> &1))
      |> Enum.join("\n")

    if section_body == "" do
      nil
    else
      "**#{label}:**\n#{section_body}"
    end
  end

  defp build_notes_section([]), do: nil

  defp build_notes_section(entries) do
    section_body =
      entries
      |> Enum.map(&fix_unclosed_backticks/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&("> - " <> &1))
      |> Enum.join("\n")

    if section_body == "" do
      nil
    else
      "> #### Notes {: .info}\n>\n#{section_body}"
    end
  end
end
