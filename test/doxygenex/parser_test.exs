defmodule DoxygenEx.ParserTest do
  use ExUnit.Case
  use DoxygenExCase

  describe "parse_xml_directory/1" do
    test "returns list of modules with functions and types" do
      files = [
        {"sample_8c.xml", sample_function_xml()},
        {"struct_sample_struct.xml", sample_struct_xml()}
      ]

      temp_dir = create_temp_xml_dir(files)

      try do
        result = Parser.parse_xml_directory(temp_dir)
        assert is_list(result)
        assert length(result) > 0

        Enum.each(result, fn {module_name, items} ->
          assert is_binary(module_name)
          assert is_list(items)
        end)
      after
        cleanup_temp_dir(temp_dir)
      end
    end

    test "handles empty directory" do
      temp_dir = create_temp_xml_dir([])

      try do
        result = Parser.parse_xml_directory(temp_dir)
        assert result == []
      after
        cleanup_temp_dir(temp_dir)
      end
    end

    test "filters non-source files correctly" do
      files = [
        {"atom_8c.xml", sample_function_xml()},
        {"context_8h.xml", sample_function_xml()},
        {"struct_global_context.xml", sample_struct_xml()},
        {"enum_something.xml", "<xml>enum file</xml>"},
        {"union_something.xml", "<xml>union file</xml>"},
        {"group_something.xml", "<xml>group file</xml>"},
        {"dir_something.xml", "<xml>dir file</xml>"},
        {"index.xml", "<xml>index file</xml>"}
      ]

      temp_dir = create_temp_xml_dir(files)

      try do
        result = Parser.parse_xml_directory(temp_dir)
        assert length(result) <= 3
      after
        cleanup_temp_dir(temp_dir)
      end
    end
  end

  describe "extract_text_content/1" do
    test "handles nil input" do
      assert Parser.extract_text_content(nil) == ""
    end

    test "handles empty list" do
      assert Parser.extract_text_content([]) == ""
    end

    test "handles binary text" do
      assert Parser.extract_text_content("test text") == "test text"
    end

    test "handles text with extra whitespace" do
      assert Parser.extract_text_content("  test   text  ") == "test text"
    end

    test "escapes backticks" do
      assert Parser.extract_text_content("`code`") == "\\`code\\`"
    end
  end

  describe "extract_plain_text_content/1" do
    test "handles nil input" do
      assert Parser.extract_plain_text_content(nil) == ""
    end

    test "handles empty list" do
      assert Parser.extract_plain_text_content([]) == ""
    end

    test "handles binary text" do
      assert Parser.extract_plain_text_content("test text") == "test text"
    end

    test "handles text with extra whitespace" do
      assert Parser.extract_plain_text_content("  test   text  ") == "test text"
    end

    test "escapes backticks" do
      assert Parser.extract_plain_text_content("`code`") == "\\`code\\`"
    end
  end

  describe "is_source_file?/1" do
    test "identifies C source files correctly" do
      assert Parser.is_source_file?("atom_8c.xml")
      assert Parser.is_source_file?("context_8c.xml")
      assert Parser.is_source_file?("mailbox_8c.xml")
    end

    test "identifies header files correctly" do
      assert Parser.is_source_file?("context_8h.xml")
      assert Parser.is_source_file?("atom_8h.xml")
      assert Parser.is_source_file?("mailbox_8h.xml")
    end

    test "identifies struct files correctly" do
      assert Parser.is_source_file?("struct_global_context.xml")
      assert Parser.is_source_file?("struct_mailbox_message.xml")
    end

    test "rejects enum files" do
      refute Parser.is_source_file?("enum_something.xml")
      refute Parser.is_source_file?("enum_message_type.xml")
    end

    test "rejects union files" do
      refute Parser.is_source_file?("union_something.xml")
      refute Parser.is_source_file?("union_data.xml")
    end

    test "rejects group files" do
      refute Parser.is_source_file?("group_something.xml")
      refute Parser.is_source_file?("group_api.xml")
    end

    test "rejects directory files" do
      refute Parser.is_source_file?("dir_something.xml")
      refute Parser.is_source_file?("dir_src.xml")
    end

    test "rejects index file" do
      refute Parser.is_source_file?("index.xml")
    end

    test "rejects non-matching patterns" do
      refute Parser.is_source_file?("random_file.xml")
      refute Parser.is_source_file?("test.xml")
      refute Parser.is_source_file?("atom.xml")
    end
  end

  describe "parse_xml_content/2" do
    test "parses function XML correctly" do
      xml_content = sample_function_xml()
      result = Parser.parse_xml_content(xml_content, "sample.xml")

      assert is_list(result)
      assert length(result) == 1

      {module_name, items} = List.first(result)
      assert module_name == "sample"
      assert is_list(items)
    end

    test "fails with ParseError on malformed XML" do
      malformed_xml = "<invalid>xml</broken>"

      assert_raise DoxygenEx.ParseError, ~r/test\.xml/, fn ->
        Parser.parse_xml_content(malformed_xml, "test.xml")
      end
    end

    test "handles XML without compound name" do
      xml_without_name = """
      <?xml version="1.0" encoding="UTF-8"?>
      <doxygen>
        <compounddef kind="file">
          <!-- No compoundname element -->
        </compounddef>
      </doxygen>
      """

      result = Parser.parse_xml_content(xml_without_name, "test.xml")
      assert result == []
    end
  end

  describe "get_type_link_target/2" do
    test "resolves innerclass types from configured xml_dir" do
      files = [
        {"exportedfunction_8h.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <innerclass refid="struct_nif" prot="public">Nif</innerclass>
           </compounddef>
         </doxygen>
         """},
        {"struct_nif.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="struct">
             <compoundname>Nif</compoundname>
           </compounddef>
         </doxygen>
         """}
      ]

      temp_dir = create_temp_xml_dir(files)
      previous_xml_dir = Application.get_env(:doxygen_ex, :xml_dir)

      try do
        Application.put_env(:doxygen_ex, :xml_dir, temp_dir)
        delete_type_mapping_cache()

        assert Parser.get_type_link_target("Nif", "struct_nif") == "exportedfunction.html#Nif"
      after
        if previous_xml_dir do
          Application.put_env(:doxygen_ex, :xml_dir, previous_xml_dir)
        else
          Application.delete_env(:doxygen_ex, :xml_dir)
        end

        delete_type_mapping_cache()
        cleanup_temp_dir(temp_dir)
      end
    end
  end

  defp delete_type_mapping_cache do
    :ets.delete(:doxygenex_cache, :type_mapping)
  rescue
    ArgumentError -> :ok
  end
end
