defmodule DoxygenExTest do
  use ExUnit.Case
  use DoxygenExCase

  describe "convert/2" do
    test "generates documentation successfully" do
      xml_dir =
        create_temp_xml_dir([
          {"sample_8c.xml", sample_function_xml()},
          {"struct_sample_struct.xml", sample_struct_xml()}
        ])

      output_dir = System.tmp_dir!() |> Path.join("doxygenex_output_#{:rand.uniform(1000)}")

      try do
        result = DoxygenEx.convert(xml_dir, output_dir)
        assert File.exists?(output_dir)
        html_files = Path.wildcard(Path.join(output_dir, "*.html"))
        assert length(html_files) > 0
        assert result == :ok
      after
        cleanup_temp_dir(xml_dir)
        cleanup_temp_dir(output_dir)
      end
    end

    test "handles invalid XML directory" do
      non_existent_dir = "/path/that/does/not/exist"
      output_dir = System.tmp_dir!() |> Path.join("doxygenex_output_#{:rand.uniform(1000)}")

      assert_raise File.Error, fn ->
        DoxygenEx.convert(non_existent_dir, output_dir)
      end
    end
  end

  describe "group_by_module/1" do
    test "groups functions correctly" do
      parsed_data = [
        {"module1",
         [%{name: :func1, type: :function, signature: "func1()", source: %{file: "module1.c"}}]},
        {"module1",
         [%{name: :func2, type: :function, signature: "func2()", source: %{file: "module1.c"}}]},
        {"module2",
         [%{name: :func3, type: :function, signature: "func3()", source: %{file: "module2.c"}}]}
      ]

      result = DoxygenEx.group_by_module(parsed_data)

      assert length(result) == 2
      {mod1_name, mod1_funcs} = Enum.find(result, fn {name, _} -> name == "module1" end)
      assert mod1_name == "module1"
      assert length(mod1_funcs) == 2

      {mod2_name, mod2_funcs} = Enum.find(result, fn {name, _} -> name == "module2" end)
      assert mod2_name == "module2"
      assert length(mod2_funcs) == 1
    end

    test "handles empty input" do
      result = DoxygenEx.group_by_module([])
      assert result == []
    end

    test "preserves all items during grouping" do
      parsed_data = [
        {"module1",
         [
           %{name: :func1, type: :function, signature: "func1()", source: %{file: "module1.c"}},
           %{name: :func2, type: :function, signature: "func2()", source: %{file: "module1.c"}}
         ]},
        {"module2",
         [%{name: :func3, type: :function, signature: "func3()", source: %{file: "module2.c"}}]},
        {"module1",
         [%{name: :struct1, type: :type, signature: "struct1", source: %{file: "module1.h"}}]}
      ]

      result = DoxygenEx.group_by_module(parsed_data)
      total_items = result |> Enum.flat_map(fn {_, items} -> items end) |> length()
      original_items = parsed_data |> Enum.flat_map(fn {_, items} -> items end) |> length()
      assert total_items == original_items
    end
  end

  describe "deduplicate_functions/1" do
    test "prefers .c files over .h files" do
      functions = [
        %{name: :test_func, signature: "test_func()", source: %{file: "test.h"}},
        %{name: :test_func, signature: "test_func()", source: %{file: "test.c"}}
      ]

      result = DoxygenEx.deduplicate_functions(functions)
      assert length(result) == 1
      assert List.first(result).source.file == "test.c"
    end

    test "keeps functions with different names" do
      functions = [
        %{name: :func1, signature: "func1()", source: %{file: "test.h"}},
        %{name: :func2, signature: "func2()", source: %{file: "test.h"}}
      ]

      result = DoxygenEx.deduplicate_functions(functions)
      assert length(result) == 2
    end

    test "handles functions without source information" do
      functions = [
        %{
          name: :test_func,
          type: :function,
          signature: "test_func()",
          source: %{file: "unknown"}
        },
        %{
          name: :other_func,
          type: :function,
          signature: "other_func()",
          source: %{file: "test.c"}
        }
      ]

      result = DoxygenEx.deduplicate_functions(functions)
      assert length(result) == 2
    end
  end

  describe "generate_module_name/1" do
    test "creates valid module names" do
      assert DoxygenEx.generate_module_name("test_file.c") == "test_file"
      assert DoxygenEx.generate_module_name("complex-name.h") == "complex_name"
      assert DoxygenEx.generate_module_name("path/to/file.c") == "file"
    end

    test "handles edge cases" do
      assert DoxygenEx.generate_module_name("file") == "file"
      assert DoxygenEx.generate_module_name("file.unknown") == "file_unknown"
      assert DoxygenEx.generate_module_name("") == ""
    end

    test "normalizes special characters" do
      assert DoxygenEx.generate_module_name("test-file_name.c") == "test_file_name"
      assert DoxygenEx.generate_module_name("test.file.name.h") == "test_file_name"
    end
  end

  describe "module sorting and organization" do
    test "sorts modules alphabetically" do
      parsed_data = [
        {"zebra_module",
         [
           %{
             name: :func1,
             type: :function,
             signature: "func1()",
             source: %{file: "zebra_module.c"}
           }
         ]},
        {"alpha_module",
         [
           %{
             name: :func2,
             type: :function,
             signature: "func2()",
             source: %{file: "alpha_module.c"}
           }
         ]},
        {"beta_module",
         [
           %{
             name: :func3,
             type: :function,
             signature: "func3()",
             source: %{file: "beta_module.c"}
           }
         ]}
      ]

      result = DoxygenEx.group_by_module(parsed_data)
      module_names = Enum.map(result, fn {name, _} -> name end)
      assert module_names == ["alpha_module", "beta_module", "zebra_module"]
    end

    test "sorts items within modules by type" do
      parsed_data = [
        {"test_module",
         [
           %{
             name: :test_macro,
             type: :macro,
             signature: "test_macro",
             source: %{file: "test_module.h"}
           },
           %{
             name: :test_function,
             type: :function,
             signature: "test_function()",
             source: %{file: "test_module.c"}
           },
           %{
             name: :test_enum,
             type: :enum,
             signature: "test_enum",
             source: %{file: "test_module.h"}
           },
           %{
             name: :test_type,
             type: :type,
             signature: "test_type",
             source: %{file: "test_module.h"}
           }
         ]}
      ]

      result = DoxygenEx.group_by_module(parsed_data)
      {_, items} = List.first(result)
      types = Enum.map(items, & &1.type)
      assert types == [:enum, :function, :macro, :type]
    end
  end
end
