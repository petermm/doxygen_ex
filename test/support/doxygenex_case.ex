defmodule DoxygenExCase do
  @moduledoc """
  Test support module for DoxygenEx tests.
  Provides utilities for creating test fixtures and temporary directories.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      import DoxygenExCase
      alias DoxygenEx.Parser
      alias DoxygenEx.ParseFunctions
      alias DoxygenEx.ParseStructs
    end
  end

  def create_temp_xml_dir(files \\ []) do
    dir =
      System.tmp_dir!()
      |> Path.join("doxygenex_test_#{System.unique_integer([:positive, :monotonic])}")

    File.mkdir_p!(dir)

    Enum.each(files, fn {filename, content} ->
      File.write!(Path.join(dir, filename), content)
    end)

    dir
  end

  def cleanup_temp_dir(dir) do
    File.rm_rf!(dir)
  end

  def sample_function_xml do
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <doxygen>
      <compounddef kind="file">
        <compoundname>sample.c</compoundname>
        <memberdef kind="function" prot="public">
          <name>sample_function</name>
          <type>int</type>
          <definition>int sample_function</definition>
          <argsstring>(Context *ctx, int arg1, char *arg2)</argsstring>
          <briefdescription>
            <para>Sample function for testing</para>
          </briefdescription>
          <detaileddescription>
            <para>This is a detailed description of the sample function.</para>
            <parameterlist kind="param">
              <parameteritem>
                <parameternamelist><parametername>ctx</parametername></parameternamelist>
                <parameterdescription><para>The context parameter</para></parameterdescription>
              </parameteritem>
              <parameteritem>
                <parameternamelist><parametername>arg1</parametername></parameternamelist>
                <parameterdescription><para>First integer argument</para></parameterdescription>
              </parameteritem>
              <parameteritem>
                <parameternamelist><parametername>arg2</parametername></parameternamelist>
                <parameterdescription><para>String argument</para></parameterdescription>
              </parameteritem>
            </parameterlist>
            <simplesect kind="return">
              <para>Returns 0 on success, -1 on error</para>
            </simplesect>
          </detaileddescription>
          <location file="sample.c" line="42"/>
          <param><type>Context *</type><declname>ctx</declname></param>
          <param><type>int</type><declname>arg1</declname></param>
          <param><type>char *</type><declname>arg2</declname></param>
        </memberdef>
      </compounddef>
    </doxygen>
    """
  end

  def sample_struct_xml do
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <doxygen>
      <compounddef kind="struct">
        <compoundname>SampleStruct</compoundname>
        <briefdescription>
          <para>Sample struct for testing</para>
        </briefdescription>
        <detaileddescription>
          <para>Detailed description of the sample struct.</para>
        </detaileddescription>
        <memberdef kind="variable" prot="public">
          <name>id</name>
          <type>int</type>
          <briefdescription><para>Unique identifier</para></briefdescription>
        </memberdef>
        <memberdef kind="variable" prot="public">
          <name>name</name>
          <type>char *</type>
          <briefdescription><para>Name string</para></briefdescription>
        </memberdef>
        <location file="sample.h" line="10"/>
      </compounddef>
    </doxygen>
    """
  end

  def sample_enum_xml do
    """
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
    """
  end

  def sample_macro_xml do
    """
    <memberdef kind="define" prot="public">
      <name>ATOM_STR</name>
      <initializer>(x)</initializer>
      <briefdescription><para>Allowed macro</para></briefdescription>
      <location file="test.h" line="5"/>
    </memberdef>
    """
  end

  def complete_module_xml do
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <doxygen>
      <compounddef kind="file">
        <compoundname>complete_module.c</compoundname>
        <memberdef kind="function" prot="public">
          <name>module_function</name>
          <type>void</type>
          <definition>void module_function</definition>
          <argsstring>()</argsstring>
          <briefdescription><para>Module function</para></briefdescription>
          <location file="complete_module.c" line="10"/>
        </memberdef>
        <memberdef kind="enum" prot="public">
          <name>ModuleEnum</name>
          <briefdescription><para>Module enum</para></briefdescription>
          <enumvalue>
            <name>ENUM_VALUE</name>
            <briefdescription><para>Enum value</para></briefdescription>
          </enumvalue>
          <location file="complete_module.h" line="20"/>
        </memberdef>
        <memberdef kind="define" prot="public">
          <name>ATOM_STR</name>
          <initializer>(x)</initializer>
          <briefdescription><para>Module macro</para></briefdescription>
          <location file="complete_module.h" line="30"/>
        </memberdef>
      </compounddef>
    </doxygen>
    """
  end
end
