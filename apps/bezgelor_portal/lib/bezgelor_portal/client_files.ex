defmodule BezgelorPortal.ClientFiles do
  @moduledoc """
  The folders, outside the repository, of the files the game client itself fetches from or sends to the
  website (#2071, #2072). Both live under the server's data folder, as the site pictures do
  (`BezgelorPortalWeb.SiteImages`): `$XDG_DATA_HOME/bezgelor` (default `~/.local/share/bezgelor`).

    * `banners/` : the store and welcome window banners, `banners/data.json` and the pictures in
      `banners/uploads/` (`BezgelorPortalWeb.StoreBannerController`);
    * `crash-reports/` : the client's crash and error reports (`BezgelorPortalWeb.Plugs.CrashReport`).
  """

  @doc "The server's data folder, `$XDG_DATA_HOME/bezgelor`."
  @spec data_dir() :: String.t()
  def data_dir do
    data_home = System.get_env("XDG_DATA_HOME") || Path.join(System.user_home!(), ".local/share")
    Path.join(data_home, "bezgelor")
  end

  @doc "The banners' folder."
  @spec banners_dir() :: String.t()
  def banners_dir, do: Path.join(data_dir(), "banners")

  @doc "The crash reports' folder."
  @spec crash_reports_dir() :: String.t()
  def crash_reports_dir, do: Path.join(data_dir(), "crash-reports")
end
