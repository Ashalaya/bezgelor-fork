defmodule BezgelorPortalWeb.EmailChangeHTML do
  @moduledoc """
  Pages rendered by EmailChangeController.
  """
  use BezgelorPortalWeb, :html

  alias BezgelorPortalWeb.Layouts

  embed_templates "email_change_html/*"
end
