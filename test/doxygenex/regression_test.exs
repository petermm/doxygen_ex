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

  test "collaboration graphs preserve direction, repeated fields and cycles without using labels as IDs" do
    xml = """
    <doxygen><compounddef kind="struct" id="struct_root">
      <compoundname>Root</compoundname>
      <collaborationgraph>
        <node id="12"><label>Node &quot;A&quot;</label><childnode refid="12"/></node>
        <node id="1"><label>Root</label><link refid="struct_root"/>
          <childnode refid="12"><edgelabel>first</edgelabel><edgelabel>last</edgelabel></childnode>
          <childnode refid="27"><edgelabel>a|b</edgelabel></childnode>
        </node>
        <node id="27"><label>Node &quot;A&quot;</label></node>
      </collaborationgraph>
    </compounddef></doxygen>
    """

    graph = ParseStructs.parse_struct_content(xml, "struct_root.xml").mermaid
    assert graph =~ "flowchart LR\n"
    assert graph =~ ~s(n1["Node #34;A#34;"])
    assert graph =~ ~s(n3["Node #34;A#34;"])
    assert graph =~ ~s(n2 -->|"first, last"| n1)
    assert graph =~ ~s(n2 -->|"a#124;b"| n3)
    assert graph =~ "n1 --> n1"
    assert graph =~ "style n2 "
  end

  test "--mermaid links only structs with graphs and a default rebuild removes generated diagrams" do
    xml = """
    <doxygen><compounddef kind="struct">
      <compoundname>Root</compoundname>
      <collaborationgraph>
        <node id="1"><label>Root</label><childnode refid="2"/></node>
        <node id="2"><label>Leaf</label></node>
      </collaborationgraph>
      <location file="sample.h" line="10"/>
    </compounddef></doxygen>
    """

    leaf = """
    <doxygen><compounddef kind="struct">
      <compoundname>Leaf</compoundname><location file="sample.h" line="20"/>
    </compounddef></doxygen>
    """

    dir = create_temp_xml_dir([{"struct_root.xml", xml}, {"struct_leaf.xml", leaf}])
    on_exit(fn -> cleanup_temp_dir(dir) end)
    output = Path.join(dir, "html")
    html = Path.join(output, "sample.html")
    diagram = Path.join(output, "diagrams/sample.Root.mmd")

    Mix.Tasks.DoxygenEx.run(["-x", dir, "-o", output, "--mermaid"])
    assert File.read!(html) =~ ~s(href="diagrams/sample.Root.mmd")
    assert Path.wildcard(Path.join(output, "diagrams/*.mmd")) == [diagram]

    assert File.read!(diagram) ==
             ParseStructs.parse_struct_file(Path.join(dir, "struct_root.xml")).mermaid

    assert ParseStructs.parse_struct_file(Path.join(dir, "struct_leaf.xml")).mermaid == nil

    assert :ok = DoxygenEx.convert(dir, output)
    refute File.exists?(diagram)
    refute File.read!(html) =~ ".mmd"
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

    dir =
      create_temp_xml_dir([
        {"context_8h.xml",
         "<doxygen><compounddef kind=\"file\" id=\"context_8h\"><compoundname>context.h</compoundname><innerclass refid=\"struct_context\">Context</innerclass></compounddef></doxygen>"},
        {"monitor_8h.xml",
         "<doxygen><compounddef kind=\"file\" id=\"monitor_8h\"><compoundname>monitor.h</compoundname><innerclass refid=\"struct_monitor\">Monitor</innerclass></compounddef></doxygen>"},
        {"term_8h.xml",
         "<doxygen><compounddef kind=\"file\" id=\"term_8h\"><compoundname>term.h</compoundname><memberdef kind=\"typedef\" id=\"term__typedef_8h\" prot=\"public\"><name>term</name><type>uint32_t</type></memberdef></compounddef></doxygen>"}
      ])

    Application.put_env(:doxygen_ex, :xml_dir, dir)
    on_exit(fn -> cleanup_temp_dir(dir) end)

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
    dir =
      create_temp_xml_dir([
        {"context_8h.xml",
         "<doxygen><compounddef kind=\"file\" id=\"context_8h\"><compoundname>context.h</compoundname><innerclass refid=\"struct_context\">Context</innerclass></compounddef></doxygen>"}
      ])

    Application.put_env(:doxygen_ex, :xml_dir, dir)
    on_exit(fn -> cleanup_temp_dir(dir) end)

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

  test "resolves function, macro, enum value, and struct field refs by refid with plain-text fallback" do
    xml = """
    <doxygen>
      <compounddef kind="file" id="api_8h">
        <compoundname>api.h</compoundname>
        <memberdef kind="function" id="api_8h_1func" prot="public">
          <name>init_ctx</name>
          <type>int</type>
          <argsstring>(int a, int b)</argsstring>
          <briefdescription><para>Initialize context</para></briefdescription>
          <param><type>int</type><declname>a</declname></param>
          <param><type>int</type><declname>b</declname></param>
          <location file="api.h" line="10"/>
        </memberdef>
        <memberdef kind="define" id="api_8h_1macro" prot="public">
          <name>MAX_VAL</name>
          <param><defname>a</defname></param>
          <param><defname>b</defname></param>
          <initializer>((a) &gt; (b) ? (a) : (b))</initializer>
          <location file="api.h" line="20"/>
        </memberdef>
        <memberdef kind="enum" id="api_8h_1enum" prot="public">
          <name>Status</name>
          <enumvalue id="api_8h_1status_ok">
            <name>STATUS_OK</name>
            <initializer>= 0</initializer>
          </enumvalue>
          <location file="api.h" line="30"/>
        </memberdef>
        <memberdef kind="function" id="api_8h_1caller" prot="public">
          <name>use_api</name>
          <type>void</type>
          <argsstring>(void)</argsstring>
          <briefdescription>
            <para>Calls <ref refid="api_8h_1func" kindref="member">init_ctx</ref>, <ref refid="api_8h_1macro" kindref="member">MAX_VAL</ref>, <ref refid="api_8h_1status_ok" kindref="member">STATUS_OK</ref>, <ref refid="struct_box_1field_x" kindref="member">Box.x</ref>, and <ref refid="nonexistent_1sym" kindref="member">unknown_sym</ref>.</para>
          </briefdescription>
          <location file="api.h" line="40"/>
        </memberdef>
        <innerclass refid="union_foo" prot="public">foo_union</innerclass>
      </compounddef>
    </doxygen>
    """

    struct_xml = """
    <doxygen>
      <compounddef kind="struct" id="struct_box">
        <compoundname>Box</compoundname>
        <memberdef kind="variable" id="struct_box_1field_x" prot="public">
          <name>x</name>
          <type>int</type>
        </memberdef>
        <location file="api.h" line="5"/>
      </compounddef>
    </doxygen>
    """

    union_xml = """
    <doxygen>
      <compounddef kind="union" id="union_foo">
        <compoundname>foo_union</compoundname>
        <location file="api.h" line="6"/>
      </compounddef>
    </doxygen>
    """

    dir =
      create_temp_xml_dir([
        {"api_8h.xml", xml},
        {"struct_box.xml", struct_xml},
        {"union_foo.xml", union_xml}
      ])

    on_exit(fn -> cleanup_temp_dir(dir) end)

    [{"api", items}] = Parser.parse_xml_directory(dir)
    caller = Enum.find(items, &(&1.name == :use_api))

    assert caller.doc =~ "[init_ctx](api.html#init_ctx/2)"
    assert caller.doc =~ "[MAX_VAL](api.html#MAX_VAL/2)"
    assert caller.doc =~ "[STATUS_OK](api.html#Status)"
    assert caller.doc =~ "[Box.x](api.html#Box)"
    assert caller.doc =~ "unknown_sym"
    refute caller.doc =~ "unknown_sym.html"
    assert Parser.get_type_link_target("unknown_sym", "nonexistent_1sym") == nil
    assert Parser.get_type_link_target("foo_union", "union_foo") == nil
  end

  test "concurrent conversions stay isolated per process without cache bleed" do
    make_xml = fn mod_name, fn_name ->
      """
      <doxygen><compounddef kind="file" id="#{mod_name}_8h"><compoundname>#{mod_name}.h</compoundname>
        <memberdef kind="typedef" id="#{mod_name}_8h_1t" prot="public"><name>SharedType</name><type>int</type><location file="#{mod_name}.h" line="1"/></memberdef>
        <memberdef kind="function" id="#{mod_name}_8h_1f" prot="public">
          <name>#{fn_name}</name><type>SharedType</type><argsstring>(void)</argsstring>
          <briefdescription><para>Uses <ref refid="#{mod_name}_8h_1t" kindref="member">SharedType</ref>.</para></briefdescription>
          <location file="#{mod_name}.h" line="2"/>
        </memberdef>
      </compounddef></doxygen>
      """
    end

    dir1 = create_temp_xml_dir([{"alpha_8h.xml", make_xml.("alpha", "alpha_fn")}])
    dir2 = create_temp_xml_dir([{"beta_8h.xml", make_xml.("beta", "beta_fn")}])
    out1 = Path.join(dir1, "html")
    out2 = Path.join(dir2, "html")

    on_exit(fn ->
      cleanup_temp_dir(dir1)
      cleanup_temp_dir(dir2)
    end)

    tasks = [
      Task.async(fn -> DoxygenEx.convert(dir1, out1) end),
      Task.async(fn -> DoxygenEx.convert(dir2, out2) end)
    ]

    assert [:ok, :ok] == Task.await_many(tasks, 15_000)

    alpha_html = File.read!(Path.join(out1, "alpha.html"))
    beta_html = File.read!(Path.join(out2, "beta.html"))

    assert alpha_html =~ "href=\"alpha.html#SharedType\""
    refute alpha_html =~ "beta.html"
    assert beta_html =~ "href=\"beta.html#SharedType\""
    refute beta_html =~ "alpha.html"
  end

  test "fails fast with ParseError and Mix.Error when any XML file is malformed" do
    dir =
      create_temp_xml_dir([
        {"valid_8c.xml", sample_function_xml()},
        {"broken_8c.xml", "<invalid>xml</broken>"}
      ])

    struct_dir =
      create_temp_xml_dir([
        {"valid_8c.xml", sample_function_xml()},
        {"struct_broken.xml", "<broken><unclosed>"}
      ])

    out = Path.join(dir, "html")
    struct_out = Path.join(struct_dir, "html")

    on_exit(fn ->
      cleanup_temp_dir(dir)
      cleanup_temp_dir(struct_dir)
    end)

    assert_raise DoxygenEx.ParseError, ~r/broken_8c\.xml/, fn ->
      DoxygenEx.convert(dir, out)
    end

    assert_raise Mix.Error, ~r/broken_8c\.xml/, fn ->
      Mix.Tasks.DoxygenEx.run(["--xml-dir", dir, "--output-dir", out])
    end

    assert_raise DoxygenEx.ParseError, ~r/struct_broken\.xml/, fn ->
      DoxygenEx.convert(struct_dir, struct_out)
    end
  end

  test "counts parameters accurately for nested C function pointers and macros" do
    assert ParseStructs.count_params("int reg(void (*cb)(int, int), int n)") == 2
    assert ParseStructs.count_params("int (*get_cb(int a, int b))(int, long)") == 2

    assert ParseStructs.count_params(
             "void foo(int (*cb)(void (*inner)(int, int), char), void *ctx, int flag)"
           ) == 3

    assert ParseStructs.count_params("#define MASK (1 << 3)") == 0
    assert ParseStructs.count_params("#define MAX(a, b)") == 2
    assert ParseStructs.count_params("#define CALL_CB(cb, ctx)") == 2
    assert ParseStructs.count_params("#define EMPTY()") == 0
  end

  test "deduplicates header/source functions, struct/typedef pairs, and enum/typedef pairs" do
    header_xml = """
    <doxygen><compounddef kind="file" id="item_8h"><compoundname>item.h</compoundname>
      <memberdef kind="function" id="item_8h_1f" prot="public">
        <name>make_item</name><type>int</type><argsstring>(int)</argsstring>
        <briefdescription><para>Header decl</para></briefdescription>
        <param><type>int</type></param>
        <location file="item.h" line="5"/>
      </memberdef>
      <memberdef kind="typedef" id="item_8h_1td" prot="public">
        <name>diy_fp</name><type>struct diy_fp</type>
        <location file="item.h" line="10"/>
      </memberdef>
      <memberdef kind="enum" id="item_8h_1en" prot="public">
        <name>color</name>
        <enumvalue><name>RED</name></enumvalue>
        <location file="item.h" line="15"/>
      </memberdef>
      <memberdef kind="typedef" id="item_8h_1ten" prot="public">
        <name>color</name><type>enum color</type>
        <location file="item.h" line="16"/>
      </memberdef>
    </compounddef></doxygen>
    """

    source_xml = """
    <doxygen><compounddef kind="file" id="item_8c"><compoundname>item.c</compoundname>
      <memberdef kind="function" id="item_8c_1f" prot="public">
        <name>make_item</name><type>int</type><argsstring>(int count)</argsstring>
        <briefdescription><para>Source impl</para></briefdescription>
        <param><type>int</type><declname>count</declname></param>
        <location file="item.c" line="20"/>
      </memberdef>
    </compounddef></doxygen>
    """

    struct_xml =
      String.replace(sample_struct_xml(), "SampleStruct", "diy_fp")
      |> String.replace("sample.h", "item.h")

    dir =
      create_temp_xml_dir([
        {"item_8h.xml", header_xml},
        {"item_8c.xml", source_xml},
        {"structdiy__fp.xml", struct_xml}
      ])

    on_exit(fn -> cleanup_temp_dir(dir) end)

    modules = Parser.parse_xml_directory(dir)
    [node] = ParseStructs.build_module_node(modules, %{})

    doc_ids =
      node.docs_groups
      |> Enum.flat_map(& &1.docs)
      |> Enum.map(& &1.id)

    assert length(doc_ids) == length(Enum.uniq(doc_ids))
    assert Enum.count(doc_ids, &(&1 == "make_item/1")) == 1
    assert Enum.count(doc_ids, &(&1 == "diy_fp")) == 1
    assert Enum.count(doc_ids, &(&1 == "color")) == 1

    diy_node =
      node.docs_groups
      |> Enum.flat_map(& &1.docs)
      |> Enum.find(&(&1.id == "diy_fp"))

    assert String.starts_with?(diy_node.signature, "%diy_fp{")
  end

  test "disambiguates colliding subdirectory basenames while preserving header/source merges" do
    file_xml = fn path, fn_name ->
      name = Path.basename(path)

      "<doxygen><compounddef kind=\"file\" id=\"#{fn_name}\"><compoundname>#{name}</compoundname><memberdef kind=\"function\" prot=\"public\"><name>#{fn_name}</name><type>void</type><argsstring>(void)</argsstring><location file=\"#{path}\" line=\"1\"/></memberdef><location file=\"#{path}\"/></compounddef></doxygen>"
    end

    dir =
      create_temp_xml_dir([
        {"a_2utils_8c.xml", file_xml.("src/a/utils.c", "utils_a_fn")},
        {"b_2utils_8c.xml", file_xml.("src/b/utils.c", "utils_b_fn")},
        {"foo_8h.xml", file_xml.("include/foo.h", "foo_h_fn")},
        {"foo_8c.xml", file_xml.("src/foo.c", "foo_c_fn")}
      ])

    on_exit(fn -> cleanup_temp_dir(dir) end)

    modules = Map.new(Parser.parse_xml_directory(dir))

    assert Map.has_key?(modules, "a_utils")
    assert Map.has_key?(modules, "b_utils")
    assert Map.has_key?(modules, "foo")
    assert Enum.any?(modules["a_utils"], &(&1.name == :utils_a_fn))
    assert Enum.any?(modules["b_utils"], &(&1.name == :utils_b_fn))
    assert Enum.map(modules["foo"], & &1.name) |> Enum.sort() == [:foo_c_fn, :foo_h_fn]
  end

  test "fails on empty XML directory only when fail_on_empty is enabled" do
    empty_dir = create_temp_xml_dir([])
    out = Path.join(empty_dir, "html")
    on_exit(fn -> cleanup_temp_dir(empty_dir) end)

    assert DoxygenEx.convert(empty_dir, out) == :ok

    assert_raise DoxygenEx.ParseError, ~r/#{Regex.escape(empty_dir)}/, fn ->
      DoxygenEx.convert(empty_dir, out, fail_on_empty: true)
    end

    assert_raise Mix.Error, ~r/No documentable C modules found/, fn ->
      Mix.Tasks.DoxygenEx.run(["--xml-dir", empty_dir, "--output-dir", out, "--fail-on-empty"])
    end
  end
end
