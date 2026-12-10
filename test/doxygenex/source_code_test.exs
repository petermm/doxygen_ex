defmodule DoxygenEx.SourceCodeTest do
  use ExUnit.Case
  alias DoxygenEx.{XmlProcessor, DocBuilder}

  @moduletag :source_code

  describe "source code extraction" do
    test "extracts source code from function XML" do
      xml_content = """
      <memberdef kind="function" id="atom_8c_1a33a42361e4c6c386a40e29ad01252d20" prot="public">
        <type>int</type>
        <definition>int atom_are_equals</definition>
        <argsstring>(AtomString a, AtomString b)</argsstring>
        <name>atom_are_equals</name>
        <param>
          <type>AtomString</type>
          <declname>a</declname>
        </param>
        <param>
          <type>AtomString</type>
          <declname>b</declname>
        </param>
        <briefdescription>
          <para>Check for equality two AtomStrings.</para>
        </briefdescription>
        <detaileddescription>
          <para>Returns 1 if two atom strings are equal, 0 otherwise.</para>
        </detaileddescription>
        <programlisting>
          <codeline lineno="40">
            <highlight class="keywordtype">int</highlight>
            <highlight class="normal"> atom_are_equals(AtomString a, AtomString b)</highlight>
          </codeline>
          <codeline lineno="41">
            <highlight class="normal">{</highlight>
          </codeline>
          <codeline lineno="42">
            <highlight class="normal">    return a == b;</highlight>
          </codeline>
          <codeline lineno="43">
            <highlight class="normal">}</highlight>
          </codeline>
        </programlisting>
        <location file="/path/to/atom.c" line="40" bodystart="40" bodyend="43"/>
      </memberdef>
      """

      parsed_xml = SweetXml.parse(xml_content)
      functions = XmlProcessor.extract_all_elements(parsed_xml)

      assert length(functions) == 1

      function = List.first(functions)

      assert function.name == :atom_are_equals
      assert String.contains?(function.doc, "```")
      assert String.contains?(function.doc, "int atom_are_equals")
      assert String.contains?(function.doc, "return a == b;")
    end

    test "DocBuilder.build_source_section creates proper source code section" do
      source_code = """
      int atom_are_equals(AtomString a, AtomString b)
      {
          return a == b;
      }
      """

      result = DocBuilder.build_source_section(source_code)

      assert result != nil
      assert String.contains?(result, "```")
      assert String.contains?(result, "int atom_are_equals")
      assert String.contains?(result, "return a == b;")
    end

    test "DocBuilder.build_source_section handles source with triple backticks" do
      source_code = """
      // This code contains ```
      int test_function() {
          return 0;
      }
      """

      result = DocBuilder.build_source_section(source_code)

      assert result != nil
      assert String.contains?(result, "**Source Code:**")
      refute String.contains?(result, "```c")
      assert String.contains?(result, "    // This code contains ")
      assert String.contains?(result, "    int test_function()")
    end

    test "DocBuilder.build_source_section returns nil for empty source" do
      assert DocBuilder.build_source_section(nil) == nil
      assert DocBuilder.build_source_section("") == nil
      assert DocBuilder.build_source_section("   ") == nil
    end

    test "DocBuilder.build_doc_content includes source code section" do
      brief = "Test function"
      detailed = "This is a test function"
      params = []
      returns = "int"
      source_code = "int test() { return 0; }"

      result = DocBuilder.build_doc_content(brief, detailed, params, returns, source_code)

      assert String.contains?(result, brief)
      assert String.contains?(result, detailed)
      assert String.contains?(result, "```")
      assert String.contains?(result, "int test() { return 0; }")
    end
  end
end
