# nuget-publishing

Publishes the public BHoM NuGet packages to nuget.org on a fixed release calendar.

The packages are the ones listed in `config/repos.json`, and the release dates are the events in `calendar.json`. On each date a scheduled GitHub Actions workflow builds every package from its repository's `develop` branch and pushes the set. An alpha is pushed without approval; a beta is pushed once a member of the release team has approved the run.

The repository stores no nuget.org key. The `publish` job obtains a short-lived one through nuget.org Trusted Publishing when it runs.

| If you need to | Go to |
|---|---|
| Understand what happens on a release day | [How a release works](#how-a-release-works) |
| Make sure a release goes out on its date | [Release day](#release-day) |
| Approve a waiting run | [Approving a run](#approving-a-run) |
| Try the release path without publishing | [Rehearsing](#rehearsing) |
| Publish a missed or failed version | [Publishing by hand](#publishing-by-hand) |
| Add, move or skip a release | [Changing the calendar](#changing-the-calendar) |
| Publish a package that is not yet in the set | [Adding a package](#adding-a-package) |
| Act on an issue the workflows opened, or fix a failed run | [When something goes wrong](#when-something-goes-wrong) |

## How a release works

Two scheduled workflows do the work. `publish-nuget.yml` builds and publishes each release, and `watch.yml` checks afterwards that it actually reached nuget.org.

### The publish run

Every day, `publish-nuget.yml` starts on a schedule set for 05:17 UTC and passes through these jobs:

1. `plan` selects the events dated today (UTC) that are not marked `skip` and whose 05:00 UTC cutoff has passed. With none, the run ends there. A scheduled run that starts after midnight UTC therefore selects nothing, and the event it was due to publish is left for the watch to flag and for a run by hand. A scheduled run also leaves out an event whose version is already complete on nuget.org, for example because it was published by hand earlier that day, and says so in its log.
2. `build` builds and packs every package from the commit each `develop` branch pointed at just before 05:00 UTC. Scheduled runs can start hours late, and the build is pinned to 05:00 UTC on the event's date regardless.
3. `validate` checks the packages and leaves out any that nuget.org already holds.
4. `publish` pushes the packages to nuget.org, after approval if the run needs it (see below).
5. `verify` waits up to 30 minutes for nuget.org to list every package.

If any job fails or is cancelled, the run opens an issue titled `publish-nuget.yml failed: <jobs>`.

### Which runs wait for approval

Whether `publish` waits depends on what the run contains:

| The run's events | `publish` runs on the environment | Approval |
|---|---|---|
| All alphas | `nuget-org-auto` | None: the packages are pushed at once. |
| A beta, with or without an alpha | `nuget-org` | A member of the release team approves first. One approval covers an alpha due the same day. |

> [!NOTE]
> Until the required reviewers are removed from the `nuget-org-auto` environment, alphas wait for approval too, and are approved in the same way. An administrator adds or removes them in the repository settings: with reviewers, alphas wait; without, they are pushed at once.

### The daily watch

A missed release does not always show up as a failed job, so `watch.yml` checks the result on nuget.org once a day.

It looks at every event of the 14 days before today (UTC) and opens `NuGet <version> incomplete on nuget.org`, listing the missing packages, for any that is not complete.

Events marked `skip` are checked too, so a version published some other way is still watched. Today's events are left out, so a publish run that starts late is not flagged before it has happened; a real miss is flagged the following day.

The watch also opens two warnings:

- `Calendar runs out on <date>` when the last event in `calendar.json` is fewer than 42 days away or already past, or when the calendar has no events.
- `Scheduled runs stop on <date>` when the newest commit on `main` is 45 or more days old.

If the watch run itself fails or is cancelled, it opens `watch.yml failed`, or comments on that issue if it is already open.

What to do about each issue is under [Issues the workflows open](#issues-the-workflows-open).

## Operating it

### The release team

Members of the `nuget-publishers` team approve runs and review pull requests to this repository.

When you join the team, set Watch > Custom > Issues on this repository. That is how the issues the workflows open reach you: they mention the team, but the mention does not notify anyone. Approval requests reach you without it.

> [!IMPORTANT]
> Never disable or bypass the `Branch Safety` ruleset on `main`. Whatever is on `main` decides what is published to nuget.org and when: the calendar, the package list and the workflows. The packages themselves are built from each repository's `develop` branch. So every change to `main` goes through a reviewed pull request.

### Release day

Scheduled runs here can start many hours late, so a release date does not wait for the schedule. On each date in `calendar.json`, the release owner for that date checks at 09:00 UTC whether a scheduled run has started:

1. Open the Actions tab and look for a `Publish NuGet packages` run started by the schedule that day.
   - If one is waiting for approval and its summary lists that date's version under Plan, approve it as described in [Approving a run](#approving-a-run).
   - If one is in progress and has not reached approval, wait for it rather than starting a second run.
   - If none has started, start the release by hand: `gh workflow run publish-nuget.yml --ref main -f version=<version>`.
2. When `verify` has passed, nuget.org lists every package at that version. A scheduled run that arrives later the same day finds the version complete and publishes nothing.

How approval works on the day:

- An alpha runs on `nuget-org-auto`. While that environment still has required reviewers (see the note under [Which runs wait for approval](#which-runs-wait-for-approval)), the run waits for approval and the person who started it can approve it. Without reviewers, the alpha is pushed at once.
- A beta waits on `nuget-org`, where the person who started the run cannot approve it, so a beta date needs two members of the release team. Started by hand, an alpha and a beta due on the same date are two runs, because a run started by hand takes one version.

Who is on duty for each date is set by the release team in its own guide, not in this repository.

### Approving a run

GitHub notifies you of an approval request for the waiting run. On the run's page the `publish` job shows as waiting for review on the `nuget-org` or `nuget-org-auto` environment.

Approve a run on the day it started (UTC). A run uses `calendar.json` as it was on the day it started, so a run still waiting on a later day is cancelled and started again by hand, not approved. This is a rule for approvers: the workflow refuses a re-run on a later day, but it does not stop a run's first attempt from being approved on a later day.

On `nuget-org`, the environment a beta waits on, the person who started a run cannot approve it. A beta started by hand therefore needs two people.

> [!WARNING]
> If the run started on an earlier UTC day, do not approve it: cancel it and publish by hand.

To approve a run:

1. Open the repository's Actions tab and select the waiting `Publish NuGet packages` run.
2. Check that it started today, UTC, from `main`.
3. Check that each version listed under Plan in its summary is in `calendar.json` on `main`, dated today or, for a run started by hand, earlier, and not marked `skip`. A rehearsal, shown in the summary as `Rehearsal: True`, may have any date.
4. Check that the summary lists under Validate the packages you expect to be pushed, at that version.
5. If all of these hold, click "Review deployments", tick the environment, then click "Approve and deploy". If any does not, click "Reject".

### Rehearsing

A rehearsal exercises the release path without publishing anything. It runs every job, including the nuget.org login and, for a beta, the approval, but pushes the packages to a folder on the runner instead of nuget.org. The exception is a version nuget.org already holds in full: `validate` then finds nothing to push, so `publish` is skipped.

```
gh workflow run publish-nuget.yml --ref main -f version=10.1.0-alpha.1.0 -f rehearsal=true
```

- The version must be in the calendar and not marked `skip`. Its date does not matter: if it is in the future, the build uses the commits at the moment the run started.
- The last step of `publish` checks that the folder holds exactly the validated packages.
- `verify` checks that nuget.org lists none of the packages at that version, so a rehearsal of a version that is already published fails there.

To compare a rehearsal's packages with the same version on nuget.org, download the run's `release` artifact and run:

```
pwsh ./scripts/Compare-WithNuGetOrg.ps1 -PackagesFolder <artifact>/<version>/packages -Version <version>
```

It reports differences in file lists, dependencies and nuspec metadata, not in file bytes. No workflow runs it.

### Publishing by hand

Use this when a scheduled run was missed, cancelled or failed.

```
gh workflow run publish-nuget.yml --ref main -f version=10.1.0-alpha.1.0
```

- The version must be in `calendar.json`, dated today or earlier, not marked `skip`, and not already complete on nuget.org. On its own date, 05:00 UTC must have passed. Otherwise `plan` fails and says why.
- The run builds the same 05:00 UTC commits as the scheduled run would have, and a beta still waits for approval.
- Packages already on nuget.org with identical content are not pushed again, so a partly published version can be completed this way, but only if every rebuilt package is identical to the one already pushed. Not every package rebuilds byte for byte. If one differs, `validate` fails and the version has to be respun: see [Respinning a version](#respinning-a-version).

### Changing the calendar

`calendar.json` is a list of events, and every change to it is a pull request to `main`. Add, move or remove an event that way; the pull request checks validate the file. To cancel an event outright, delete it.

```json
[
  { "date": "2027-01-15", "version": "10.1.0-alpha.1.0" },
  { "date": "2027-01-29", "version": "10.1.0-alpha.2.0", "skip": true },
  { "date": "2027-03-26", "version": "10.1.0-beta.0", "sprint": 6 }
]
```

Only these four keys are accepted:

| Key | Required | Meaning |
|---|---|---|
| `date` | yes | The UTC day to publish on, `yyyy-MM-dd`. |
| `version` | yes | `<major>.<minor>.0-alpha.<sprint>.<n>` or `<major>.<minor>.0-beta.<n>`, lower case, no leading zeros, used once only. |
| `sprint` | for a beta | The sprint number written into the release notes. An alpha takes it from its version. |
| `skip` | no | `true` means the workflow does not publish this event. The daily watch still checks it. |

When the last event is fewer than 42 days away or already past, or the calendar has no events, the watch opens an issue titled `Calendar runs out on <date>`.

### Adding a package

A package is added by one reviewed pull request to `main` that adds it to both `config/repos.json` and the list of package IDs in `scripts/Test-Policy.py`. The pull request checks fail if the two lists differ.

Before that pull request is merged:

1. The package's repository needs a nuspec template in `.ci/BHoMBot/Nuget/` and a `README.md` at its root, or `build` fails.
2. If the package ID does not exist on nuget.org yet, an owner of the BHoM packages on nuget.org pushes its first version by hand. The Trusted Publishing policies only allow new versions of packages that already exist, so this workflow cannot create one.
3. An owner adds the ID to both nuget.org Trusted Publishing policies, "nuget-publishing nuget-org" and "nuget-publishing nuget-org-auto". A run uses one or the other depending on whether it waits for approval, so the ID has to be in both.

Merge the pull request last. A run that includes the package before both policies cover it cannot push that package, and leaves the version partly published.

## When something goes wrong

### Re-running

A run cannot be re-run on a later day, because it would use the calendar as it was then: "Re-run all jobs" is refused by `plan` on any day, and "Re-run failed jobs" is refused by `publish` once the day `plan` ran has passed. Start a new run by hand instead.

### Issues the workflows open

These issues reach the release team because its members watch the repository for issues; the team mention in each does not notify anyone. Close the issue once it is dealt with; nothing closes it automatically.

| Issue title | What to do |
|---|---|
| `publish-nuget.yml failed: <jobs>`, for example `publish (failure)` | Open the run linked in the issue, find the failed or cancelled job, and use the table below. A cancelled run opens this issue too. |
| `NuGet <version> incomplete on nuget.org` | Publish that version by hand. Packages already on nuget.org with identical content are not pushed again; if `validate` reports different content, see [Respinning a version](#respinning-a-version). If the event is marked `skip`, this workflow does not publish it, so whoever publishes that version instead needs to complete it, unless it was partly published and has been respun or left for the next alpha. |
| `Calendar runs out on <date>` | Add the next events to `calendar.json` by pull request. |
| `watch.yml failed` | The daily watch did not finish, so that day's checks did not happen. Open the run linked in the issue and fix the cause, then run `gh workflow run watch.yml --ref main` to check again. Later failures comment on this issue while it is open. |
| `Scheduled runs stop on <date>` | `main` has had no commit for 45 days. Merge any small reviewed change to `main` before the date, then close the issue. See also [If nothing runs at all](#if-nothing-runs-at-all). |

### Failed runs

| Symptom | What to do |
|---|---|
| Nobody approved on the day, or the run is stuck waiting | Cancel the run, then publish by hand. |
| `build` failed at "Pin commits" | A repository's commit at 05:00 UTC could not be established with confidence. The step summary names the repository and the reason. Publish by hand once the cause has cleared. |
| `build` failed later | The `build-logs` artifact of the run holds each repository's log. A run by hand still builds the 05:00 UTC commits, so a fix merged later is not picked up. |
| `validate` reports a package "already on nuget.org with different content" | That version cannot be replaced or completed. Respin it, see [Respinning a version](#respinning-a-version). |
| `publish` failed part way | On the same day, use "Re-run failed jobs" on that run: it pushes the packages that run already built. The re-run asks for approval again, so a run that waited for approval the first time needs an approver a second time. Otherwise publish by hand, which rebuilds them and completes the version only if they come out identical. If `validate` then reports different content, respin. |
| `plan` or `publish` says the run cannot be re-run | Publish by hand. |
| `verify` timed out | nuget.org had not listed every package within 30 minutes. The next day's watch checks again. |
| Issues mention nobody, or "Log in to nuget.org" failed | Check the repository variables `RELEASE_TEAM_MENTION` (the release team's mention) and `NUGET_USER` (the nuget.org profile name the Trusted Publishing policies were created under). |

### Respinning a version

A partly published version whose remaining packages cannot be rebuilt identically cannot be completed. Instead, publish the release again under the next version number, which is called a respin:

- An alpha bumps the last number: `10.1.0-alpha.1.0` becomes `10.1.0-alpha.1.1`.
- A beta bumps its number: `10.1.0-beta.0` becomes `10.1.0-beta.1`.

In one pull request to `calendar.json`, add the new version as a new event with the same date as the original, and mark the original `skip`:

```json
[
  { "date": "2027-01-15", "version": "10.1.0-alpha.1.0", "skip": true },
  { "date": "2027-01-15", "version": "10.1.0-alpha.1.1" },
  { "date": "2027-01-29", "version": "10.1.0-alpha.2.0" }
]
```

Once it is merged, publish the new version by hand:

```
gh workflow run publish-nuget.yml --ref main -f version=10.1.0-alpha.1.1
```

- All 16 packages are published at the new version. Keeping the original date means the run builds the same 05:00 UTC commits as the partial version.
- Marking the original `skip` in the same pull request stops any later run from trying to complete it. A partly published version is marked `skip` whether it is respun or not.
- The packages already on nuget.org at the original version stay there. An owner of the packages can unlist them on the nuget.org website.
- The watch keeps reporting the original as incomplete until 14 days after its date. Leave that issue open until then: if it is closed earlier, the next watch opens it again.
- For an alpha, waiting for the next alpha instead is acceptable. The original is still marked `skip`, by its own pull request, so no later run tries to complete it. A beta is respun.

### Stopping publication

To stop the workflow publishing, set `skip: true` on the affected events by pull request.

Disabling the workflow is not a substitute: anyone with write access to the repository can re-enable it, while a `skip` has to pass a reviewed pull request.

### If nothing runs at all

GitHub disables scheduled workflows in a public repository after 60 days without repository activity, and a disabled workflow opens no issue. The symptom is that no scheduled run starts all day and the watch is silent too.

To confirm, run `gh workflow list --all` and look for the state `disabled_inactivity`, or open the workflow's page in the Actions tab, which shows an "Enable workflow" button. To recover:

1. Click "Enable workflow", or run `gh workflow enable publish-nuget.yml` and `gh workflow enable watch.yml`.
2. Publish by hand any event that was missed.

The `Scheduled runs stop on <date>` issue, opened once `main` has gone 45 days without a commit, is the early warning for this.

## Repository layout

| Path | Content |
|---|---|
| `calendar.json` | The release events. |
| `config/`, `assets/` | `repos.json` lists the 16 repositories and their package IDs, which are listed again in `scripts/Test-Policy.py`. `assets/` holds the icon and default licence packed into every package. |
| `.github/workflows/` | `publish-nuget.yml` (the release), `watch.yml` (the daily check) and `pr-checks.yml` (the checks on every pull request to `main`). |
| `scripts/` | What the workflow jobs run, and the calendar and policy checks. The build script refuses to run outside GitHub Actions, because it deletes `C:\ProgramData\BHoM`. |
| `tests/` | Offline tests for the scripts and workflows, with their samples. |

## Running the tests

The tests need PowerShell and Python 3 with PyYAML, and none of them touches the network or publishes anything.

```
pwsh ./tests/Invoke-OfflineTests.ps1
python -m pip install --require-hashes --no-deps --only-binary :all: -r scripts/requirements-policy.txt
python -m unittest discover --start-directory tests --pattern "*_test.py"
python scripts/Test-Policy.py
pwsh ./scripts/Test-Calendar.ps1
```

When running them locally:

- On Windows PowerShell 5.1, replace `pwsh` with `powershell -File`.
- The push-step tests are skipped unless `bash`, `jq` and `sha256sum` are available, and the tests of the "Check files against the validated list" step also need `unzip`.
- `tests/PinnedCommit.Live.ps1` calls the GitHub API, so it is not one of these and is run by hand.
