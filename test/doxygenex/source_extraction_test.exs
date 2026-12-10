defmodule DoxygenEx.SourceExtractionTest do
  use ExUnit.Case
  use DoxygenExCase

  alias DoxygenEx.XmlProcessor

  describe "source code extraction" do
    test "extracts function source code from programlisting element" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>test_function</name>
            <type>int</type>
            <definition>int test_function</definition>
            <argsstring>(int arg)</argsstring>
            <briefdescription><para>Test function</para></briefdescription>
            <location file="test.c" line="10"/>
            <programlisting>
              <codeline lineno="1">
                <highlight class="normal">int</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="normal">test_function</highlight>
                <highlight class="normal">(</highlight>
                <highlight class="normal">int</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="normal">arg</highlight>
                <highlight class="normal">)</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="normal">{</highlight>
              </codeline>
              <codeline lineno="2">
                <highlight class="normal"><sp/><sp/><sp/><sp/></highlight>
                <highlight class="keyword">return</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="normal">arg</highlight>
                <highlight class="normal"><sp/>+</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="number">1</highlight>
                <highlight class="normal">;</highlight>
              </codeline>
              <codeline lineno="3">
                <highlight class="normal">}</highlight>
              </codeline>
            </programlisting>
            <param><type>int</type><declname>arg</declname></param>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      functions = Enum.filter(result, &(&1.type == :function))

      assert length(functions) == 1
      function = List.first(functions)
      assert function.name == :test_function

      assert String.contains?(function.doc, "```c")
      assert String.contains?(function.doc, "test_function")
      assert String.contains?(function.doc, "return arg + 1;")
    end

    test "extracts function source code from file-level programlisting with bodystart/bodyend" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <programlisting>
            <codeline lineno="1">
              <highlight class="comment">// File header comment</highlight>
            </codeline>
            <codeline lineno="2">
              <highlight class="preprocessor">#include</highlight>
              <highlight class="normal"><sp/></highlight>
              <highlight class="string">"header.h"</highlight>
            </codeline>
            <codeline lineno="3">
              <highlight class="normal"></highlight>
            </codeline>
            <codeline lineno="4">
              <highlight class="normal">int</highlight>
              <highlight class="normal"><sp/></highlight>
              <highlight class="normal">file_function</highlight>
              <highlight class="normal">(</highlight>
              <highlight class="normal">void</highlight>
              <highlight class="normal">)</highlight>
              <highlight class="normal"><sp/></highlight>
              <highlight class="normal">{</highlight>
            </codeline>
            <codeline lineno="5">
              <highlight class="normal"><sp/><sp/><sp/><sp/></highlight>
              <highlight class="keyword">return</highlight>
              <highlight class="normal"><sp/></highlight>
              <highlight class="number">42</highlight>
              <highlight class="normal">;</highlight>
            </codeline>
            <codeline lineno="6">
              <highlight class="normal">}</highlight>
            </codeline>
            <codeline lineno="7">
              <highlight class="normal"></highlight>
            </codeline>
            <codeline lineno="8">
              <highlight class="normal">void</highlight>
              <highlight class="normal"><sp/></highlight>
              <highlight class="normal">other_function</highlight>
              <highlight class="normal">(</highlight>
              <highlight class="normal">void</highlight>
              <highlight class="normal">)</highlight>
              <highlight class="normal"><sp/></highlight>
              <highlight class="normal">{</highlight>
            </codeline>
            <codeline lineno="9">
              <highlight class="normal"><sp/><sp/><sp/><sp/></highlight>
              <highlight class="comment">// Other function body</highlight>
            </codeline>
            <codeline lineno="10">
              <highlight class="normal">}</highlight>
            </codeline>
          </programlisting>
          <memberdef kind="function" prot="public">
            <name>file_function</name>
            <type>int</type>
            <definition>int file_function</definition>
            <argsstring>(void)</argsstring>
            <briefdescription><para>Function from file</para></briefdescription>
            <location file="test.c" line="4" bodystart="4" bodyend="6"/>
            <param></param>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      functions = Enum.filter(result, &(&1.type == :function))

      assert length(functions) == 1
      function = List.first(functions)
      assert function.name == :file_function

      assert String.contains?(function.doc, "```c")
      assert String.contains?(function.doc, "file_function")
      assert String.contains?(function.doc, "return 42;")
      refute String.contains?(function.doc, "other_function")
      refute String.contains?(function.doc, "Other function body")
    end

    test "handles missing source code gracefully" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>no_source_function</name>
            <type>void</type>
            <definition>void no_source_function</definition>
            <argsstring>(void)</argsstring>
            <briefdescription><para>Function without source</para></briefdescription>
            <location file="test.c" line="10"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      functions = Enum.filter(result, &(&1.type == :function))

      assert length(functions) == 1
      function = List.first(functions)
      assert function.name == :no_source_function

      assert String.contains?(function.doc, "Function without source")
      refute String.contains?(function.doc, "```c\n\n```")
    end

    test "handles empty programlisting gracefully" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>empty_source_function</name>
            <type>void</type>
            <definition>void empty_source_function</definition>
            <argsstring>(void)</argsstring>
            <briefdescription><para>Function with empty source</para></briefdescription>
            <location file="test.c" line="10"/>
            <programlisting>
            </programlisting>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      functions = Enum.filter(result, &(&1.type == :function))

      assert length(functions) == 1
      function = List.first(functions)
      assert function.name == :empty_source_function

      assert String.contains?(function.doc, "Function with empty source")
      refute String.contains?(function.doc, "```c")
    end

    test "extracts typedef source code" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="typedef" prot="public">
            <name>CustomType</name>
            <type>struct SomeStruct</type>
            <briefdescription><para>Custom type with source</para></briefdescription>
            <location file="test.h" line="5"/>
            <programlisting>
              <codeline lineno="1">
                <highlight class="keyword">typedef</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="keyword">struct</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="normal">SomeStruct</highlight>
                <highlight class="normal"><sp/></highlight>
                <highlight class="normal">CustomType</highlight>
                <highlight class="normal">;</highlight>
              </codeline>
            </programlisting>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      typedefs = Enum.filter(result, &(&1.type == :type))

      assert length(typedefs) == 1
      typedef = List.first(typedefs)
      assert typedef.name == :CustomType

      assert String.contains?(typedef.doc, "```c")
      assert String.contains?(typedef.doc, "typedef struct SomeStruct CustomType;")
    end

    test "handles bodystart/bodyend attributes correctly" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <programlisting>
            <codeline lineno="1"><highlight class="comment">// Line 1</highlight></codeline>
            <codeline lineno="2"><highlight class="comment">// Line 2</highlight></codeline>
            <codeline lineno="3"><highlight class="normal">void func() {</highlight></codeline>
            <codeline lineno="4"><highlight class="normal">    // Function body</highlight></codeline>
            <codeline lineno="5"><highlight class="normal">}</highlight></codeline>
            <codeline lineno="6"><highlight class="comment">// Line 6</highlight></codeline>
          </programlisting>
          <memberdef kind="function" prot="public">
            <name>func</name>
            <type>void</type>
            <definition>void func</definition>
            <argsstring>()</argsstring>
            <briefdescription><para>Test function</para></briefdescription>
            <location file="test.c" line="3" bodystart="3" bodyend="5"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      functions = Enum.filter(result, &(&1.type == :function))

      assert length(functions) == 1
      function = List.first(functions)
      assert function.name == :func

      assert String.contains?(function.doc, "void func() {")
      assert String.contains?(function.doc, "// Function body")
      assert String.contains?(function.doc, "}")

      refute String.contains?(function.doc, "// Line 1")
      refute String.contains?(function.doc, "// Line 2")
      refute String.contains?(function.doc, "// Line 6")
    end

    test "handles missing bodystart/bodyend gracefully" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <programlisting>
            <codeline lineno="1"><highlight class="normal">void func() {}</highlight></codeline>
          </programlisting>
          <memberdef kind="function" prot="public">
            <name>func</name>
            <type>void</type>
            <definition>void func</definition>
            <argsstring>()</argsstring>
            <briefdescription><para>Test function</para></briefdescription>
            <location file="test.c" line="1"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = XmlProcessor.extract_all_elements(xml)
      functions = Enum.filter(result, &(&1.type == :function))

      assert length(functions) == 1
      function = List.first(functions)
      assert function.name == :func

      assert String.contains?(function.doc, "Test function")
      assert is_binary(function.doc)
    end
  end
end
