defmodule DoxygenEx.Mermaid do
  @moduledoc """
  Converts Doxygen struct collaboration graphs to Mermaid flowcharts.
  """

  import SweetXml

  @doc false
  def collaboration_graph(compound) do
    nodes = xpath(compound, ~x"./collaborationgraph/node"l)

    if nodes != [] do
      ids =
        nodes
        |> Enum.with_index(1)
        |> Map.new(fn {node, i} -> {xpath(node, ~x"./@id"s), "n#{i}"} end)

      root = xpath(compound, ~x"./@id"s)
      name = xpath(compound, ~x"./compoundname/text()"s)

      lines =
        for node <- nodes do
          id = Map.fetch!(ids, xpath(node, ~x"./@id"s))
          label = xpath(node, ~x"./label/text()"s)
          ref = xpath(node, ~x"./link/@refid"s)
          root? = if root == "" or ref == "", do: label == name, else: ref == root

          style = if root?, do: "    style #{id} stroke:#3182ce,stroke-width:3px\n", else: ""
          ["    #{id}[\"#{escape(label)}\"]\n", edges(node, id, ids), style]
        end

      IO.iodata_to_binary(["flowchart LR\n", lines])
    end
  end

  defp edges(node, id, ids) do
    for child <- xpath(node, ~x"./childnode"l), target = ids[xpath(child, ~x"./@refid"s)] do
      fields = xpath(child, ~x"./edgelabel/text()"ls) |> Enum.map_join(", ", &String.trim/1)
      annotation = if fields == "", do: "", else: "|\"#{escape(fields)}\"|"
      "    #{id} -->#{annotation} #{target}\n"
    end
  end

  defp escape(text) do
    text
    |> String.replace(~r/\s+/, " ")
    |> String.replace(~r/[#"&<>|]/, fn <<char>> -> "##{char};" end)
  end
end
