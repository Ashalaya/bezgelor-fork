defmodule BezgelorPortalWeb.PasswordResetHTML do
  @moduledoc """
  Pages rendered by PasswordResetController.
  """
  use BezgelorPortalWeb, :html

  alias BezgelorPortalWeb.Layouts

  embed_templates "password_reset_html/*"

  @doc "The way back to the sign-in page."
  def back_to_login(assigns) do
    ~H"""
    <p class="text-center text-sm text-base-content/70 mt-6">
      <.link href={~p"/login"} class="link link-primary">Back to sign in</.link>
    </p>
    """
  end
end
