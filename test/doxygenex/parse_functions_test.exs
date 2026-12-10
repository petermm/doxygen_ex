defmodule DoxygenEx.ParseFunctionsTest do
  use ExUnit.Case
  use DoxygenExCase

  describe "extract_functions/1" do
    test "parses function XML correctly" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>test_function</name>
            <type>int</type>
            <definition>int test_function</definition>
            <argsstring>(int arg1, char* arg2)</argsstring>
            <briefdescription><para>Brief description</para></briefdescription>
            <detaileddescription><para>Detailed description</para></detaileddescription>
            <location file="test.c" line="42"/>
            <param><type>int</type><declname>arg1</declname></param>
            <param><type>char*</type><declname>arg2</declname></param>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_functions(xml)

      assert length(result) == 1
      function = List.first(result)
      assert function.name == :test_function
      assert function.type == :function
      assert String.contains?(function.signature, "test_function")
      assert String.contains?(function.doc, "Brief description")
    end

    test "handles functions without parameters" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>no_params_function</name>
            <type>void</type>
            <definition>void no_params_function</definition>
            <argsstring>()</argsstring>
            <briefdescription><para>Function with no parameters</para></briefdescription>
            <location file="test.c" line="10"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_functions(xml)

      assert length(result) == 1
      function = List.first(result)
      assert function.name == :no_params_function
      assert String.contains?(function.signature, "no_params_function()")
    end

    test "handles functions with complex return types" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>complex_function</name>
            <type>const struct Context *</type>
            <definition>const struct Context * complex_function</definition>
            <argsstring>(void)</argsstring>
            <briefdescription><para>Function with complex return type</para></briefdescription>
            <location file="test.c" line="20"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_functions(xml)

      assert length(result) == 1
      function = List.first(result)
      assert function.name == :complex_function
      assert String.contains?(function.signature, "complex_function")
    end

    test "handles functions with missing optional fields" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>minimal_function</name>
            <type>int</type>
            <definition>int minimal_function</definition>
            <argsstring>()</argsstring>
            <location file="test.c" line="5"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_functions(xml)

      assert length(result) == 1
      function = List.first(result)
      assert function.name == :minimal_function
      assert is_binary(function.doc)
    end

    test "includes note, pre, and post simplesect blocks in docs" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="function" prot="public">
            <name>intn_mulu</name>
            <type>void</type>
            <definition>void intn_mulu</definition>
            <argsstring>(const uint32_t m[], size_t m_len, const uint32_t n[], size_t n_len, uint32_t out[])</argsstring>
            <briefdescription><para>Multiply two unsigned multi-precision integers</para></briefdescription>
            <detaileddescription>
              <para>Performs multiplication of magnitudes only, without considering signs.</para>
              <parameterlist kind="param">
                <parameteritem>
                  <parameternamelist><parametername>out</parametername></parameternamelist>
                  <parameterdescription><para>Result buffer</para></parameterdescription>
                </parameteritem>
              </parameterlist>
              <simplesect kind="pre">
                <para>out buffer must be at least INTN_MUL_OUT_LEN(m_len, n_len) digits</para>
              </simplesect>
              <simplesect kind="post">
                <para>Exactly m_len + n_len digits are written (some may be zero)</para>
              </simplesect>
              <simplesect kind="note">
                <para>Accepts both normalized and non-normalized inputs</para>
              </simplesect>
            </detaileddescription>
            <location file="intn.c" line="42"/>
            <param><type>uint32_t</type><declname>out</declname></param>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_functions(xml)
      function = List.first(result)

      assert String.contains?(function.doc, "#### Notes {: .info}")
      assert String.contains?(function.doc, "Accepts both normalized and non-normalized inputs")
      assert String.contains?(function.doc, "**Pre:**")
      assert String.contains?(function.doc, "INTN_MUL_OUT_LEN(m_len, n_len)")
      assert String.contains?(function.doc, "**Post:**")
      assert String.contains?(function.doc, "Exactly m_len + n_len digits are written")

      {params_pos, _} = :binary.match(function.doc, "**Parameters:**")
      {pre_pos, _} = :binary.match(function.doc, "**Pre:**")
      {post_pos, _} = :binary.match(function.doc, "**Post:**")

      assert params_pos < pre_pos
      assert params_pos < post_pos
    end
  end

  describe "extract_enums/1" do
    test "parses enum XML correctly" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="enum" prot="public">
            <name>TestEnum</name>
            <briefdescription><para>Test enum description</para></briefdescription>
            <enumvalue>
              <name>VALUE_ONE</name>
              <briefdescription><para>First value</para></briefdescription>
            </enumvalue>
            <enumvalue>
              <name>VALUE_TWO</name>
              <briefdescription><para>Second value</para></briefdescription>
            </enumvalue>
            <location file="test.h" line="10"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_enums(xml)

      assert length(result) == 1
      enum = List.first(result)
      assert enum.name == :TestEnum
      assert enum.type == :enum
      assert String.contains?(enum.doc, "Test enum description")
      assert String.contains?(enum.doc, "VALUE_ONE")
      assert String.contains?(enum.doc, "VALUE_TWO")
    end

    test "handles enums without values" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="enum" prot="public">
            <name>EmptyEnum</name>
            <briefdescription><para>Empty enum</para></briefdescription>
            <location file="test.h" line="5"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_enums(xml)

      assert length(result) == 1
      enum = List.first(result)
      assert enum.name == :EmptyEnum
      assert String.contains?(enum.doc, "Empty enum")
    end

    test "handles enums without descriptions" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="enum" prot="public">
            <name>MinimalEnum</name>
            <enumvalue>
              <name>MINIMAL_VALUE</name>
            </enumvalue>
            <location file="test.h" line="15"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_enums(xml)

      assert length(result) == 1
      enum = List.first(result)
      assert enum.name == :MinimalEnum
      assert is_binary(enum.doc)
    end

    test "normalizes anonymous enum names from doxygen" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="enum" prot="public">
            <name>@157046104004332236214325003117062240001104367116</name>
            <briefdescription><para>Anonymous enum</para></briefdescription>
            <location file="sample.h" line="42"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_enums(xml)

      assert length(result) == 1
      enum = List.first(result)
      assert enum.name == :anonymous_enum_sample_42
      assert enum.signature == "anonymous_enum_sample_42()"
    end
  end

  describe "extract_macros/1" do
    setup do
      previous = Application.fetch_env(:doxygen_ex, :allowed_macros)

      Application.put_env(:doxygen_ex, :allowed_macros, [
        :ATOM_STR,
        :GET_LIST_ENTRY,
        :SELECT_INT_DEFAULT
      ])

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:doxygen_ex, :allowed_macros, value)
          :error -> Application.delete_env(:doxygen_ex, :allowed_macros)
        end
      end)

      :ok
    end

    test "filters allowed macros only" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="define" prot="public">
            <name>ATOM_STR</name>
            <initializer>(x)</initializer>
            <briefdescription><para>Allowed macro</para></briefdescription>
            <location file="test.h" line="5"/>
          </memberdef>
          <memberdef kind="define" prot="public">
            <name>FORBIDDEN_MACRO</name>
            <initializer>(x)</initializer>
            <briefdescription><para>Not allowed</para></briefdescription>
            <location file="test.h" line="10"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_macros(xml)

      assert length(result) == 1
      macro = List.first(result)
      assert macro.name == :ATOM_STR
      assert macro.type == :macro
    end

    test "includes all allowed macro patterns" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="define" prot="public">
            <name>ATOM_STR</name>
            <initializer>(x)</initializer>
            <briefdescription><para>ATOM_STR macro</para></briefdescription>
            <location file="test.h" line="5"/>
          </memberdef>
          <memberdef kind="define" prot="public">
            <name>GET_LIST_ENTRY</name>
            <initializer>(list, index)</initializer>
            <briefdescription><para>GET_LIST_ENTRY macro</para></briefdescription>
            <location file="test.h" line="10"/>
          </memberdef>
          <memberdef kind="define" prot="public">
            <name>SELECT_INT_DEFAULT</name>
            <initializer>(value, default)</initializer>
            <briefdescription><para>SELECT_INT_DEFAULT macro</para></briefdescription>
            <location file="test.h" line="15"/>
          </memberdef>
          <memberdef kind="define" prot="public">
            <name>NOT_ALLOWED_MACRO</name>
            <initializer></initializer>
            <briefdescription><para>This should be filtered out</para></briefdescription>
            <location file="test.h" line="20"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_macros(xml)
      macro_names = Enum.map(result, & &1.name)
      assert :ATOM_STR in macro_names
      assert :GET_LIST_ENTRY in macro_names
      assert :SELECT_INT_DEFAULT in macro_names
      refute :NOT_ALLOWED_MACRO in macro_names
    end

    test "handles macros without descriptions" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="define" prot="public">
            <name>ATOM_STR</name>
            <initializer>(x)</initializer>
            <location file="test.h" line="5"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_macros(xml)

      assert length(result) == 1
      macro = List.first(result)
      assert macro.name == :ATOM_STR
      assert is_binary(macro.doc)
    end
  end

  describe "extract_typedefs/1" do
    test "parses typedef XML correctly" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="typedef" prot="public">
            <name>CustomType</name>
            <type>struct SomeStruct</type>
            <briefdescription><para>Custom type definition</para></briefdescription>
            <location file="test.h" line="20"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_typedefs(xml)

      assert length(result) == 1
      typedef = List.first(result)
      assert typedef.name == :CustomType
      assert typedef.type == :type
      assert String.contains?(typedef.doc, "Custom type definition")
    end

    test "handles typedefs without descriptions" do
      xml = """
      <doxygen>
        <compounddef kind="file">
          <memberdef kind="typedef" prot="public">
            <name>MinimalType</name>
            <type>int</type>
            <location file="test.h" line="25"/>
          </memberdef>
        </compounddef>
      </doxygen>
      """

      result = ParseFunctions.extract_typedefs(xml)

      assert length(result) == 1
      typedef = List.first(result)
      assert typedef.name == :MinimalType
      assert is_binary(typedef.doc)
    end
  end

  describe "error handling" do
    test "handles empty XML gracefully" do
      xml = "<doxygen></doxygen>"

      assert ParseFunctions.extract_functions(xml) == []
      assert ParseFunctions.extract_enums(xml) == []
      assert ParseFunctions.extract_macros(xml) == []
      assert ParseFunctions.extract_typedefs(xml) == []
    end

    test "fails with ParseError on malformed XML" do
      malformed_xml = "<invalid>xml</broken>"

      assert_raise DoxygenEx.ParseError, fn -> ParseFunctions.extract_functions(malformed_xml) end
      assert_raise DoxygenEx.ParseError, fn -> ParseFunctions.extract_enums(malformed_xml) end
      assert_raise DoxygenEx.ParseError, fn -> ParseFunctions.extract_macros(malformed_xml) end
      assert_raise DoxygenEx.ParseError, fn -> ParseFunctions.extract_typedefs(malformed_xml) end
    end
  end
end
