defmodule DoxygenEx.IntegrationTest do
  use ExUnit.Case
  use DoxygenExCase

  describe "end-to-end workflow" do
    test "complete XML to ExDoc conversion workflow" do
      files = [
        {"module1_8c.xml", sample_function_xml()},
        {"module1_8h.xml", complete_module_xml()},
        {"struct_test_struct.xml", sample_struct_xml()}
      ]

      xml_dir = create_temp_xml_dir(files)
      output_dir = System.tmp_dir!() |> Path.join("integration_test_#{:rand.uniform(1000)}")

      try do
        result = DoxygenEx.convert(xml_dir, output_dir)

        assert result == :ok
        assert File.exists?(output_dir)

        output_files = File.ls!(output_dir)
        assert length(output_files) > 0

        has_html = Enum.any?(output_files, &String.ends_with?(&1, ".html"))
        assert has_html, "Expected HTML files to be generated"
      after
        cleanup_temp_dir(xml_dir)
        File.rm_rf!(output_dir)
      end
    end

    test "processes multiple modules correctly" do
      files = [
        {"atom_8c.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <compoundname>atom.c</compoundname>
             <memberdef kind="function" prot="public">
               <name>atom_function</name>
               <type>void</type>
               <definition>void atom_function</definition>
               <argsstring>()</argsstring>
               <briefdescription><para>Atom function</para></briefdescription>
               <location file="atom.c" line="10"/>
             </memberdef>
           </compounddef>
         </doxygen>
         """},
        {"context_8c.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <compoundname>context.c</compoundname>
             <memberdef kind="function" prot="public">
               <name>context_function</name>
               <type>int</type>
               <definition>int context_function</definition>
               <argsstring>(int arg)</argsstring>
               <briefdescription><para>Context function</para></briefdescription>
               <location file="context.c" line="20"/>
               <param><type>int</type><declname>arg</declname></param>
             </memberdef>
           </compounddef>
         </doxygen>
         """},
        {"struct_global_context.xml", sample_struct_xml()}
      ]

      xml_dir = create_temp_xml_dir(files)
      output_dir = System.tmp_dir!() |> Path.join("multi_module_test_#{:rand.uniform(1000)}")

      try do
        result = DoxygenEx.convert(xml_dir, output_dir)

        assert result == :ok

        if File.exists?(output_dir) do
          output_files = File.ls!(output_dir)
          assert length(output_files) > 0
        end
      after
        cleanup_temp_dir(xml_dir)
        File.rm_rf!(output_dir)
      end
    end
  end

  describe "error handling" do
    test "handles valid XML with an empty compound" do
      files = [
        {"valid_8c.xml", sample_function_xml()},
        {"malformed_8c.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <compoundname>malformed.c</compoundname>
             <memberdef kind="function" prot="public">
               <name>broken_function</name>
               <type>void</type>
               <definition>void broken_function</definition>
               <argsstring>()</argsstring>
               <location file="malformed.c" line="10"/>
             </memberdef>
           </compounddef>
         </doxygen>
         """},
        {"incomplete_8c.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <compoundname>incomplete.c</compoundname>
             <!-- Missing memberdef elements -->
           </compounddef>
         </doxygen>
         """}
      ]

      xml_dir = create_temp_xml_dir(files)
      output_dir = System.tmp_dir!() |> Path.join("error_test_#{:rand.uniform(1000)}")

      try do
        result = DoxygenEx.convert(xml_dir, output_dir)
        assert result == :ok
      after
        cleanup_temp_dir(xml_dir)
        File.rm_rf!(output_dir)
      end
    end

    test "handles missing required XML elements" do
      files = [
        {"no_name_8c.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <!-- Missing compoundname -->
             <memberdef kind="function" prot="public">
               <name>test_function</name>
               <type>void</type>
               <location file="test.c" line="10"/>
             </memberdef>
           </compounddef>
         </doxygen>
         """},
        {"no_function_name_8c.xml",
         """
         <?xml version="1.0" encoding="UTF-8"?>
         <doxygen>
           <compounddef kind="file">
             <compoundname>test.c</compoundname>
             <memberdef kind="function" prot="public">
               <!-- Missing name element -->
               <type>void</type>
               <location file="test.c" line="10"/>
             </memberdef>
           </compounddef>
         </doxygen>
         """}
      ]

      xml_dir = create_temp_xml_dir(files)
      output_dir = System.tmp_dir!() |> Path.join("missing_elements_test_#{:rand.uniform(1000)}")

      try do
        result = DoxygenEx.convert(xml_dir, output_dir)
        assert result == :ok
      after
        cleanup_temp_dir(xml_dir)
        File.rm_rf!(output_dir)
      end
    end
  end

  describe "performance characteristics" do
    test "processes many small files efficiently" do
      files =
        for i <- 1..20 do
          {"file#{i}_8c.xml",
           """
           <?xml version="1.0" encoding="UTF-8"?>
           <doxygen>
             <compounddef kind="file">
               <compoundname>file#{i}.c</compoundname>
               <memberdef kind="function" prot="public">
                 <name>function_#{i}</name>
                 <type>void</type>
                 <definition>void function_#{i}</definition>
                 <argsstring>()</argsstring>
                 <briefdescription><para>Function #{i}</para></briefdescription>
                 <location file="file#{i}.c" line="10"/>
               </memberdef>
             </compounddef>
           </doxygen>
           """}
        end

      xml_dir = create_temp_xml_dir(files)
      output_dir = System.tmp_dir!() |> Path.join("many_files_test_#{:rand.uniform(1000)}")

      try do
        start_time = System.monotonic_time(:millisecond)
        result = DoxygenEx.convert(xml_dir, output_dir)
        end_time = System.monotonic_time(:millisecond)

        assert result == :ok

        processing_time = end_time - start_time
        assert processing_time < 10_000, "Processing took too long: #{processing_time}ms"
      after
        cleanup_temp_dir(xml_dir)
        File.rm_rf!(output_dir)
      end
    end
  end
end
