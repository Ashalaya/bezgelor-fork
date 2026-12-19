defmodule BezgelorPortalWeb.PlayerDocs do
  @moduledoc """
  The public Help pages (`/help`): the player guides in `docs/players`,
  rendered to HTML at compile time like the Workshop's community documents
  (`BezgelorPortalWeb.CommunityDocs`), with the same sanitising Markdown
  renderer and heading anchors.

  Only the files listed in `@pages` are read. Add a guide by writing
  `docs/players/<slug>.md` and listing it here with a one-line summary for its
  card; every file is an `@external_resource`, so an edit recompiles this module.
  """

  alias BezgelorPortalWeb.CommunityDocs.Markdown

  @root Path.expand("../../../../docs/players", __DIR__)

  # slug, file below docs/players, summary for the index card
  @pages [
    {"typing-commands", "typing-commands.md",
     "Bezgelor's own commands start with /c: press /, type c stuck (or bug, why, progress, remember) and press Enter."},
    {"reporting-bugs", "reporting-bugs.md",
     "How to report a bug from inside the game with /c bug or the Report a Bug window, what happens to your report and what it includes."},
    {"field-kit", "field-kit.md",
     "The Bezgelor Field Kit add-on: report a bug in a few clicks from a window in the game. How to install it, open it and use it; testers also get a quest setup panel."},
    {"getting-unstuck", "getting-unstuck.md",
     "Caught in the scenery? /c stuck moves you to a safe place after ten seconds of standing still. When it works, when it does not, and why we ask where it happened."},
    {"asking-why", "asking-why.md",
     "Can't take a quest, hit a creature or use an item? /c why tells you what the game can see in your way, and when to report it with /c bug."},
    {"how-complete-is-it", "how-complete-is-it.md",
     "/c progress shows how far along the place you are in is compared with the original game, and what we had to guess about the creature you are looking at."},
    {"remembering-the-original", "remembering-the-original.md",
     "Played WildStar when it was live? /c remember records what you recall, with where you stood, so we can check it against other sources."},
    {"getting-around", "getting-around.md",
     "Sprint with Shift, dash by double-tapping a movement key, set a recall point at a Transmat Terminal, recall home, and leave your house from the pad at your plot."},
    {"dying", "dying.md",
     "What happens when you die: the countdown, Wake Here, the Holo-Crypt, leaving an instance, and being brought back by a friend."},
    {"linking-discord", "linking-discord.md",
     "Link your Discord account in account settings so staff can confirm a request you make on Discord, such as a character rename."},
    {"release-notes", "release-notes.md",
     "What changed in Bezgelor and the Field Kit add-on, release by release: new features, improvements and fixes."}
  ]

  # A guide that has a page of its own elsewhere on the site: the card and the old address lead there.
  @elsewhere %{"release-notes" => "/community/release-notes"}

  for {_, file, _} <- @pages do
    @external_resource Path.join(@root, file)
  end

  @pages_data (for {slug, file, summary} <- @pages do
                 path = Path.join(@root, file)

                 %{
                   slug: slug,
                   path: Map.get(@elsewhere, slug, "/help/" <> slug),
                   title: Markdown.title(path),
                   summary: summary,
                   html: Markdown.render(path, "../players", [])
                 }
               end)

  @doc "The guides: slug, path on the site, title, summary and HTML."
  def pages, do: @pages_data

  @doc "A guide by slug, or nil."
  def page(slug), do: Enum.find(@pages_data, &(&1.slug == slug))
end
