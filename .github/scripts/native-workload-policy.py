#!/usr/bin/env python3
"""Bind immutable GitHub change scope and select the qualification lanes."""

import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.request import Request, urlopen
from zipfile import BadZipFile, ZipFile


SHA = re.compile(r"[a-f0-9]{40}")
SELECTOR = re.compile(r"\w+Tests/test\w+")
APP_TESTS = "app/VoodooTrackerX/VoodooTrackerXTests/"
AUTHORITY_DOCS = {
    "docs/native-qualification.md", "docs/roadmap.md", "docs/testing.md",
    "docs/dev-session-bootstrap.md", "docs/format-changes.md",
}


def require(condition, message):
    """Refuse unverifiable inputs without emitting a reduced decision."""
    if not condition:
        raise ValueError(message)


def digest(value):
    """Digest a canonical JSON value."""
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def git(*args):
    """Read local Git objects without allowing external diff programs."""
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def sha(value):
    """Validate an explicit full commit identity."""
    require(isinstance(value, str) and SHA.fullmatch(value), "invalid commit SHA")
    return value


def request(route, limit):
    """Read a bounded GitHub response with credentials confined to the API host."""
    repo = os.environ["GITHUB_REPOSITORY"]
    require(bool(re.fullmatch(r"[\w.-]+/[\w.-]+", repo)), "invalid repository")
    req = Request(f"https://api.github.com/repos/{repo}/{route}", headers={
        "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"})
    req.add_unredirected_header("Authorization", f"Bearer {os.environ['GH_TOKEN']}")
    with urlopen(req, timeout=20) as response:
        data = response.read(limit + 1)
    require(len(data) <= limit, "truncated API response")
    return data


def api_get(route):
    """Read authenticated GitHub metadata with the job's read-only token."""
    return json.loads(request(route, 8_000_000))


def download_receipt(artifact):
    """Read the single bounded receipt member without extracting an archive."""
    with ZipFile(io.BytesIO(request(f"actions/artifacts/{int(artifact)}/zip", 250_000))) as archive:
        entries = archive.infolist()
        require(len(entries) == 1 and entries[0].filename == "qualification.json"
                and entries[0].file_size <= 100_000, "invalid qualification artifact")
        return json.loads(archive.read(entries[0]))


def documentation(path):
    """Recognize canonical documentation paths."""
    return path == "README.md" or (path.startswith("docs/") and path.endswith(".md")
        and "\\" not in path and not any(ord(c) < 32 for c in path)
        and all(part not in ("", ".", "..") for part in path.split("/")))


def authority_doc(path):
    """Identify documentation whose hunks can change admission or existing contracts."""
    return (path in AUTHORITY_DOCS or path.startswith(("docs/decisions/", "docs/design/"))
            or path in {"docs/xm-effect-support.md", "docs/ft2-xm-closure-matrix.md"})


def changes(before, after):
    """Read paths, modes and blob IDs from an immutable, two-sided Git comparison."""
    rows = git("diff", "--no-ext-diff", "--raw", "-z", "--no-abbrev", "-M", before, after)
    entries = iter(rows.decode().rstrip("\0").split("\0") if rows else ())
    result = []
    for entry in entries:
        old_mode, new_mode, old_blob, new_blob, kind = entry.removeprefix(":").split()
        path = next(entries)
        previous = path if kind[0] != "A" else None
        current = (next(entries) if kind.startswith("R") else path) if kind[0] != "D" else None
        result.append([kind[0], previous, current, old_mode, new_mode, old_blob, new_blob])
    return result


def snapshot(pr):
    """Bind the live PR metadata that can affect selection."""
    count = pr["changed_files"]
    require(type(count) is int and 0 < count <= 3000, "unverifiable PR file count")
    repositories = tuple((pr[role].get("repo") or {}).get("full_name") for role in ("head", "base"))
    return (sha(pr["base"]["sha"]), sha(pr["head"]["sha"]), count, pr["state"],
            pr["merge_commit_sha"], pr.get("body"), *repositories)


