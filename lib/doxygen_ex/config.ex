defmodule DoxygenEx.Config do
  @moduledoc """
  Configuration constants and utilities for DoxygenEx.

  This module centralizes configuration values, file patterns, and other
  constants used throughout the DoxygenEx system.
  """

  # File patterns for XML processing
  @source_file_pattern ~r/_8[ch]\.xml$/
  @struct_file_prefix "struct"
  @excluded_patterns ~r/(enum_|union_|group_|dir_|index)/

  # Documentation generation settings
  @default_module_name "Unknown"
  @default_source_file "unknown"
  @default_source_line 1

  # ExDoc configuration
  @exdoc_project_name "DoxygenEx Project"
  @exdoc_version "0.1.0"
  @exdoc_source_url ""

  @doc """
  Returns the regex pattern for identifying source files.
  """
  def source_file_pattern, do: @source_file_pattern

  @doc """
  Returns the prefix for struct files.
  """
  def struct_file_prefix, do: @struct_file_prefix

  @doc """
  Returns the regex pattern for excluded files.
  """
  def excluded_patterns, do: @excluded_patterns

  @doc """
  Returns the default module name.
  """
  def default_module_name, do: @default_module_name

  @doc """
  Returns the default source file name.
  """
  def default_source_file, do: @default_source_file

  @doc """
  Returns the default source line number.
  """
  def default_source_line, do: @default_source_line

  @doc """
  Returns ExDoc project configuration.
  """
  def exdoc_config do
    defaults = %{
      project: @exdoc_project_name,
      version: @exdoc_version,
      source_url: Application.get_env(:doxygen_ex, :source_url, @exdoc_source_url),
      source_ref: "main",
      source_root: File.cwd!(),
      groups_for_modules: [],
      main: nil,
      logo: nil,
      cover: nil,
      output: "doc",
      formatters: ["html"]
    }

    defaults
    |> Map.merge(Map.new(Application.get_env(:doxygen_ex, :exdoc, [])))
    |> then(&Map.put_new(&1, :homepage_url, &1.source_url))
  end

  @doc """
  Sidebar groups for the AtomVM C sources. Opt in through `:exdoc` configuration.
  """
  def atomvm_groups do
    [
      Core: ~r/^(globalcontext|context|memory|atom|term)$/i,
      "Built-ins": ~r/^(bif|nifs|opcodes)$/i,
      "Network & I/O": ~r/^(inet|otp_socket|otp_net|port|mailbox)$/i,
      Security: ~r/^(otp_crypto|otp_ssl)$/i,
      "Data Structures": ~r/^(ets|dictionary|list|valueshashtable|synclist)$/i,
      "Memory Management": ~r/^(refc_binary|resources|heap)$/i,
      "Modules & Code": ~r/^(module|avmpack|externalterm|iff)$/i,
      Platform: ~r/^(platform_nifs|posix_nifs|sys|scheduler|smp)$/i,
      "Debug & Utils": ~r/^(debug|trace|stacktrace|unicode|utils|timer_list)$/i,
      Interop: ~r/^(interop|erl_nif|exportedfunction|portnifloader)$/i,
      Distribution: ~r/^(dist_nifs|listeners)$/i,
      Other: ~r/.*/
    ]
  end

  @doc """
  Checks if a filename matches the source file pattern.
  """
  def is_source_file?(filename) do
    String.match?(filename, @source_file_pattern) or is_struct_file?(filename)
  end

  @doc """
  Identifies struct compounds, including Doxygen IDs without an underscore after `struct`.
  Source files whose names start with `struct` remain file compounds.
  """
  def is_struct_file?(filename) do
    String.starts_with?(filename, @struct_file_prefix) and String.ends_with?(filename, ".xml") and
      not String.match?(filename, @source_file_pattern)
  end

  @doc """
  Returns the list of supported file extensions for source code.
  """
  def supported_extensions, do: [".c", ".h"]

  @doc """
  Returns the priority order for file types (higher number = higher priority).
  """
  def file_type_priority do
    %{
      ".c" => 2,
      ".h" => 1,
      "unknown" => 0
    }
  end
end
