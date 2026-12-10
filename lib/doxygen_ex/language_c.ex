defmodule DoxygenEx.LanguageC do
  @moduledoc """
  Simple C language support for ExDoc autolinking.
  """

  def autolink_doc(doc_content, _opts) when is_binary(doc_content) do
    # For now, just return the content as-is
    # This could be enhanced to add links to other functions, types, etc.
    doc_content
  end

  def autolink_doc(doc_content, _opts) do
    # For non-string content, return as-is
    doc_content
  end

  def autolink_spec(spec_content, _opts) when is_binary(spec_content) do
    # For now, just return the spec content as-is
    # This could be enhanced to add links to other types, etc.
    spec_content
  end

  def autolink_spec(spec_content, _opts) do
    # For non-string content, return as-is
    spec_content
  end

  def format_spec_attribute(doc_node) do
    # For C types, we don't need special formatting
    # Just return the signature as-is
    doc_node.signature
  end

  def highlight_info() do
    %{
      language_name: "c",
      lexer: Makeup.Lexers.CLexer,
      opts: []
    }
  end
end
