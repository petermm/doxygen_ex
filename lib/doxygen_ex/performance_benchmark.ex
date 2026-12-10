defmodule DoxygenEx.PerformanceBenchmark do
  @moduledoc """
  Performance benchmarking module to compare optimized vs original parsing.

  This module provides tools to measure and compare the performance of
  different parsing implementations to identify bottlenecks and validate
  optimizations.
  """

  alias DoxygenEx.{XmlProcessor, ParseFunctions}
  require Logger

  @doc """
  Benchmark XML parsing performance comparing original vs optimized implementations.
  """
  def benchmark_parsing(xml_files_sample \\ 10) do
    Logger.info("Starting performance benchmark...")

    # Get a sample of XML files for testing
    xml_files = get_xml_files_sample(xml_files_sample)

    if length(xml_files) == 0 do
      Logger.warning("No XML files found for benchmarking")
      %{}
    else
      Logger.info("Benchmarking with #{length(xml_files)} XML files")

      results = %{
        original: benchmark_original_parsing(xml_files),
        optimized: benchmark_optimized_parsing(xml_files),
        file_count: length(xml_files)
      }

      print_benchmark_results(results)
      results
    end
  end

  @doc """
  Benchmark individual parsing components.
  """
  def benchmark_components(xml_content) do
    Logger.info("Benchmarking individual components...")

    results = %{
      original_extract_all:
        time_function(fn ->
          ParseFunctions.extract_functions(xml_content) ++
            ParseFunctions.extract_enums(xml_content) ++
            ParseFunctions.extract_macros(xml_content) ++
            ParseFunctions.extract_typedefs(xml_content)
        end),
      optimized_extract_all:
        time_function(fn ->
          XmlProcessor.extract_all_elements(xml_content)
        end),
      unified_extract_all:
        time_function(fn ->
          XmlProcessor.extract_all_elements(xml_content)
        end)
    }

    print_component_results(results)
    results
  end

  @doc """
  Profile memory usage during parsing.
  """
  def profile_memory_usage(xml_files_sample \\ 5) do
    Logger.info("Profiling memory usage...")

    xml_files = get_xml_files_sample(xml_files_sample)

    if length(xml_files) == 0 do
      Logger.warning("No XML files found for memory profiling")
      %{}
    else
      original_memory =
        measure_memory_usage(fn ->
          benchmark_original_parsing(xml_files)
        end)

      optimized_memory =
        measure_memory_usage(fn ->
          benchmark_optimized_parsing(xml_files)
        end)

      results = %{
        original_memory_kb: original_memory,
        optimized_memory_kb: optimized_memory,
        memory_reduction_kb: original_memory - optimized_memory,
        memory_reduction_percent: (original_memory - optimized_memory) / original_memory * 100
      }

      print_memory_results(results)
      results
    end
  end

  # Get a sample of XML files for benchmarking
  defp get_xml_files_sample(count) do
    xml_dir = "doctest/xml/"

    if File.exists?(xml_dir) do
      xml_dir
      |> File.ls!()
      |> Enum.filter(&String.ends_with?(&1, ".xml"))
      |> Enum.take(count)
      |> Enum.map(&Path.join(xml_dir, &1))
    else
      []
    end
  end

  # Benchmark original parsing implementation
  defp benchmark_original_parsing(xml_files) do
    time_function(fn ->
      Enum.each(xml_files, fn xml_path ->
        case File.read(xml_path) do
          {:ok, xml_content} ->
            try do
              parsed_xml = :xmerl_scan.string(String.to_charlist(xml_content))
              xml_doc = elem(parsed_xml, 0)

              # Original parsing using ParseFunctions (4 separate calls)
              _functions = ParseFunctions.extract_functions(xml_doc)
              _enums = ParseFunctions.extract_enums(xml_doc)
              _macros = ParseFunctions.extract_macros(xml_doc)
              _typedefs = ParseFunctions.extract_typedefs(xml_doc)
            rescue
              _ -> :error
            end

          {:error, _} ->
            :error
        end
      end)
    end)
  end

  # Benchmark optimized parsing implementation
  defp benchmark_optimized_parsing(xml_files) do
    time_function(fn ->
      Enum.each(xml_files, fn xml_path ->
        case File.read(xml_path) do
          {:ok, xml_content} ->
            try do
              parsed_xml = :xmerl_scan.string(String.to_charlist(xml_content))
              xml_doc = elem(parsed_xml, 0)

              # Optimized parsing using single-pass extraction
              _elements = XmlProcessor.extract_all_elements(xml_doc)
            rescue
              _ -> :error
            end

          {:error, _} ->
            :error
        end
      end)
    end)
  end

  # Time a function execution
  defp time_function(func) do
    start_time = System.monotonic_time(:millisecond)
    func.()
    System.monotonic_time(:millisecond) - start_time
  end

  # Measure memory usage of a function
  defp measure_memory_usage(func) do
    # Force garbage collection before measurement
    :erlang.garbage_collect()

    # Get initial memory usage
    {initial_memory, _} = :erlang.process_info(self(), :memory)

    # Execute function
    func.()

    # Force garbage collection and get final memory
    :erlang.garbage_collect()
    {final_memory, _} = :erlang.process_info(self(), :memory)

    # Return memory difference in KB
    (final_memory - initial_memory) / 1024
  end

  # Print benchmark results
  defp print_benchmark_results(results) do
    original_time = results.original
    optimized_time = results.optimized
    improvement = original_time - optimized_time
    improvement_percent = improvement / original_time * 100

    Logger.info("""
    ========================================
    PARSING PERFORMANCE BENCHMARK RESULTS
    ========================================
    Files processed: #{results.file_count}

    Original parsing time: #{original_time}ms
    Optimized parsing time: #{optimized_time}ms

    Time improvement: #{improvement}ms
    Performance gain: #{Float.round(improvement_percent, 2)}%
    Speedup factor: #{Float.round(original_time / optimized_time, 2)}x
    ========================================
    """)
  end

  # Print component benchmark results
  defp print_component_results(results) do
    Logger.info("""
    ========================================
    COMPONENT BENCHMARK RESULTS
    ========================================
    Original extract_all (4 calls): #{results.original_extract_all}ms
    Optimized extract_all (1 call): #{results.optimized_extract_all}ms
    Unified extract_all: #{results.unified_extract_all}ms

    Optimization improvement: #{results.original_extract_all - results.optimized_extract_all}ms
    Speedup factor: #{Float.round(results.original_extract_all / results.optimized_extract_all, 2)}x
    ========================================
    """)
  end

  # Print memory profiling results
  defp print_memory_results(results) do
    Logger.info("""
    ========================================
    MEMORY USAGE PROFILING RESULTS
    ========================================
    Original memory usage: #{Float.round(results.original_memory_kb, 2)} KB
    Optimized memory usage: #{Float.round(results.optimized_memory_kb, 2)} KB

    Memory reduction: #{Float.round(results.memory_reduction_kb, 2)} KB
    Memory savings: #{Float.round(results.memory_reduction_percent, 2)}%
    ========================================
    """)
  end

  @doc """
  Run a comprehensive performance analysis.
  """
  def run_comprehensive_analysis() do
    Logger.info("Running comprehensive performance analysis...")

    # Benchmark overall parsing performance
    parsing_results = benchmark_parsing(20)

    # Profile memory usage
    memory_results = profile_memory_usage(10)

    # Test with a single large file if available
    xml_files = get_xml_files_sample(1)

    if length(xml_files) > 0 do
      xml_path = hd(xml_files)

      case File.read(xml_path) do
        {:ok, xml_content} ->
          parsed_xml = :xmerl_scan.string(String.to_charlist(xml_content))
          xml_doc = elem(parsed_xml, 0)
          component_results = benchmark_components(xml_doc)

          %{
            parsing: parsing_results,
            memory: memory_results,
            components: component_results
          }

        {:error, _} ->
          %{
            parsing: parsing_results,
            memory: memory_results
          }
      end
    else
      %{
        parsing: parsing_results,
        memory: memory_results
      }
    end
  end
end
