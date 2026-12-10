defmodule DoxygenEx.ParseStructsTest do
  use ExUnit.Case
  alias DoxygenEx.ParseStructs

  defp create_temp_xml_dir(files) do
    temp_dir = System.tmp_dir!() |> Path.join("test_xml_#{:rand.uniform(1_000_000)}")
    File.mkdir_p!(temp_dir)

    Enum.each(files, fn {filename, content} ->
      File.write!(Path.join(temp_dir, filename), content)
    end)

    temp_dir
  end

  defp cleanup_temp_dir(dir) do
    File.rm_rf!(dir)
  end

  describe "parse_struct_file/1" do
    test "parses struct XML correctly" do
      xml_content = """
      <?xml version="1.0" encoding="UTF-8"?>
      <doxygen>
        <compounddef kind="struct">
          <compoundname>SampleStruct</compoundname>
          <briefdescription>
            <para>Sample struct for testing</para>
          </briefdescription>
          <memberdef kind="variable" prot="public">
            <name>id</name>
            <type>int</type>
            <briefdescription><para>ID field</para></briefdescription>
          </memberdef>
          <memberdef kind="variable" prot="public">
            <name>name</name>
            <type>char *</type>
            <briefdescription><para>Name field</para></briefdescription>
          </memberdef>
          <location file="test.h" line="15"/>
        </compounddef>
      </doxygen>
      """

      temp_dir = create_temp_xml_dir([{"test_struct.xml", xml_content}])
      temp_file = Path.join(temp_dir, "test_struct.xml")

      try do
        result = ParseStructs.parse_struct_file(temp_file)

        assert result != nil
        assert result.name == :SampleStruct
        assert result.type == :type
        assert String.contains?(result.signature, "SampleStruct")
        assert String.contains?(result.signature, "id: int")
        assert String.contains?(result.signature, "name: char *")
        assert String.contains?(result.doc, "Sample struct for testing")
      after
        cleanup_temp_dir(temp_dir)
      end
    end

    test "handles structs without members" do
      xml_content = """
      <?xml version="1.0" encoding="UTF-8"?>
      <doxygen>
        <compounddef kind="struct">
          <compoundname>EmptyStruct</compoundname>
          <briefdescription>
            <para>Empty struct for testing</para>
          </briefdescription>
          <location file="test.h" line="10"/>
        </compounddef>
      </doxygen>
      """

      temp_dir = create_temp_xml_dir([{"empty_struct.xml", xml_content}])
      temp_file = Path.join(temp_dir, "empty_struct.xml")

      try do
        result = ParseStructs.parse_struct_file(temp_file)

        assert result != nil
        assert result.name == :EmptyStruct
        assert result.type == :type
        assert String.contains?(result.doc, "Empty struct for testing")
      after
        cleanup_temp_dir(temp_dir)
      end
    end

    test "handles non-existent files gracefully" do
      result = ParseStructs.parse_struct_file("/non/existent/file.xml")
      assert result == nil
    end

    test "fails with ParseError on malformed XML" do
      malformed_xml = "<invalid>xml</broken>"

      temp_dir = create_temp_xml_dir([{"malformed.xml", malformed_xml}])
      temp_file = Path.join(temp_dir, "malformed.xml")

      try do
        assert_raise DoxygenEx.ParseError, ~r/malformed\.xml/, fn ->
          ParseStructs.parse_struct_file(temp_file)
        end
      after
        cleanup_temp_dir(temp_dir)
      end
    end
  end

  describe "extract_structs/1" do
    test "extracts struct from XML directory" do
      xml_content = """
      <?xml version="1.0" encoding="UTF-8"?>
      <doxygen>
        <compounddef kind="struct">
          <compoundname>TestStruct</compoundname>
          <briefdescription><para>Test struct</para></briefdescription>
          <memberdef kind="variable" prot="public">
            <name>field1</name>
            <type>int</type>
            <briefdescription><para>First field</para></briefdescription>
          </memberdef>
          <memberdef kind="variable" prot="public">
            <name>field2</name>
            <type>char*</type>
            <briefdescription><para>Second field</para></briefdescription>
          </memberdef>
          <location file="test.h" line="20"/>
        </compounddef>
      </doxygen>
      """

      temp_dir = create_temp_xml_dir([{"structTestStruct.xml", xml_content}])

      try do
        result = ParseStructs.extract_structs(temp_dir)

        assert length(result) == 1
        struct = List.first(result)
        assert struct.name == :TestStruct
        assert struct.type == :type
        assert String.contains?(struct.signature, "TestStruct")
        assert String.contains?(struct.signature, "field1: int")
        assert String.contains?(struct.signature, "field2: char*")
      after
        cleanup_temp_dir(temp_dir)
      end
    end

    test "handles struct with complex field types" do
      xml_content = """
      <?xml version="1.0" encoding="UTF-8"?>
      <doxygen>
        <compounddef kind="struct">
          <compoundname>ComplexStruct</compoundname>
          <briefdescription><para>Complex struct</para></briefdescription>
          <memberdef kind="variable" prot="public">
            <name>ptr_field</name>
            <type>void *</type>
            <briefdescription><para>Pointer field</para></briefdescription>
          </memberdef>
          <memberdef kind="variable" prot="public">
            <name>double_field</name>
            <type>double</type>
            <briefdescription><para>Double field</para></briefdescription>
          </memberdef>
          <memberdef kind="variable" prot="public">
            <name>bool_field</name>
            <type>bool</type>
            <briefdescription><para>Boolean field</para></briefdescription>
          </memberdef>
          <location file="test.h" line="30"/>
        </compounddef>
      </doxygen>
      """

      temp_dir = create_temp_xml_dir([{"structComplexStruct.xml", xml_content}])

      try do
        result = ParseStructs.extract_structs(temp_dir)

        assert length(result) == 1
        struct = List.first(result)
        assert String.contains?(struct.signature, "ptr_field: void *")
        assert String.contains?(struct.signature, "double_field: double")
        assert String.contains?(struct.signature, "bool_field: bool")
      after
        cleanup_temp_dir(temp_dir)
      end
    end

    test "normalizes anonymous struct member names from doxygen" do
      xml_content = """
      <?xml version="1.0" encoding="UTF-8"?>
      <doxygen>
        <compounddef kind="struct">
          <compoundname>HeapFragment</compoundname>
          <briefdescription><para>Heap fragment</para></briefdescription>
          <memberdef kind="variable" prot="public">
            <name>@153341302305020256020257043034041066052206021373</name>
            <type>union HeapFragment::@103165256241200202333054131344024213125300270364</type>
            <briefdescription><para>Anonymous union field</para></briefdescription>
          </memberdef>
          <location file="memory.h" line="100"/>
        </compounddef>
      </doxygen>
      """

      temp_dir = create_temp_xml_dir([{"structHeapFragment.xml", xml_content}])
      temp_file = Path.join(temp_dir, "structHeapFragment.xml")

      try do
        result = ParseStructs.parse_struct_file(temp_file)
        assert result != nil
        assert String.contains?(result.signature, "anonymous_field_1:")
        assert String.contains?(result.signature, "anonymous_symbol")

        refute String.contains?(
                 result.signature,
                 "@103165256241200202333054131344024213125300270364"
               )

        assert String.contains?(result.doc, "`anonymous_field_1`")
      after
        cleanup_temp_dir(temp_dir)
      end
    end
  end

  describe "convert_c_type_to_elixir/1" do
    test "maps basic C types correctly" do
      assert ParseStructs.convert_c_type_to_elixir("int") == "integer()"
      assert ParseStructs.convert_c_type_to_elixir("long") == "integer()"
      assert ParseStructs.convert_c_type_to_elixir("unsigned int") == "non_neg_integer()"
    end

    test "maps pointer types correctly" do
      assert ParseStructs.convert_c_type_to_elixir("char *") == "String.t()"
      assert ParseStructs.convert_c_type_to_elixir("const char *") == "String.t()"
      assert ParseStructs.convert_c_type_to_elixir("void *") == "term()"
      assert ParseStructs.convert_c_type_to_elixir("int*") == "reference()"
    end

    test "maps floating point types correctly" do
      assert ParseStructs.convert_c_type_to_elixir("float") == "float()"
      assert ParseStructs.convert_c_type_to_elixir("double") == "float()"
    end

    test "maps boolean type correctly" do
      assert ParseStructs.convert_c_type_to_elixir("bool") == "boolean()"
    end

    test "preserves custom types" do
      assert ParseStructs.convert_c_type_to_elixir("CustomType") == "CustomType"
      assert ParseStructs.convert_c_type_to_elixir("struct MyStruct") == "struct MyStruct"
      assert ParseStructs.convert_c_type_to_elixir("enum MyEnum") == "enum MyEnum"
    end

    test "handles complex type declarations" do
      assert ParseStructs.convert_c_type_to_elixir("size_t") == "non_neg_integer()"
      assert ParseStructs.convert_c_type_to_elixir("uint32_t") == "0..4294967295"
      assert ParseStructs.convert_c_type_to_elixir("const char *") == "String.t()"
    end
  end

  describe "build_module_node/1" do
    test "creates proper ExDoc.ModuleNode" do
      modules = [
        {"test_module",
         [
           %{
             name: :test_func,
             type: :function,
             signature: "test_func()",
             doc: "Test function",
             source: %{file: "test.c", line: 10, path: "/test.c"}
           },
           %{
             name: :TestStruct,
             type: :type,
             signature: "%TestStruct{}",
             doc: "Test struct",
             source: %{file: "test.h", line: 5, path: "/test.h"}
           },
           %{
             name: :TEST_ENUM,
             type: :enum,
             signature: "enum TEST_ENUM",
             doc: "Test enum",
             source: %{file: "test.h", line: 15, path: "/test.h"}
           }
         ]}
      ]

      result = ParseStructs.build_module_node(modules)

      assert length(result) == 1
      module_node = List.first(result)
      assert module_node.id == "test_module"
      assert module_node.title == "test_module"

      # Docs are now inside docs_groups (ExDoc.DocGroupNode structs)
      all_docs = Enum.flat_map(module_node.docs_groups, & &1.docs)
      assert length(all_docs) == 3

      group_titles = Enum.map(module_node.docs_groups, & &1.title)
      assert :Functions in group_titles or "Functions" in group_titles
      assert :Types in group_titles or "Types" in group_titles
      assert :Enums in group_titles or "Enums" in group_titles
    end

    test "handles modules with only one type of item" do
      modules = [
        {"function_only_module",
         [
           %{
             name: :func1,
             type: :function,
             signature: "func1()",
             doc: "Function 1",
             source: %{file: "test.c", line: 15, path: "/test.c"}
           },
           %{
             name: :func2,
             type: :function,
             signature: "func2()",
             doc: "Function 2",
             source: %{file: "test.c", line: 25, path: "/test.c"}
           }
         ]}
      ]

      result = ParseStructs.build_module_node(modules)

      assert length(result) == 1
      module_node = List.first(result)
      assert length(module_node.docs_groups) == 1
    end

    test "handles empty modules" do
      modules = [{"empty_module", []}]

      result = ParseStructs.build_module_node(modules)

      assert length(result) == 1
      module_node = List.first(result)
      assert module_node.id == "empty_module"
      assert module_node.docs_groups == []
    end

    test "sorts items correctly within modules" do
      modules = [
        {"mixed_module",
         [
           %{
             name: :ZEnum,
             type: :enum,
             signature: "enum ZEnum",
             doc: "Z Enum",
             source: %{file: "test.h", line: 40, path: "/test.h"}
           },
           %{
             name: :a_function,
             type: :function,
             signature: "a_function()",
             doc: "A Function",
             source: %{file: "test.c", line: 5, path: "/test.c"}
           },
           %{
             name: :BType,
             type: :type,
             signature: "%BType{}",
             doc: "B Type",
             source: %{file: "test.h", line: 30, path: "/test.h"}
           },
           %{
             name: :z_function,
             type: :function,
             signature: "z_function()",
             doc: "Z Function",
             source: %{file: "test.c", line: 50, path: "/test.c"}
           }
         ]}
      ]

      result = ParseStructs.build_module_node(modules)

      module_node = List.first(result)
      all_docs = Enum.flat_map(module_node.docs_groups, & &1.docs)
      doc_names = Enum.map(all_docs, & &1.id)

      # Functions should come first, then types, then enums
      expected_order = ["a_function/0", "z_function/0", "BType", "ZEnum"]
      assert doc_names == expected_order
    end

    test "orders modules by configured sidebar groups" do
      modules = [
        {"zeta",
         [
           %{
             name: :f,
             type: :function,
             signature: "f()",
             doc: "",
             source: %{file: "zeta.c", line: 1, path: "/zeta.c"}
           }
         ]},
        {"atom",
         [
           %{
             name: :f,
             type: :function,
             signature: "f()",
             doc: "",
             source: %{file: "atom.c", line: 1, path: "/atom.c"}
           }
         ]},
        {"nifs",
         [
           %{
             name: :f,
             type: :function,
             signature: "f()",
             doc: "",
             source: %{file: "nifs.c", line: 1, path: "/nifs.c"}
           }
         ]}
      ]

      config =
        ExDoc.Config.build(
          groups_for_modules: [
            Core: ~r/^atom$/i,
            "Built-ins": ~r/^nifs$/i,
            Other: ~r/.*/
          ]
        )

      result = ParseStructs.build_module_node(modules, config)
      assert Enum.map(result, & &1.id) == ["atom", "nifs", "zeta"]
    end
  end
end
