defmodule DoxygenEx.ParseFunctions do
  @moduledoc """
  Functions for parsing function definitions, enums, macros, and typedefs from Doxygen XML.

  This module provides a simplified interface using the XmlProcessor.
  """

  alias DoxygenEx.XmlProcessor

  # Extract functions from XML
  def extract_functions(xml_content) do
    XmlProcessor.extract_all_elements(xml_content)
    |> Enum.filter(&(&1.type == :function))
  end

  # Extract enums from XML
  def extract_enums(xml_content) do
    XmlProcessor.extract_all_elements(xml_content)
    |> Enum.filter(&(&1.type == :enum))
  end

  # Extract macros from XML
  def extract_macros(xml_content) do
    XmlProcessor.extract_all_elements(xml_content)
    |> Enum.filter(&(&1.type == :macro))
  end

  # Extract typedefs from XML
  def extract_typedefs(xml_content) do
    XmlProcessor.extract_all_elements(xml_content)
    |> Enum.filter(&(&1.type == :type and String.contains?(&1.signature, "::")))
  end
end
