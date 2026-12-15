defmodule BezgelorPortalWeb.ReleaseGroupsTest do
  @moduledoc """
  The release notes page lists a section's items under their group headings (a class, "All classes", an
  area) when the items name one; a section without groups reads as it always did.
  """
  use BezgelorPortalWeb.ConnCase
  @moduletag :no_client_data

  alias BezgelorPortalWeb.ContentHTML

  defp item(text, group), do: %{text: text, credit: nil, group: group, field_kit: nil}

  test "items are chunked into runs of the same group, in order" do
    items = [item("a", "All classes"), item("b", "All classes"), item("c", "Esper"), item("d", nil)]

    assert [{"All classes", [%{text: "a"}, %{text: "b"}]}, {"Esper", [%{text: "c"}]}, {nil, [%{text: "d"}]}] =
             ContentHTML.grouped_items(items)
  end

  test "the Field Kit's own changes have their own heading, after the game's last group" do
    kit = %{text: "c", credit: nil, group: nil, field_kit: "1.1.14"}
    items = [item("a", "Website"), kit, %{kit | text: "d"}]

    assert [{"Website", [%{text: "a"}]}, {"Field Kit 1.1.14", [%{text: "c"}, %{text: "d"}]}] =
             ContentHTML.grouped_items(items)
  end

  test "a section with no groups is one chunk without a heading" do
    items = [item("a", nil), item("b", nil)]
    assert [{nil, [%{text: "a"}, %{text: "b"}]}] = ContentHTML.grouped_items(items)
  end

  test "the page shows each grouped section's headings once, in the order of the items", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)

    for e <- BezgelorWorld.BugReport.ReleaseNotes.entries(), s <- e.sections do
      groups = s.items |> Enum.map(&shown_group/1) |> Enum.chunk_by(& &1) |> Enum.map(&hd/1) |> Enum.reject(&is_nil/1)

      if groups != [] do
        [_, article] = String.split(html, ~s(id="release-#{e.date}"), parts: 2)
        [article, _] = String.split(article, "</article>", parts: 2)
        [_, section] = String.split(article, ~s(class="rel-sec rel-#{css(s.key)}"), parts: 2)
        [section, _] = String.split(section, "</section>", parts: 2)

        shown =
          Regex.scan(~r/<h4 class="rel-group[^"]*"[^>]*>\s*(?:<svg.*?<\/svg>)?\s*([^<]+?)\s*<\/h4>/s, section)
          |> Enum.map(&Enum.at(&1, 1))

        assert shown == groups, "#{e.date} #{s.key}"
      end
    end
  end

  test "\"Everyone\" and each class heading carries a symbol; an area heading does not", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)

    headings =
      Regex.scan(~r/<h4 class="rel-group[^"]*"[^>]*>\s*(<svg.*?<\/svg>)?\s*([^<]+?)\s*<\/h4>/s, html)
      |> Enum.map(fn [_, svg, name] -> {name, svg != ""} end)
      |> Enum.uniq()

    # (a list, not ~w: the sigil would split "All classes" into two words)
    with_symbol = ["Everyone", "Warrior", "Spellslinger", "Stalker", "Engineer", "Esper", "Medic"]

    assert headings != []

    for {name, has_svg?} <- headings do
      assert has_svg? == (name in with_symbol), "#{name}"
    end
  end

  defp shown_group(%{field_kit: kit}) when is_binary(kit), do: "Field Kit #{kit}"
  defp shown_group(item), do: item.group

  defp css(:new), do: "new"
  defp css(:improved), do: "improved"
  defp css(:fixed), do: "fixed"
  defp css(:known_issues), do: "known"
end
