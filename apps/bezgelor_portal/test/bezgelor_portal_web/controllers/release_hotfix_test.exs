defmodule BezgelorPortalWeb.ReleaseHotfixTest do
  @moduledoc """
  The release notes page draws a point release (a hotfix) as a small box under its release's title, before
  the release's sections: the term, the version and date, and the lines it addressed.
  """
  use BezgelorPortalWeb.ConnCase
  @moduletag :no_client_data

  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias BezgelorPortalWeb.ContentHTML
  alias BezgelorWorld.BugReport.ReleaseNotes

  defp entry(point_releases) do
    json =
      Jason.encode!([
        %{
          "date" => "2026-12-18",
          "version" => "1.2.5",
          "title" => "The release title",
          "fixed" => ["An ordinary fix."],
          "point_releases" => point_releases
        }
      ])

    {:ok, [entry]} = ReleaseNotes.parse(json)
    entry
  end

  defp render(entry), do: rendered_to_string(ContentHTML.release_entry(%{entry: entry}))

  test "a hotfix is a box with its term, version, date and lines, between the title and the sections" do
    html =
      render(
        entry([
          %{
            "version" => "1.2.5.1",
            "date" => "2026-12-19",
            "fixed" => [
              "Challenges no longer raise add-on errors.",
              %{"text" => "A reported line.", "credit" => "Reported by players"}
            ]
          }
        ])
      )

    assert html =~ ~s(class="rel-hotfix" id="hotfix-1.2.5.1")
    assert html =~ ~r/rel-hotfix-term">Hotfix<\/span>/
    assert html =~ ~r/rel-hotfix-ver">1\.2\.5\.1<\/span>/

    assert html =~
             ~r/<time datetime="2026-12-19" class="rel-hotfix-date">\s*19 December 2026\s*<\/time>/

    assert html =~ "Challenges no longer raise add-on errors."
    assert html =~ ~r/A reported line\.\s*<span class="credit">Reported by players<\/span>/
    # the wrench icon, drawn by the icon set already in use
    assert html =~ "hero-wrench"

    title = :binary.match(html, "The release title") |> elem(0)
    box = :binary.match(html, "rel-hotfix") |> elem(0)
    fixes = :binary.match(html, "rel-sec rel-fixed") |> elem(0)
    assert title < box and box < fixes
  end

  test "several hotfixes are one box each, in the file's order" do
    html =
      render(
        entry([
          %{"version" => "1.2.5.2", "date" => "2026-12-20", "fixed" => ["Second."]},
          %{"version" => "1.2.5.1", "date" => "2026-12-18", "fixed" => ["First."]}
        ])
      )

    assert length(Regex.scan(~r/class="rel-hotfix"/, html)) == 2

    assert :binary.match(html, "hotfix-1.2.5.2") |> elem(0) <
             :binary.match(html, "hotfix-1.2.5.1") |> elem(0)
  end

  test "a release without a hotfix has no box" do
    {:ok, [plain]} =
      ReleaseNotes.parse(
        Jason.encode!([%{"date" => "2026-12-18", "title" => "T", "fixed" => ["A fix."]}])
      )

    refute render(plain) =~ "rel-hotfix"
  end

  test "the page shows a box for each point release the shipped file has", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)

    for e <- ReleaseNotes.entries(), release <- e.point_releases do
      assert html =~ ~s(id="hotfix-#{release.version}"), release.version
    end
  end

  test "the home page shows neither a hotfix's lines nor its version", %{conn: conn} do
    html = conn |> get("/") |> html_response(200)

    for e <- ReleaseNotes.entries(), release <- e.point_releases do
      refute html =~ ~s(hotfix-#{release.version})

      for item <- release.items do
        refute html =~ item.text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string(),
               item.text
      end
    end
  end
end
