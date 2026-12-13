defmodule BezgelorData.Provenance do
  @moduledoc """
  Reader and checker for the provenance of generated data (docs/design/provenance.md).

  Every record of a generated data file carries `"provenance"`
  (`"reference"`, `"derived"` or `"guess"`) and a `"basis"` (required for a guess). `priv/provenance.json` says which files that applies to:

    * `records`: files whose records carry the fields themselves (`sections`
      name the lists or maps of records); `instances/*.json` are covered by
      their `kind` and the section names in `instance_sections`;
    * `files`: generated files classified as a whole;
    * `excluded`: raw client-table extracts (reference by definition).

  `problems/0` is what the data-app test asserts is empty. `records/0` lists
  every classified record; `tools/provenance/report.py` reads the same files
  by the same rules to write `docs/community/wildstar-delta.md`.
  """

  @classes ~w(reference derived guess)

  # Written by tools/extract/extract_all.py beside the tables it extracted.
  @extract_manifest "manifest.json"

  @type record :: %{
          file: String.t(),
          area: String.t(),
          path: String.t(),
          name: String.t() | nil,
          provenance: String.t(),
          basis: String.t() | nil
        }

  @doc "The valid provenance values."
  def classes, do: @classes

  @doc "The registry (`priv/provenance.json`)."
  def registry do
    :bezgelor_data |> :code.priv_dir() |> Path.join("provenance.json") |> File.read!() |> Jason.decode!()
  end

  @doc "Absolute path of the data directory."
  def data_dir, do: :bezgelor_data |> :code.priv_dir() |> Path.join("data")

  @doc """
  Every JSON file under the data directories, relative to them: the committed `priv/data` and the
  extracted client tables (`BezgelorData.DataDir.extracted/0`, when that directory is there).

  The extractor's `manifest.json` at the top of a directory (`tools/extract/extract_all.py`: each
  file's digest, size and producer) is a list of the files, not data, and is left out.
  """
  def data_files(dirs \\ [data_dir(), BezgelorData.DataDir.extracted()]) do
    dirs
    |> Enum.filter(&File.dir?/1)
    |> Enum.flat_map(fn dir ->
      dir
      |> Path.join("**/*.json")
      |> Path.wildcard()
      |> Enum.map(&Path.relative_to(&1, dir))
    end)
    |> Enum.reject(&(&1 == @extract_manifest))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "The files that must carry per-record provenance (including all instances)."
  def record_files(reg \\ registry()) do
    instances = Enum.filter(data_files(), &String.starts_with?(&1, "instances/"))
    Enum.sort(Map.keys(reg["records"]) ++ instances)
  end

  @doc "All classified records: per-record entries plus one entry per whole-file classification."
  @spec records() :: [record()]
  def records do
    reg = registry()

    per_record = Enum.flat_map(record_files(reg), fn file -> file_records(file, reg) end)

    whole_file =
      for {file, c} <- reg["files"] do
        %{file: file, area: c["area"], path: "(whole file)", name: nil, provenance: c["provenance"], basis: c["basis"]}
      end

    per_record ++ whole_file
  end

  @doc "Counts of `records/0` as `%{{file, class} => n}`-free summary: `%{class => n}`."
  def counts(records \\ records()) do
    base = Map.new(@classes, &{&1, 0})
    Enum.reduce(records, base, fn r, acc -> Map.update(acc, r.provenance, 1, &(&1 + 1)) end)
  end

  @doc """
  Everything wrong with the provenance of the data files; `[]` when it is sound:
  files neither covered nor excluded, registry entries for missing files,
  records in a required section without a valid `provenance`, a class outside
  reference/derived/guess, a guess without a `basis` (own, or the enclosing record's, or a citation).
  """
  @spec problems() :: [String.t()]
  def problems do
    reg = registry()
    files = data_files()
    covered = MapSet.new(record_files(reg) ++ Map.keys(reg["files"]))
    excluded = Map.keys(reg["excluded"]["files"])

    unclassified =
      for f <- files,
          not MapSet.member?(covered, f),
          f not in excluded,
          not pascal_case?(f),
          do: "#{f}: not classified in priv/provenance.json (add it to records, files or excluded)"

    # The archived third-party pages (ground_truth/) are not in the public repository: without them
    # there is nothing to check their entries against (the :ground_truth tests skip the same way).
    ground_truth_absent? = not BezgelorData.DataDir.ground_truth?()

    stale =
      for f <- Map.keys(reg["records"]) ++ Map.keys(reg["files"]) ++ excluded,
          f not in files,
          not (ground_truth_absent? and String.starts_with?(f, "ground_truth/")),
          do: "#{f}: listed in priv/provenance.json but missing"

    both =
      for f <- excluded, MapSet.member?(covered, f), do: "#{f}: both excluded and covered"

    file_level =
      for {f, c} <- reg["files"],
          problem = class_problem(c, c["basis"]),
          do: "#{f}: #{problem}"

    unclassified ++ stale ++ both ++ file_level ++ Enum.flat_map(record_files(reg), &record_problems(&1, reg))
  end

  # -- per file -----------------------------------------------------------------------

  defp pascal_case?(file), do: not String.contains?(file, "/") and String.match?(file, ~r/^[A-Z]/)

  defp read(file), do: file |> BezgelorData.DataDir.resolve() |> File.read!() |> Jason.decode!()

  defp area_of(file, doc, reg) do
    case reg["records"][file] do
      %{"area" => area} -> area
      nil -> reg["instance_areas"][doc["kind"]] || reg["instance_default_area"]
    end
  end

  defp sections(file, reg) do
    case reg["records"][file] do
      %{"sections" => s} -> s
      nil -> reg["instance_sections"]
    end
  end

  defp file_records(file, reg) do
    doc = read(file)
    area = area_of(file, doc, reg)

    doc
    |> walk([], nil, nil)
    |> Enum.map(fn {path, name, rec, basis} ->
      %{file: file, area: area, path: path, name: name, provenance: rec["provenance"], basis: basis}
    end)
  end

  # Every map with a "provenance" key, with its path, the nearest name and the
  # effective basis: its own, else the nearest enclosing record's (a phase or
  # ability of a script says "see the script's basis").
  defp walk(%{} = m, path, name, basis) do
    name = own_name(m) || name
    basis = Enum.find([m["basis"], citation(m)], basis, &nonempty?/1)
    here = if Map.has_key?(m, "provenance"), do: [{join(path), name, m, basis}], else: []

    here ++
      Enum.flat_map(m, fn {k, v} -> walk(v, path ++ [k], name, basis) end)
  end

  defp walk(list, path, name, basis) when is_list(list) do
    list |> Enum.with_index() |> Enum.flat_map(fn {v, i} -> walk(v, path ++ ["[#{i}]"], name, basis) end)
  end

  defp walk(_, _, _, _), do: []

  # A `source` that is not a class is a citation (URL, file): it stands in as basis.
  defp citation(%{"source" => s}) when is_binary(s) and s not in @classes, do: s
  defp citation(_), do: nil

  defp own_name(m) do
    Enum.find_value(~w(name ability id text title), fn k ->
      case m[k] do
        v when is_binary(v) or is_integer(v) -> to_string(v)
        _ -> nil
      end
    end)
  end

  defp join(path) do
    Enum.reduce(path, "", fn
      "[" <> _ = idx, acc -> acc <> idx
      key, "" -> key
      key, acc -> acc <> "." <> key
    end)
  end

  defp class_problem(%{"provenance" => p}, basis) when p in @classes do
    if p == "guess" and not nonempty?(basis), do: "guess without a basis"
  end

  defp class_problem(c, _basis), do: "invalid provenance #{inspect(c["provenance"])}"

  defp nonempty?(s), do: is_binary(s) and String.trim(s) != ""

  defp record_problems(file, reg) do
    doc = read(file)
    secs = sections(file, reg)

    invalid =
      for {path, _name, rec, basis} <- walk(doc, [], nil, nil),
          problem = class_problem(rec, basis),
          do: "#{file} #{path}: #{problem}"

    missing =
      for sec <- secs,
          {key, el} <- elements(doc[sec]),
          is_map(el),
          walk(el, [sec, key], nil, nil) == [],
          do: "#{file} #{sec}#{key}: no provenance"

    invalid ++ missing
  end

  defp elements(list) when is_list(list), do: list |> Enum.with_index() |> Enum.map(fn {v, i} -> {"[#{i}]", v} end)
  defp elements(%{} = map), do: Enum.map(map, fn {k, v} -> {"[#{k}]", v} end)
  defp elements(_), do: []
end
