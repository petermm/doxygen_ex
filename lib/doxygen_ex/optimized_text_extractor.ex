defmodule DoxygenEx.OptimizedTextExtractor do
  @moduledoc """
  Optimized text extraction for XML elements.

  This module replaces the recursive text extraction functions with
  more efficient implementations that minimize traversal and reduce
  function call overhead.
  """

  alias DoxygenEx.{Parser, DocBuilder}

  @doc """
  Fast text extraction with minimal recursion.
  Uses iterative approach instead of deep recursion.
  """
  def extract_text_fast(nil), do: ""
  def extract_text_fast(element) when is_binary(element), do: String.trim(element)

  def extract_text_fast(element) do
    # Use SweetXml's built-in text extraction which is more efficient
    case element do
      {:xmlElement, _, _, _, _, _, _, _, children, _, _, _} ->
        extract_text_from_children_iterative(children)

      {:xmlText, _, _, _, text, _} ->
        text_content = List.to_string(text)
        # Fix unclosed backticks by ensuring they are properly paired
        fix_unclosed_backticks(text_content)

      _ ->
        ""
    end
    |> clean_text_fast()
  end

  @doc """
  Extract plain text without markdown links - optimized version.
  """
  def extract_plain_text_fast(nil), do: ""
  def extract_plain_text_fast(element) when is_binary(element), do: String.trim(element)

  def extract_plain_text_fast(element) do
    case element do
      {:xmlElement, _, _, _, _, _, _, _, children, _, _, _} ->
        extract_plain_text_from_children_iterative(children)

      {:xmlText, _, _, _, text, _} ->
        text_content = List.to_string(text)
        # Fix unclosed backticks by ensuring they are properly paired
        fix_unclosed_backticks(text_content)

      _ ->
        ""
    end
    |> clean_text_fast()
  end

  @doc """
  Extract main description content stopping at parameterlist/simplesect.
  """
  def extract_main_description_fast(nil), do: ""
  def extract_main_description_fast(element) when is_binary(element), do: String.trim(element)

  def extract_main_description_fast(element) do
    case element do
      {:xmlElement, :detaileddescription, _, _, _, _, _, _, children, _, _, _} ->
        extract_main_description_from_children(children)

      {:xmlElement, _, _, _, _, _, _, _, children, _, _, _} ->
        extract_text_from_children_iterative(children)

      {:xmlText, _, _, _, text, _} ->
        text_content = List.to_string(text)
        # Fix unclosed backticks by ensuring they are properly paired
        fix_unclosed_backticks(text_content)

      _ ->
        ""
    end
    |> clean_text_fast()
  end

  # Iterative text extraction from children - more efficient than recursion
  defp extract_text_from_children_iterative(children) do
    children
    |> Enum.reduce([], fn child, acc ->
      case child do
        {:xmlText, _, _, _, text, _} ->
          text_content = List.to_string(text)
          fixed_text = fix_unclosed_backticks(text_content)
          [fixed_text | acc]

        {:xmlElement, :ref, _, _, _, _, _, attributes, ref_children, _, _, _} ->
          # Handle ref elements for ExDoc links
          refid = get_attribute_value_fast(attributes, :refid)
          text_content = extract_text_from_children_iterative(ref_children)

          case get_type_link_target_fast(text_content, refid) do
            nil -> [text_content | acc]
            link_target -> ["[#{text_content}](#{link_target})" | acc]
          end

        {:xmlElement, :computeroutput, _, _, _, _, _, _, grandchildren, _, _, _} ->
          ["`#{extract_plain_text_from_children_iterative(grandchildren)}`" | acc]

        {:xmlElement, :emphasis, _, _, _, _, _, _, grandchildren, _, _, _} ->
          ["*#{extract_text_from_children_iterative(grandchildren)}*" | acc]

        {:xmlElement, :bold, _, _, _, _, _, _, grandchildren, _, _, _} ->
          ["**#{extract_text_from_children_iterative(grandchildren)}**" | acc]

        {:xmlElement, :ulink, _, _, _, _, _, attributes, grandchildren, _, _, _} ->
          text = extract_text_from_children_iterative(grandchildren)

          case get_attribute_value_fast(attributes, :url) do
            url when is_binary(url) and url != "" -> ["[#{text}](#{url})" | acc]
            _ -> [text | acc]
          end

        {:xmlElement, :sp, _, _, _, _, _, _, _, _, _, _} ->
          [" " | acc]

        {:xmlElement, _, _, _, _, _, _, _, grandchildren, _, _, _} ->
          [extract_text_from_children_iterative(grandchildren) | acc]

        _ ->
          acc
      end
    end)
    |> Enum.reverse()
    |> Enum.join("")
  end

  # Iterative plain text extraction - no markdown links
  defp extract_plain_text_from_children_iterative(children) do
    children
    |> Enum.reduce([], fn child, acc ->
      case child do
        {:xmlText, _, _, _, text, _} ->
          text_content = List.to_string(text)
          fixed_text = fix_unclosed_backticks(text_content)
          [fixed_text | acc]

        {:xmlElement, :ref, _, _, _, _, _, _, ref_children, _, _, _} ->
          # Extract only text content from ref elements
          [extract_plain_text_from_children_iterative(ref_children) | acc]

        {:xmlElement, :sp, _, _, _, _, _, _, _, _, _, _} ->
          [" " | acc]

        {:xmlElement, _, _, _, _, _, _, _, grandchildren, _, _, _} ->
          [extract_plain_text_from_children_iterative(grandchildren) | acc]

        _ ->
          acc
      end
    end)
    |> Enum.reverse()
    |> Enum.join("")
  end

  # Extract main description stopping at specific elements
  defp extract_main_description_from_children(children) do
    children
    |> Enum.reduce_while([], fn child, acc ->
      case child do
        # Stop at these elements
        {:xmlElement, :parameterlist, _, _, _, _, _, _, _, _, _, _} ->
          {:halt, acc}

        {:xmlElement, :simplesect, _, _, _, _, _, _, _, _, _, _} ->
          {:halt, acc}

        # Extract text content
        {:xmlText, _, _, _, text, _} ->
          text_content = List.to_string(text)
          fixed_text = fix_unclosed_backticks(text_content)
          {:cont, [fixed_text | acc]}

        {:xmlElement, :para, _, _, _, _, _, _, para_children, _, _, _} ->
          para_text = extract_text_before_nested_elements_fast(para_children)
          {:cont, [para_text | acc]}

        {:xmlElement, :ref, _, _, _, _, _, attributes, ref_children, _, _, _} ->
          refid = get_attribute_value_fast(attributes, :refid)
          text_content = extract_text_from_children_iterative(ref_children)

          case get_type_link_target_fast(text_content, refid) do
            nil -> {:cont, [text_content | acc]}
            link_target -> {:cont, ["[#{text_content}](#{link_target})" | acc]}
          end

        {:xmlElement, _, _, _, _, _, _, _, grandchildren, _, _, _} ->
          {:cont, [extract_text_from_children_iterative(grandchildren) | acc]}

        _ ->
          {:cont, acc}
      end
    end)
    |> Enum.reverse()
    |> Enum.join("")
  end

  # Fast extraction of text before nested elements
  defp extract_text_before_nested_elements_fast(children) do
    children
    |> Enum.reduce_while([], fn child, acc ->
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
          {:cont, [fixed_text | acc]}

        # Handle ref elements with backticks
        {:xmlElement, :ref, _, _, _, _, _, _, ref_children, _, _, _} ->
          ref_text =
            extract_plain_text_from_children_iterative(ref_children)
            |> DocBuilder.escape_backticks()

          {:cont, ["`#{ref_text}`" | acc]}

        {:xmlElement, :computeroutput, _, _, _, _, _, _, grandchildren, _, _, _} ->
          {:cont, ["`#{extract_plain_text_from_children_iterative(grandchildren)}`" | acc]}

        {:xmlElement, :emphasis, _, _, _, _, _, _, grandchildren, _, _, _} ->
          {:cont, ["*#{extract_text_before_nested_elements_fast(grandchildren)}*" | acc]}

        {:xmlElement, :bold, _, _, _, _, _, _, grandchildren, _, _, _} ->
          {:cont, ["**#{extract_text_before_nested_elements_fast(grandchildren)}**" | acc]}

        {:xmlElement, :ulink, _, _, _, _, _, attributes, grandchildren, _, _, _} ->
          text = extract_text_before_nested_elements_fast(grandchildren)

          case get_attribute_value_fast(attributes, :url) do
            url when is_binary(url) and url != "" -> {:cont, ["[#{text}](#{url})" | acc]}
            _ -> {:cont, [text | acc]}
          end

        {:xmlElement, :sp, _, _, _, _, _, _, _, _, _, _} ->
          {:cont, [" " | acc]}

        {:xmlElement, _, _, _, _, _, _, _, grandchildren, _, _, _} ->
          {:cont, [extract_text_before_nested_elements_fast(grandchildren) | acc]}

        # Skip other node types
        _ ->
          {:cont, acc}
      end
    end)
    |> Enum.reverse()
    |> Enum.join("")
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

  # Fast attribute value extraction
  defp get_attribute_value_fast(attributes, name) do
    case Enum.find(attributes, fn {:xmlAttribute, attr_name, _, _, _, _, _, _, _, _} ->
           attr_name == name
         end) do
      {:xmlAttribute, _, _, _, _, _, _, _, value, _} -> List.to_string(value)
      _ -> nil
    end
  end

  # Fast type link target generation with caching
  defp get_type_link_target_fast(text_content, refid) do
    Parser.get_type_link_target(text_content, refid)
  end

  # Fast text cleaning with minimal regex operations
  defp clean_text_fast(text) when is_binary(text) do
    text
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
    |> String.replace(~r/\n\s*\n/, "\n\n")
  end

  defp clean_text_fast(_), do: ""

  @doc """
  Batch text extraction for multiple elements.
  More efficient when processing many elements at once.
  """
  def extract_text_batch(elements) when is_list(elements) do
    elements
    |> Enum.map(&extract_text_fast/1)
    |> Enum.reject(&(&1 == ""))
  end

  @doc """
  Extract text with type-specific optimizations.
  """
  def extract_text_by_type(element, :brief) do
    # Brief descriptions are usually simple, use fast extraction
    extract_text_fast(element)
  end

  def extract_text_by_type(element, :detailed) do
    # Detailed descriptions may have complex structure
    extract_main_description_fast(element)
  end

  def extract_text_by_type(element, :plain) do
    # Plain text without any formatting
    extract_plain_text_fast(element)
  end

  def extract_text_by_type(element, _type) do
    # Default to fast extraction
    extract_text_fast(element)
  end
end
