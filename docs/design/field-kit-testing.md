# Test plans in the Field Kit

Testers work through a release's test plan in the game: each case has a priority, setup steps that run the same
commands a tester could type, and a result (Pass, Fail or Comment) stored on the server, read by staff on the
portal. The Field Kit's Testing tab (add-on 1.1.14) shows the list. The server side is tested; the tab itself has
been run only against a stand-in for the client's window API, not in a real client.

## Data

`BezgelorDb.TestPlans` (tables `test_plans`, `test_cases`, `test_results`). A plan is data
(a JSON file per release, none in the repository: a plan is written for the build under test). An operator loads it
on the world it is for with `bezgelor-release --instance <name> eval 'BezgelorDb.TestPlans.seed_file("/path/plan.json")'`,
which makes it the active plan, creates or updates cases by key and never touches results. A case has a key, a title, a priority from 1 to 4 and steps; a step has a label and
the command lines (without `/c`) that set it up.

| Priority | Meaning |
|---|---|
| 1 | a crash, blocked progress, lost saved data or a security fault |
| 2 | core quest, travel, crafting and class flows |
| 3 | polish |
| 4 | text and other harmless changes |

## When a case is settled

Computed from the results each time (`BezgelorDb.TestPlans.Quorum`, pure functions), never stored:

* priorities 1 to 3 need the same verdict from two different testers, priority 4 one;
* a tester's later verdict replaces their earlier one, so one tester counts once; a comment is not a verdict;
* testers who disagree escalate the case, also after it was settled;
* a verdict of an account holding `testing.decide` (Super Admin) settles the case alone, also an escalated one.

A tester's list leaves out the cases that tester gave a verdict on, every settled case, and escalated cases
(those show only to `testing.decide`).

## Two doors

| Field Kit op | args | typed |
|---|---|---|
| `tests.list` | | `/c test list` |
| `tests.setup` | `case`, `step`, `line` | `/c test setup <case> <step> <line>` |
| `tests.report` | `case`, `verdict`, `note`? | `/c test report <case> pass\|fail\|comment [words]` |

All three need `quests.modify`, or the tester tools (`tester.tools`, a tester form), checked and audited like a
typed command (`ClientChatHandler.authorize/5`, `via` `field_kit` or `chat`). A setup names a line of the active
plan; the server runs that line through the chat dispatcher (`ClientChatHandler.run_typed/3`), so the line needs
its own command's permission and gets its own audit entry. The add-on never sends a command.

A Fail files a normal bug report (`BezgelorWorld.BugReport.Reports.file/3`, source `field_kit`) with the usual
context (build, position, quests) and the case, and the result keeps its id. When the report limits refuse it, the
result is still stored and the refusal is noted in its context.

## Portal page

`/admin/testing` (`BezgelorPortalWeb.Admin.TestPlanLive`, permission `testing.view`: read tier, so Game Masters
and up; testers do not need it). Every case of the active plan, P1 first, with its state (open, one report, agreed
pass, agreed fail, escalated, done by the owner), counts by state and priority, and each result: the tester as an
account id (never an email), build, verdict, note, the linked bug report and the time. Filters by priority, state
and build (a build filter shows the cases with a result on that build and only those results; the state still
counts every build). "Needs the owner" lists the escalated cases with the latest pass and the latest fail side by
side; an account holding `testing.decide` records a deciding result there (`TestPlans.report/2` with `owner: true`,
audit action `testing.decide`). Only escalated cases are decided from the page.

## The Testing tab

`addons/BezgelorFieldKit/Testing.lua`, shown (tab *Testing*, also `/fk plan`) only when the server's hello lists
`tests.list` as allowed: an account holding `tester.tools` on the world it is connected to, or `quests.modify`. On
the test world every admitted account holds the Tester role; on production nobody does, so the tab never appears
there and the three ops are refused (nothing was added for this: tester rights are per world).

* The list is `tests.list`: only the cases that need this tester's result, P1 first. A reported case leaves it.
* Picking a case shows its steps. Each command line has a *Set up* button (`tests.setup` with `case`, `step`,
  `line`): the server runs the line as typed and answers with it; the command's own words appear in the chat log.
* *Pass*, *Fail* and *Comment* send `tests.report` with the words in the note box. Fail and Comment need words
  (the add-on asks for them first). A Fail files the bug report on the server. The note is cut to the limit the list
  reply names (`max_note`, 500).
* The reply of `tests.list` also carries `plan` (key), `title` and `max_note`.

Nothing is stored in the add-on: the plan, the results and the lists are the server's.

## Follow-ups

* Portal page: a CSV export of the results.
* A plan for the current release (none is shipped).
