defmodule DoxygenEx.ParseError do
  @moduledoc """
  Raised when Doxygen XML input cannot be parsed.
  """

  defexception [:message, :path, :reason]
end
