defmodule BezgelorBots.Names do
  @moduledoc """
  New names for bots: a given name in the manner of the race and a surname, so that a bot reads as one of the world's
  people (the ` [bot]` after it is the server's, `BezgelorDb.BotNames`). Designed lists, not the client's.
  """

  # Race ids: 1 human, 3 granok, 4 aurin, 5 draken, 12 mechari, 13 chua, 16 mordesh
  @given %{
    1 =>
      {~w(Ad Bren Cor Dar El Gar Hal Jor Kel Lan Mar Ned Or Per Ren Sel Tam Var Wil),
       ~w(a an en ic is on ra us yn)},
    3 => {~w(Bar Bol Dur Gar Gor Gran Hak Kor Mag Rok Stor Tor Urd), ~w(ak and im og okk uk um)},
    4 => {~w(Ae Ari Bri Cae Fae Ili Lia Mae Nia Ori Sae Tia Wi), ~w(la leth na ra ri sa thel vi)},
    5 => {~w(Ak Dra Gh Kaz Kra Ras Sha Tar Ur Vor Zar), ~w(ak ar ath az ek eth ux)},
    12 => {~w(Al Axi Cal Del Max Nex Oct Pri Sept Tri Vex), ~w(ion ius or tus um us)},
    13 => {~w(Chi Dib Fiz Jin Kik Mip Nik Pip Riz Tik Zib), ~w(bit chu dle kin ko zi)},
    16 => {~w(Alek Bor Dmi Iva Kat Lev Mil Nad Oks Rad Vas Yur), ~w(ana dan ek il in ov ska)}
  }
  @surname_starts ~w(Ash Bright Cold Copper Dawn Dusk Ember Far Frost Grey Hollow Iron Moss Quick Red Salt Star Stone Storm Wild)
  @surname_ends ~w(bough brook crest fall field forge hand helm light mark reach ridge song step ward wick wind)

  @spec random(integer()) :: String.t()
  def random(race) do
    {starts, ends} = Map.get(@given, race, @given[1])

    "#{Enum.random(starts)}#{Enum.random(ends)} #{Enum.random(@surname_starts)}#{Enum.random(@surname_ends)}"
  end
end
