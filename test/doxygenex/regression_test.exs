defmodule DoxygenEx.RegressionTest do
  use ExUnit.Case
  use DoxygenExCase

  alias DoxygenEx.{Config, DocBuilder, XmlProcessor}

  setup do
    previous =
      for key <- [:exdoc, :allowed_macros, :xml_dir, :use_optimized_parsing],
          do: {key, Application.fetch_env(:doxygen_ex, key)}

    on_exit(fn ->
      for {key, value} <- previous do
        case value do
          {:ok, value} -> Application.put_env(:doxygen_ex, key, value)
          :error -> Application.delete_env(:doxygen_ex, key)
        end
      end
    end)

    :ok
  end

  test "custom project settings reach generated pages and source links" do
    Application.put_env(:doxygen_ex, :exdoc,
      project: "Custom C API",
      version: "2.0",
      main: "sample",
      source_url: "https://github.com/example/c-api",
      source_ref: "v2.0",
      groups_for_modules: [Examples: ~r/^sample$/]
    )

    dir = create_temp_xml_dir([{"sample_8c.xml", sample_function_xml()}])
    output = Path.join(dir, "html")
    on_exit(fn -> cleanup_temp_dir(dir) end)

    assert DoxygenEx.convert(dir, output) == :ok
    html = File.read!(Path.join(output, "sample.html"))
    assert html =~ "Custom C API"
    assert html =~ "v2.0"
    assert html =~ "https://github.com/example/c-api/blob/v2.0/sample.c#L42"
    assert File.read!(Path.join(output, "index.html")) =~ "sample.html"
    [sidebar] = Path.wildcard(Path.join(output, "dist/sidebar_items-*.js"))
    assert File.read!(sidebar) =~ "Examples"
  end

  test "absolute source files use a configurable repository root" do
    Application.put_env(:doxygen_ex, :exdoc,
      source_url: "https://github.com/example/c-api/",
      source_ref: "release",
      source_root: "/projects/c-api"
    )

    assert ParseStructs.build_source_url(%{file: "/projects/c-api/include/api.h", line: 8}) ==
             "https://github.com/example/c-api/blob/release/include/api.h#L8"

    assert ParseStructs.build_source_url(%{file: "include/api.h", line: 8}) ==
             "https://github.com/example/c-api/blob/release/include/api.h#L8"

    assert ParseStructs.build_source_url(%{file: "", line: 0}) == nil

    Application.put_env(:doxygen_ex, :exdoc, source_url: "")
    assert ParseStructs.build_source_url(%{file: "sample.c", line: 8}) == nil
  end

  test "old sidebar assets cannot override the current generated module list" do
    dir = create_temp_xml_dir([{"sample_8c.xml", sample_function_xml()}])
    output = Path.join(dir, "html")
    dist = Path.join(output, "dist")
    File.mkdir_p!(dist)
    File.write!(Path.join(dist, "sidebar_items-00000000.js"), ~s(sidebarNodes={"modules":[]}))
    File.write!(Path.join(dist, "custom.js"), "custom asset")
    on_exit(fn -> cleanup_temp_dir(dir) end)

    assert DoxygenEx.convert(dir, output) == :ok
    html = File.read!(Path.join(output, "sample.html"))
    [_, sidebar_path] = Regex.run(~r/src="(dist\/sidebar_items-[^"]+)"/, html)
    assert File.read!(Path.join(output, sidebar_path)) =~ "sample_function"
    assert File.read!(Path.join(dist, "custom.js")) == "custom asset"
  end

  test "source filenames containing index and enum are not accidentally excluded" do
    assert Config.is_source_file?("indexer_8c.xml")
    assert Config.is_source_file?("enum_helpers_8h.xml")
    refute Config.is_source_file?("index.xml")
  end

  test "struct compounds also parse when optimized parsing is disabled" do
    Application.put_env(:doxygen_ex, :use_optimized_parsing, false)

    assert [{"SampleStruct", [struct]}] =
             Parser.parse_xml_content(sample_struct_xml(), "struct_sample.xml")

    assert struct.name == :SampleStruct
    assert struct.type == :type
  end

  test "struct IDs without an underscore are included without misclassifying source files" do
    struct_xml = String.replace(sample_struct_xml(), "SampleStruct", "diy_fp")
    function_xml = String.replace(sample_function_xml(), "sample.c", "structure.c")

    dir =
      create_temp_xml_dir([{"structdiy__fp.xml", struct_xml}, {"structure_8c.xml", function_xml}])

    on_exit(fn -> cleanup_temp_dir(dir) end)

    assert Config.is_source_file?("structdiy__fp.xml")
    assert Config.is_struct_file?("structdiy__fp.xml")
    refute Config.is_struct_file?("structure_8c.xml")

    modules = Map.new(Parser.parse_xml_directory(dir))
    assert Enum.any?(modules["sample"], &(&1.name == :diy_fp and &1.type == :type))

    assert Enum.any?(
             modules["structure"],
             &(&1.name == :sample_function and &1.type == :function)
           )

    assert Parser.get_type_link_target("diy_fp", "structdiy__fp") == "sample.html#diy_fp"
  end

  test "all macros are included by default and sparse source listings use lineno" do
    Application.delete_env(:doxygen_ex, :allowed_macros)

    xml = """
    <doxygen><compounddef kind="file">
      <programlisting>
        <codeline lineno="50"><highlight>#define CUSTOM_MACRO 42</highlight></codeline>
        <codeline lineno="100"><highlight>int f(void) {</highlight></codeline>
        <codeline lineno="101"><highlight>return CUSTOM_MACRO;</highlight></codeline>
        <codeline lineno="102"><highlight>}</highlight></codeline>
      </programlisting>
      <memberdef kind="define" prot="public"><name>CUSTOM_MACRO</name>
        <location file="sample.c" line="50"/>
      </memberdef>
      <memberdef kind="function" prot="public"><name>f</name><type>int</type><argsstring>(void)</argsstring>
        <location file="sample.c" line="100" bodystart="100" bodyend="102"/>
      </memberdef>
    </compounddef></doxygen>
    """

    items = XmlProcessor.extract_all_elements(xml)
    assert Enum.find(items, &(&1.name == :CUSTOM_MACRO)).doc =~ "#define CUSTOM_MACRO 42"
    assert Enum.find(items, &(&1.name == :f)).doc =~ "return CUSTOM_MACRO;"
    Application.put_env(:doxygen_ex, :allowed_macros, [])
    assert Enum.map(XmlProcessor.extract_all_elements(xml), & &1.name) == [:f]
  end

  test "repeated conversions refresh type mappings when XML in the same directory changes" do
    xml = """
    <doxygen><compounddef kind="file"><compoundname>first.h</compoundname>
      <memberdef kind="typedef" prot="public"><name>MyType</name><type>int</type></memberdef>
    </compounddef></doxygen>
    """

    dir = create_temp_xml_dir([{"first_8h.xml", xml}])
    on_exit(fn -> cleanup_temp_dir(dir) end)
    Parser.parse_xml_directory(dir)
    assert Parser.get_cached_type_mapping()["MyType"] == "first"

    File.rm!(Path.join(dir, "first_8h.xml"))
    File.write!(Path.join(dir, "second_8h.xml"), String.replace(xml, "first.h", "second.h"))
    Parser.parse_xml_directory(dir)
    assert Parser.get_cached_type_mapping()["MyType"] == "second"
  end

  test "missing brief descriptions use the fallback summary" do
    assert DocBuilder.build_doc_structure(nil, nil, [], "Fallback summary") == "Fallback summary"
    assert DocBuilder.build_doc_structure(nil, nil) == "No description available"
  end

  test "CLI rejects unknown flags, positional arguments, and missing XML directories" do
    for args <- [["--outpt-dir", "wrong"], ["unexpected"], ["--xml-dir"]] do
      assert_raise Mix.Error, ~r/Invalid arguments/, fn -> Mix.Tasks.DoxygenEx.run(args) end
    end

    missing = Path.join(System.tmp_dir!(), "missing-xml-#{System.unique_integer([:positive])}")

    assert_raise Mix.Error, ~r/XML directory does not exist/, fn ->
      Mix.Tasks.DoxygenEx.run(["--xml-dir", missing])
    end
  end

  test "preserves document order for C pointer types and inline computeroutput tags" do
    xml = """
    <doxygen>
      <compounddef kind="file"><compoundname>erl_nif.h</compoundname>
        <memberdef kind="function" prot="public">
          <name>enif_release_resource</name>
          <type>struct <ref refid="struct_monitor" kindref="compound">Monitor</ref> *</type>
          <argsstring>(Context *ctx)</argsstring>
          <briefdescription><para>Release a resource</para></briefdescription>
          <detaileddescription>
            <para>A call to <computeroutput>enif_release_resource</computeroutput> will decrement the count.</para>
            <para>See <ref refid="struct_monitor" kindref="compound">Monitor</ref> for details.</para>
            <parameterlist kind="param">
              <parameteritem>
                <parameternamelist><parametername>ctx</parametername></parameternamelist>
                <parameterdescription><para>the <computeroutput>Context</computeroutput> pointer</para></parameterdescription>
              </parameteritem>
              <parameteritem>
                <parameternamelist><parametername>mon</parametername></parameternamelist>
                <parameterdescription><para>the monitor pointer</para></parameterdescription>
              </parameteritem>
              <parameteritem>
                <parameternamelist><parametername>argv</parametername></parameternamelist>
                <parameterdescription><para>argument array</para></parameterdescription>
              </parameteritem>
            </parameterlist>
            <simplesect kind="return"><para>pointer to the new monitor</para></simplesect>
          </detaileddescription>
          <param>
            <type><ref refid="struct_context" kindref="compound">Context</ref> *</type>
            <declname>ctx</declname>
          </param>
          <param>
            <type>struct <ref refid="struct_monitor" kindref="compound">Monitor</ref> *</type>
            <declname>mon</declname>
          </param>
          <param>
            <type><ref refid="term__typedef_8h" kindref="compound">term</ref></type>
            <declname>argv</declname>
            <array>[]</array>
          </param>
          <location file="erl_nif.h" line="10"/>
        </memberdef>
      </compounddef>
    </doxygen>
    """

    [func] = XmlProcessor.extract_all_elements(xml)
    assert func.signature =~ "struct Monitor * enif_release_resource"
    assert func.doc =~ "`enif_release_resource`"
    refute func.doc =~ "\\`enif_release_resource\\`"
    assert func.doc =~ "`Monitor`"
    refute func.doc =~ "\\`Monitor\\`"
    assert func.doc =~ "- `ctx` ([Context](" and func.doc =~ " *)"
    assert func.doc =~ "- `mon` (struct [Monitor](" and func.doc =~ " *)"
    assert func.doc =~ "- `argv` ([term](" and func.doc =~ "[]) - argument array"
    assert func.doc =~ "**Returns:** pointer to the new monitor"
    assert func.doc =~ "`Context`"
  end

  test "struct signatures omit markdown links and struct members keep C types and closed backticks" do
    xml = """
    <doxygen>
      <compounddef kind="struct">
        <compoundname>MonitorStruct</compoundname>
        <briefdescription><para>Monitor wrapper</para></briefdescription>
        <memberdef kind="variable" prot="public">
          <name>ctx</name>
          <type><ref refid="struct_context" kindref="compound">Context</ref> *</type>
          <briefdescription><para>Owning context</para></briefdescription>
        </memberdef>
        <memberdef kind="variable" prot="public">
          <name>count</name>
          <type>uint64_t</type>
          <briefdescription><para>Reference count</para></briefdescription>
        </memberdef>
        <location file="context.h" line="20"/>
      </compounddef>
    </doxygen>
    """

    [struct] = XmlProcessor.extract_structs(SweetXml.parse(xml))
    refute struct.signature =~ "]("
    assert struct.signature == "%MonitorStruct{ctx: Context *, count: uint64_t}"
    assert struct.doc =~ "(`uint64_t`) - Reference count"
    refute struct.doc =~ "term()"
    assert struct.doc =~ "- `ctx` ([Context]("
  end

  test "skips header programlisting extraction when bodyfile differs from file" do
    xml = """
    <doxygen>
      <compounddef kind="file"><compoundname>context.h</compoundname>
        <programlisting>
          <codeline lineno="10"><highlight class="normal">enum Flags { Running = 4, Ready = 8 };</highlight></codeline>
        </programlisting>
        <memberdef kind="function" prot="public">
          <name>context_new</name>
          <type>Context *</type>
          <argsstring>(GlobalContext *glb)</argsstring>
          <briefdescription><para>Create a context</para></briefdescription>
          <location file="context.h" line="25" bodyfile="context.c" bodystart="10" bodyend="10"/>
          <param><type>GlobalContext *</type><declname>glb</declname></param>
        </memberdef>
      </compounddef>
    </doxygen>
    """

    [func] = XmlProcessor.extract_all_elements(xml)
    refute func.doc =~ "Running = 4"
  end

  test "formats parameterized and multiline macros concisely while preserving initializer refs" do
    Application.delete_env(:doxygen_ex, :allowed_macros)

    xml = """
    <doxygen>
      <compounddef kind="file"><compoundname>otp_crypto.c</compoundname>
        <memberdef kind="define" prot="public">
          <name>DEFINE_DO_HASH</name>
          <param><defname>ALGORITHM</defname></param>
          <param><defname>SUFFIX</defname></param>
          <initializer>static bool do_##ALGORITHM##_hash(<ref refid="term_8h" kindref="member">term</ref> data, unsigned char *dst) \\
    { \\
        <ref refid="interop_8h" kindref="member">InteropFunctionResult</ref> res = <ref refid="interop_8h" kindref="member">interop_chardata_fold</ref>(data); \\
        return res == InteropOk; \\
    }</initializer>
          <location file="otp_crypto.c" line="120"/>
        </memberdef>
        <memberdef kind="define" prot="public">
          <name>MAX_MD_SIZE</name>
          <initializer>64</initializer>
          <location file="otp_crypto.c" line="50"/>
        </memberdef>
      </compounddef>
    </doxygen>
    """

    macros = XmlProcessor.extract_all_elements(xml)
    do_hash = Enum.find(macros, &(&1.name == :DEFINE_DO_HASH))
    max_md = Enum.find(macros, &(&1.name == :MAX_MD_SIZE))

    assert do_hash.signature == "#define DEFINE_DO_HASH(ALGORITHM, SUFFIX)"
    assert do_hash.doc =~ "```c"
    assert do_hash.doc =~ "#define DEFINE_DO_HASH(ALGORITHM, SUFFIX)"
    assert do_hash.doc =~ "do_##ALGORITHM##_hash(term data"
    assert do_hash.doc =~ "InteropFunctionResult res = interop_chardata_fold(data)"
    assert max_md.signature == "#define MAX_MD_SIZE 64"
  end

  test "normalizes enum initializers and omits trailing dash for undocumented enumerators" do
    xml = """
    <doxygen>
      <compounddef kind="file"><compoundname>otp_crypto.c</compoundname>
        <memberdef kind="enum" prot="public">
          <name>crypto_algorithm</name>
          <enumvalue>
            <name>CryptoInvalidAlgorithm</name>
            <initializer>= 0</initializer>
          </enumvalue>
          <enumvalue>
            <name>CryptoMd5</name>
          </enumvalue>
          <enumvalue>
            <name>CryptoSha256</name>
            <briefdescription><para>SHA-256</para></briefdescription>
          </enumvalue>
          <location file="otp_crypto.c" line="97"/>
        </memberdef>
      </compounddef>
    </doxygen>
    """

    [enum] = XmlProcessor.extract_all_elements(xml)
    assert enum.doc =~ "- `CryptoInvalidAlgorithm = 0`\n"
    refute enum.doc =~ "= ="
    assert enum.doc =~ "- `CryptoMd5`\n"
    refute enum.doc =~ "`CryptoMd5` -"
    assert enum.doc =~ "- `CryptoSha256` - SHA-256"
  end
end