def checked_pr(number, base, head, integration, diff, event, fetch):
    """Match all PR file pages to Git and re-read PR identity to catch races."""
    require(type(number) is int and number > 0, "invalid PR number")
    path = f"pulls/{number}"
    pr = fetch(path)
    live = snapshot(pr)
    require(live[:2] == (base, head), "PR identity changed")
    if event == "pull_request":
        require(live[3:5] == ("open", integration), "live PR integration changed")
    else:
        require(live[3:5] == ("closed", integration) and pr["merged"] is True, "unadmitted merge")
    repository = os.environ["GITHUB_REPOSITORY"]
    require(all(isinstance(repo, str) and repo.casefold() == repository.casefold()
                for repo in live[-2:]), "PR checkout is outside the selected repository")
    count = live[2]
    listing = []
    for page in range(1, (count + 99) // 100 + 1):
        chunk = fetch(f"{path}/files?per_page=100&page={page}")
        require(isinstance(chunk, list) and len(chunk) == min(100, count - len(listing)), "partial PR file page")
        for row in chunk:
            kind = {"added": "A", "removed": "D", "modified": "M", "renamed": "R"}[row["status"]]
            name = row["filename"]
            old = row.get("previous_filename")
            require((kind == "R") == (isinstance(old, str) and bool(old)), "invalid rename")
            listing.append((kind, old if kind == "R" else name if kind != "A" else None,
                            name if kind != "D" else None))
    parents = git("merge-base", "--all", base, head).decode().splitlines()
    require(len(parents) == 1, "ambiguous merge base")
    authored = {tuple(row[:3]) for row in changes(parents[0], head)}
    require(len(listing) == len(set(listing)) == len(authored)
            and set(listing) == authored == {tuple(row[:3]) for row in diff}, "PR and Git diffs disagree")
    require(snapshot(fetch(path)) == live, "PR changed during pagination")
    return pr, parents[0]


def status_review(pr, plan, fetch):
    """Require a maintainer receipt for status-only hunks in authority documents."""
    owner = os.environ["GITHUB_REPOSITORY"].split("/")[0]
    declaration = "VTX-STATUS-ONLY " + " ".join(plan[key] for key in ("base", "head", "tree", "diff"))
    comments = fetch(f"issues/{pr['number']}/comments?per_page=100")
    return isinstance(comments, list) and any(
        item["user"]["login"] == owner and item["author_association"] == "OWNER"
        and item["body"].strip() == declaration for item in comments)


def added_app_cases(paths, before, source):
    """Allow only named additions to existing leaf XCTest files for a focused plan."""
    selectors = set()
    for path in paths:
        klass = Path(path).stem
        require(klass.endswith("Tests") and klass != "VoodooTrackerXTests" and path.endswith(".swift")
                and "/" not in path.removeprefix(APP_TESTS), "unknown leaf XCTest file")
        old = git("show", f"{before}:{path}").decode()
        require(re.findall(r"(?m)^(?:final )?class (\w+): XCTestCase", old) == [klass],
                "mixed or shared test ownership")
        patch = git("diff", "--no-ext-diff", "--no-color", "--unified=0", before, source, "--", path).decode()
        require(not any(line.startswith("-") and not line.startswith("--- ") for line in patch.splitlines()),
                "existing test changed")
        names = re.findall(r"(?m)^\+\s+(?:@MainActor\s+)?func (test\w+)\(", patch)
        require(bool(names), "leaf test addition lacks a named case")
        selectors.update(f"{klass}/{name}" for name in names)
    return selectors


def focused_plan(pr, plan, paths, groups):
    """Apply the trusted coverage floors to a reviewable, exact-tree scope declaration."""
    block = re.findall(r"<!-- vtx-qualification\s*\n(.*?)\n-->", pr.get("body") or "", re.S)
    require(len(block) == 1, "focused scope declaration unavailable")
    review = json.loads(block[0])
    require(all(review.get(key) == plan[key] for key in ("base", "head", "tree")),
            "focused declaration has stale source")
    selected = review["groups"]
    require(isinstance(selected, list) and selected and len(selected) == len(set(selected)),
            "invalid focused groups")
    production = {path for path in paths if not path.startswith(APP_TESTS) and not documentation(path)}
    require(production and set(review["symbols"]) == production
            and all(isinstance(names, list) and names and all(isinstance(name, str) and name.strip() for name in names)
                    for names in review["symbols"].values())
            and isinstance(review["reachability"], str) and review["reachability"].strip(), "missing reachability proof")
    owners = [groups[name] for name in selected]
    sources = {path for group in owners for path in group.get("sources", [])}
    require(production <= sources, "change reaches a source outside approved focused groups")
    inherited = {name for group in owners for name in group.get("includes", [])}
    owners += [groups[name] for name in inherited]
    cases = added_app_cases(sorted(path for path in paths if path.startswith(APP_TESTS)), plan["base"], plan["source"])
    require(cases == set(review["cases"]) and all(SELECTOR.fullmatch(case) for case in cases),
            "leaf test roster is incomplete")
    risk = max(group["risk"] for group in owners)
    require(risk == "B" or cases, "document or audio scope needs a named real-entry regression")
    return dict(risk=risk, reason="focused-scope-requires-merge-review", groups=selected,
                **{kind: sorted({case for group in owners for case in group.get(kind, [])} |
                                (cases if kind == "app" else set())) for kind in ("app", "asan", "package")})


def source_for(kind, event, ref, workflow_sha, requested):
    """Choose the exact source independently of the checkout expression."""
    if kind == "workflow_dispatch":
        require(ref == "refs/heads/main" and requested == event["inputs"]["candidate_sha"],
                "dispatch must bind the exact candidate from main")
        return sha(requested)
    require(not requested or (kind == "schedule" and requested == workflow_sha), "unexpected call input")
    if kind == "push":
        require(ref == event["ref"] == "refs/heads/main" and workflow_sha == event["after"],
                "push source mismatch")
    else:
        require(kind in {"pull_request", "schedule"}, "unsupported workflow event")
    return sha(workflow_sha)


def scope(kind, event, source, manifest, incumbent, policy, fetch=api_get):
    """Return a conservative plan for an already verified checkout."""
    tree, *parents = git("show", "-s", "--format=%T %P", source).decode().split()
    plan = dict(schema=2, event=kind, source=source, tree=tree, base=source, head=source, pr=None,
                policy=policy, incumbent=incumbent, risk="E", reason="full-exact-source",
                groups=[], app=[], asan=[], package=[], diff=None)
    if kind in {"schedule", "workflow_dispatch"}:
        return plan
    if kind == "pull_request":
        base = sha(event["pull_request"]["base"]["sha"])
        head = sha(event["pull_request"]["head"]["sha"])
        require(parents == [base, head], "checkout is outside the event's ordered parents")
    try:
        if kind == "pull_request":
            number = event["number"]
        else:
            base = sha(event["before"])
            require(event["forced"] is False and parents and parents[0] == base, "direct or non-linear push")
            related = fetch(f"commits/{source}/pulls?per_page=100")
            require(len(related) == 1 and related[0]["merge_commit_sha"] == source, "push lacks a unique merged PR")
            number = related[0]["number"]
            merged = fetch(f"pulls/{number}")
            require(merged["merged_by"]["login"] == os.environ["GITHUB_REPOSITORY"].split("/")[0],
                    "push merge lacks maintainer authority")
            head = sha(merged["head"]["sha"])
            require(parents in ([base], [base, head]), "unverified merge parent sequence")
        diff = changes(base, source)
        plan.update(base=base, head=head, diff=digest(diff))
        pr, merge_base = checked_pr(number, base, head, source, diff, kind, fetch)
        plan.update(pr=number, merge_base=merge_base)
        require(all(row[0] in "AMDR" and row[3] in {"000000", "100644"}
                    and row[4] in {"000000", "100644"} for row in diff), "nonregular change")
        paths = {path for row in diff for path in row[1:3] if path is not None}
        require(paths, "empty qualification scope")
        if incumbent:
            plan["reason"] = "incumbent-adoption"
        elif any(authority_doc(path) for path in paths) and not status_review(pr, plan, fetch):
            plan["reason"] = "authority-document-review-required"
        elif all(map(documentation, paths)):
            plan.update(risk="A", reason="verified-documentation")
        else:
            plan.update(focused_plan(pr, plan, paths, manifest["groups"]))
    except (KeyError, ValueError, TypeError, OSError, StopIteration, subprocess.SubprocessError):
        plan["reason"] = "unverified-or-full-risk-scope"
    return plan


def credit_for(plan, fetch=api_get, download=download_receipt):
    """Find an authenticated completed PR attempt with equivalent integration inputs."""
    if plan["event"] != "push" or plan["risk"] == "A" or plan["pr"] is None:
        return None
    try:
        runs = fetch(f"actions/workflows/basic-checks.yml/runs?event=pull_request&head_sha={plan['head']}&per_page=10")
        for run in runs["workflow_runs"]:
            if run["event"] != "pull_request" or run["head_sha"] != plan["head"] or run["conclusion"] != "success":
                continue
            run_id, attempt = int(run["id"]), int(run["run_attempt"])
            name = f"vtx-qualification-{run_id}-{attempt}"
            artifacts = fetch(f"actions/runs/{run_id}/artifacts?name={name}&per_page=10")["artifacts"]
            require(len(artifacts) == 1 and artifacts[0]["name"] == name and not artifacts[0]["expired"],
                    "missing qualification receipt")
            receipt = download(artifacts[0]["id"])
            actual = receipt["plan"]
            keyset = ("tree", "base", "head", "pr", "merge_base", "diff", "policy", "risk",
                      "groups", "app", "asan", "package")
            if any(actual[key] != plan[key] for key in keyset):
                continue
            integration = fetch(f"git/commits/{sha(actual['source'])}")
            require(integration["sha"] == actual["source"] and integration["tree"]["sha"] == plan["tree"]
                    and [parent["sha"] for parent in integration["parents"]] == [plan["base"], plan["head"]],
                    "credited integration object is unverified")
            require(receipt["run"] == run_id and receipt["attempt"] == attempt and receipt["passed"] is True
                    and actual["event"] == "pull_request" and actual.get("credit") is None
                    and receipt["mac"]["profile"] and receipt["mac"]["tree"] == plan["tree"],
                    "incomplete executed qualification receipt")
            if plan["risk"] in "EF":
                require(receipt["rowstack"]["profile"] and receipt["rowstack"]["tree"] == plan["tree"],
                        "missing bound ROWSTACK1 evidence")
            require(plan["incumbent"] == actual["incumbent"] or (
                actual["incumbent"] is True and plan["risk"] == "E" and receipt["mac"]["incumbent_baseline"] is True),
                "incumbent execution is outside the reviewable adoption delta")
            jobs = fetch(f"actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100")
            expected = {"scope", "macos-checks", "qualification"}
            if plan["risk"] in "EF":
                expected.add("ROWSTACK1 arm64 ASan default worker")
            names = [job["name"] for job in jobs["jobs"]]
            require(len(names) == len(set(names)) == jobs["total_count"]
                    and all(any(job["name"] == name and job["conclusion"] == "success"
                                and job["runner_id"] and job["steps"] for job in jobs["jobs"]) for name in expected),
                    "required result did not execute successfully")
            return {"run": run_id, "attempt": attempt, "source": actual["source"], "tree": plan["tree"],
                    "jobs": {job["name"]: job["id"] for job in jobs["jobs"] if job["name"] in expected},
                    "profile": receipt["mac"]["profile"]}
    except (KeyError, ValueError, TypeError, OSError, BadZipFile):
        pass
    return None


def main():
    """Publish the source-bound plan using workflow outputs and a scoped receipt."""
    kind = os.environ["GITHUB_EVENT_NAME"]
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    source = source_for(kind, event, os.environ["GITHUB_REF"], os.environ["GITHUB_SHA"],
                        os.environ.get("VTX_CANDIDATE_SHA", ""))
    require(git("rev-parse", "HEAD").decode().strip() == source, "checkout changed before scope classification")
    manifest = json.loads(Path(os.environ["VTX_MANIFEST"]).read_text())
    require(manifest["schema"] == 1, "unsupported selector manifest")
    plan = scope(kind, event, source, manifest, os.environ["VTX_INCUMBENT"] == "true", os.environ["VTX_POLICY_DIGEST"])
    credit = credit_for(plan)
    if credit:
        plan["credit"] = credit
    text = json.dumps(plan, sort_keys=True, separators=(",", ":"))
    Path(os.environ["VTX_PLAN_PATH"]).write_text(text + "\n")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        output.write(f"plan={text}\nmac={str(plan['risk'] != 'A' and not credit).lower()}\n"
                     f"rowstack={str(plan['risk'] in 'EF' and not credit).lower()}\n")


if __name__ == "__main__":
    main()
