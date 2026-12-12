defmodule BezgelorPortalWeb.ToastTest do
  @moduledoc """
  A website notice (flash) closes itself: the ToastDismiss hook (assets/js/toast.js) clicks it after
  its `data-timeout`, 6 s for information and 10 s for an error. The click path (clear the flash,
  hide the notice) is unchanged, so a click still closes it at once. The two connection notices
  (lost connection, server error) are shown and hidden by the page's connection state and are not
  timed.
  """
  use BezgelorPortalWeb.ConnCase, async: true
  @moduletag :no_client_data

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias BezgelorPortalWeb.CoreComponents

  test "an information notice is timed for 6 seconds and still closes on a click" do
    html = render_component(&CoreComponents.flash/1, kind: :info, flash: %{"info" => "Saved."})

    assert html =~ ~s(id="flash-info")
    assert html =~ ~s(phx-hook="ToastDismiss")
    assert html =~ ~s(data-timeout="6000")
    assert html =~ "lv:clear-flash"
    assert html =~ "Saved."
  end

  test "an error notice is timed for 10 seconds" do
    html = render_component(&CoreComponents.flash/1, kind: :error, flash: %{"error" => "No."})

    assert html =~ ~s(phx-hook="ToastDismiss")
    assert html =~ ~s(data-timeout="10000")
  end

  test "a notice that is turned off for auto dismiss has no hook and no timeout" do
    html =
      render_component(&CoreComponents.flash/1,
        kind: :error,
        id: "server-error",
        auto_dismiss: false,
        flash: %{},
        inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Lost" end}]
      )

    assert html =~ ~s(id="server-error")
    refute html =~ "phx-hook"
    refute html =~ "data-timeout"
  end

  test "the page's connection notices are not timed, the flash group's two notices are" do
    html = render_component(&BezgelorPortalWeb.Layouts.flash_group/1, id: "flash-group", flash: %{"info" => "Hi"})

    assert html =~ ~s(id="flash-info")
    assert html =~ ~s(data-timeout="6000")
    [client, server] = Regex.scan(~r/<div[^>]*id="(?:client|server)-error"[^>]*>/, html) |> List.flatten()
    refute client =~ "phx-hook"
    refute server =~ "phx-hook"
  end
end
