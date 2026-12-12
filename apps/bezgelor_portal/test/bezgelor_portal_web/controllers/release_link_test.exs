defmodule BezgelorPortalWeb.ReleaseLinkTest do
  @moduledoc """
  The release notes page: beside each release's version a button that copies that release's own address
  (`assets/js/app.js` copies the full URL; without JavaScript the button stays hidden).
  """
  use BezgelorPortalWeb.ConnCase
  @moduletag :no_client_data

  test "every release has a labelled copy-link button for its anchor, hidden until scripts show it", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)
    entries = BezgelorWorld.BugReport.ReleaseNotes.entries()

    buttons = Regex.scan(~r/<button[^>]*data-copy-link="#release-([0-9-]+)"[^>]*>/s, html)
    assert Enum.map(buttons, &Enum.at(&1, 1)) == Enum.map(entries, & &1.date)

    for [tag, _] <- buttons do
      assert tag =~ ~s(type="button")
      assert tag =~ ~r/\shidden[\s>]/
      assert tag =~ ~s(aria-label="Copy a link to )
    end

    version = Enum.find(entries, & &1.version)
    assert html =~ ~s(aria-label="Copy a link to release #{version.version}")
    # where the "Copied" cue is announced
    assert length(Regex.scan(~r/data-copy-feedback aria-live="polite"/, html)) >= length(entries)
  end
end
