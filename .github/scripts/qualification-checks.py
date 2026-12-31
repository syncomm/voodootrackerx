#!/usr/bin/env python3
"""Run and verify the hosted qualification checks for an immutable plan."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import posixpath
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit
from urllib.request import Request, urlopen


APP = "VoodooTrackerXTests"
PRODUCTS = Path("build/Build/Products")
APP_IMAGE = PRODUCTS / "Debug/VoodooTrackerX.app/Contents/MacOS/VoodooTrackerX"
TESTS_IMAGE = PRODUCTS / f"Debug/{APP}.xctest/Contents/MacOS/{APP}"
PROJECT = "app/VoodooTrackerX/VoodooTrackerX.xcodeproj"
RESULT_BUNDLE = "ordinary.xcresult"
FENCE = chr(96) * 3
INLINE_LINK = re.compile(r"!?\[[^\]\n]*\]\(\s*(?:<([^>\n]+)>|([^()\s]+))")
LINK_DEFINITION = re.compile(r"(?m)^\s{0,3}\[[^\]\n]+\]:\s*<?([^>\s]+)")


def require(condition, message):
    """Reject incomplete or mismatched execution evidence."""
    if not condition:
        raise ValueError(message)


def output(*command):
    """Read the output of a checked tool invocation."""
    return subprocess.check_output(command, text=True).strip()


def file_sha(path):
    """Hash an actual image or result file."""
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def roster_receipt(cases):
    """Bind sorted, unique XCTest or SwiftPM method names."""
    names = sorted(cases)
    require(names and len(names) == len(set(names)), "empty or duplicate executed roster")
    return {"count": len(names), "sha256": hashlib.sha256(("\n".join(names) + "\n").encode()).hexdigest()}


def markdown_parts(markdown):
    """Collect relative link sources and GitHub-style heading and explicit anchors."""
    text = re.sub(r"(?ms)^ {0,3}(?:\x60{3,}|~{3,}).*?^ {0,3}(?:\x60{3,}|~{3,})[ \t]*$", "", markdown)
    text = re.sub(r"(?s)<!--.*?-->", "", text)
    anchors = set(re.findall(r'(?i)\b(?:id|name)=["\']([^"\']+)["\']', text))
    headings = list(re.findall(r"(?m)^ {0,3}#{1,6}[ \t]+(.+?)[ \t]*#*[ \t]*$", text))
    headings.extend(re.findall(r"(?m)^([^\n]+)\n {0,3}(?:={2,}|-{2,})[ \t]*$", text))
    counts = {}
    for heading in headings:
        heading = INLINE_LINK.sub(lambda match: match[0].split("](", 1)[0].lstrip("!["), heading)
        slug = re.sub(r"[^\w\s-]", "", heading.lower()).strip().replace(" ", "-")
        index = counts.get(slug, 0)
        anchors.add(f"{slug}-{index}" if index else slug)
        counts[slug] = index + 1
    links = [match[0] or match[1] for match in INLINE_LINK.findall(text)]
    links += LINK_DEFINITION.findall(text)
    return links, anchors


def broken_links(revision):
    """Find local Markdown link failures against resolved Git paths and anchors."""
    files = set(subprocess.check_output(
        ["git", "ls-tree", "-r", "--name-only", "-z", revision]).decode().rstrip("\0").split("\0"))
    targets = files | {str(parent) for path in files for parent in Path(path).parents}
    docs = {path: markdown_parts(output("git", "show", f"{revision}:{path}")) for path in files
            if path == "README.md" or (path.startswith("docs/") and path.endswith(".md"))}
    bad = set()
    for path, (links, _) in docs.items():
        for link in links:
            target = urlsplit(link)
            if target.scheme or target.netloc or link.startswith("//"):
                continue
            relative = unquote(target.path)
            resolved = (posixpath.normpath(posixpath.join(posixpath.dirname(path), relative))
                        if relative and not relative.startswith("/") else relative.lstrip("/") or path)
            anchor = unquote(target.fragment)
            if (resolved not in targets or
                    (anchor and resolved in docs and anchor not in docs[resolved][1])):
                bad.add((path, link))
    return bad


def check_docs(base, source):
    """Fail on added broken links, including incoming links to moved targets."""
    new = broken_links(source) - broken_links(base)
    if new:
        for path, link in sorted(new):
            print(f"{path}: unresolved local link {link!r}", file=sys.stderr)
        raise ValueError("documentation introduced unresolved links or anchors")


def check_source(plan):
    """Verify source and tracked-file identity at every execution boundary."""
    require(output("git", "rev-parse", "HEAD") == plan["source"]
            and output("git", "rev-parse", "HEAD^{tree}") == plan["tree"]
            and not output("git", "status", "--porcelain", "--untracked-files=no"), "checkout identity changed")


def profile():
    """Record the actual toolchain and image backing a result."""
    return {
        "machine": output("uname", "-m"),
        "os": output("sw_vers", "-buildVersion"),
        "image": os.getenv("ImageOS", "local"),
        "image_version": os.getenv("ImageVersion", "local"),
        "xcode": output("xcodebuild", "-version"),
        "swift": output("swift", "--version"),
        "sdk": output("xcrun", "--sdk", "macosx", "--show-sdk-build-version"),
    }


def execute(argv, log=None):
    """Run a required gate and retain its raw output when requested."""
    print("+", " ".join(argv), flush=True)
    if log is None:
        subprocess.run(argv, check=True)
        return
    with Path(log).open("w") as evidence:
        process = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   text=True, errors="replace")
        for line in process.stdout:
            evidence.write(line)
            print(line, end="", flush=True)
        status = process.wait()
    if status:
        raise subprocess.CalledProcessError(status, argv)


def test_result(bundle, expected=None, *, arm64=False):
    """Decode xcresult and require exact passing names and execution architecture."""
    def read(kind):
        return json.loads(output("xcrun", "xcresulttool", "get", "test-results", kind, "--path", str(bundle)))

    summary, tests = read("summary"), read("tests")

    def visit(node):
        if node.get("nodeType") == "Test Case":
            name = node["nodeIdentifier"].removeprefix(APP + "/").removesuffix("()")
            require(node.get("result") == "Passed" and re.fullmatch(r"\w+Tests/test\w+", name),
                    f"unexpected XCTest result {name}")
            yield name
        for child in node.get("children", []):
            yield from visit(child)

    names = [name for node in tests["testNodes"] for name in visit(node)]
    receipt = roster_receipt(names)
    require(summary.get("totalTestCount") == summary.get("passedTests") == receipt["count"]
            and all(summary.get(key) == 0 for key in ("failedTests", "skippedTests", "expectedFailures")),
            "xcresult summary is incomplete or nonpassing")
    if arm64:
        require(bool(tests["devices"]) and all(device["architecture"] == "arm64" for device in tests["devices"]),
                "XCTest did not execute on arm64")
    if expected is not None:
        require(set(names) == set(expected) and len(names) == len(expected), "unexpected XCTest selectors")
    return names, receipt


def package_result(log, expected=None):
    """Require nonempty passing XCTest names in a SwiftPM invocation."""
    text = Path(log).read_text()
    rows = re.findall(r"(?m)^Test Case '-\[(?:\w+\.)?(\w+Tests) (test\w+)\]' (passed|failed|skipped)\b", text)
    names = [f"{klass}/{method}" for klass, method, _ in rows]
    receipt = roster_receipt(names)
    require(all(status == "passed" for _, _, status in rows)
            and bool(re.search(rf"Executed {len(names)} tests?, with 0 failures", text)), "incomplete SwiftPM result")
    if expected is not None:
        require(set(names) == set(expected) and len(names) == len(expected), "unexpected SwiftPM selectors")
    return receipt


def focused_inputs():
    """Identify and hash the exact focused build products, including an optional Debug dylib."""
    plans = list(PRODUCTS.glob("VoodooTrackerX*.xctestrun"))
    require(len(plans) == 1, "missing or ambiguous Xcode test plan")
    dylibs = list(APP_IMAGE.parent.glob("*.debug.dylib"))
    require(not dylibs or dylibs == [APP_IMAGE.with_suffix(".debug.dylib")],
            "unrelated or ambiguous application Debug dylib")
    paths = {"launcher": APP_IMAGE, "tests": TESTS_IMAGE, "app_code": dylibs[0] if dylibs else APP_IMAGE,
             "app_info": APP_IMAGE.parents[1] / "Info.plist", "tests_info": TESTS_IMAGE.parents[1] / "Info.plist",
             "xctestrun": plans[0]}
    identities = {}
    for path in set(paths.values()):
        require(path.is_file() and path.resolve() == path.absolute(), f"missing or aliased build product: {path}")
        stat = path.stat()
        identities[path] = (file_sha(path), stat.st_dev, stat.st_ino)
    return paths, {role: identities[path] for role, path in paths.items()}


def load_values(commands, command, field):
    """Read path values from one kind of Mach-O load command."""
    return re.findall(rf"(?m)^\s*cmd {command}\s*\n\s*cmdsize \d+\s*\n\s*{field} (.+) \(offset \d+\)$",
                      commands)


def verify_focused_images(paths, arch, *, native, asan):
    """Verify the app code selected by the launcher and the XCTest image."""
    for image, info in (("launcher", "app_info"), ("tests", "tests_info")):
        require(plistlib.loads(paths[info].read_bytes()).get("CFBundleExecutable") == paths[image].name,
                f"bundle executable does not match: {paths[info]}")
    if native:
        for path in {paths[role] for role in ("launcher", "app_code", "tests")}:
            require(output("xcrun", "lipo", "-archs", str(path)) == "arm64", f"non-native image: {path}")

    def inspect(path):
        return output("xcrun", "otool", "-arch", arch, "-l", str(path))

    launcher, app_code, tests = (paths[role] for role in ("launcher", "app_code", "tests"))
    launcher_commands = app_commands = inspect(launcher)
    launcher_debug_loads = [name for name in load_values(launcher_commands, "LC_LOAD_DYLIB", "name")
                            if name.endswith(".debug.dylib")]
    marker = re.findall(r"(?m)^\s*sectname __debug_dylib\s*\n\s*segname __TEXT$", launcher_commands)
    if app_code == launcher:
        require(not marker and not launcher_debug_loads, "launcher references a missing application Debug dylib")
    else:
        # Xcode embeds the entry image's filename and loads its matching install name.
        install_name = f"@rpath/{app_code.name}"
        require(len(marker) == 1 and launcher_debug_loads == [install_name],
                "application Debug dylib is not associated with the launcher")
        section = output("xcrun", "otool", "-arch", arch, "-X", "-s", "__TEXT", "__debug_dylib", str(launcher))
        words = [bytes.fromhex(word) for line in section.splitlines() for word in line.split()[1:]]
        if arch == "arm64":
            # otool prints full little-endian words and trailing bytes separately on arm64.
            require(all(len(word) in (1, 4) for word in words), "unexpected launcher Debug dylib word size")
            words = [word[::-1] for word in words]
        path_bytes = b"".join(words)
        require(path_bytes.removesuffix(b"\0") == app_code.name.encode(), "launcher Debug dylib path does not match")
        resolved = set()
        for rpath in load_values(launcher_commands, "LC_RPATH", "path"):
            base, _, tail = rpath.partition("/")
            directory = launcher.parent / tail if base in {"@loader_path", "@executable_path"} else Path(rpath)
            require(base in {"@loader_path", "@executable_path"} or directory.is_absolute(),
                    "unverifiable launcher runpath")
            candidate = directory / app_code.name
            if candidate.exists():
                resolved.add(candidate.resolve())
        require(resolved == {app_code.resolve()}, "launcher Debug dylib resolution is missing or ambiguous")
        app_commands = inspect(app_code)
        require(load_values(app_commands, "LC_ID_DYLIB", "name") == [install_name],
                "application Debug dylib install name does not match")

    tests_commands = inspect(tests)
    if asan:
        for image, commands in ((app_code, app_commands), (tests, tests_commands)):
            dependencies = load_values(commands, "LC_LOAD_DYLIB", "name")
            require(any(Path(name).name == "libclang_rt.asan_osx_dynamic.dylib" for name in dependencies),
                    f"ASan linkage was not verified: {image}")
            require("__asan_" in output("xcrun", "nm", "-arch", arch, "-u", str(image)),
                    f"ASan symbols were not verified: {image}")


def verify_focused_test_plan(path):
    """Verify that the generated plan runs the bound XCTest bundle."""
    plan = plistlib.loads(path.read_bytes())
    configurations = plan.get("TestConfigurations")
    targets = ([plan.get(APP, {})] if configurations is None else
               [target for config in configurations if config.get("IsEnabled", True)
                for target in config["TestTargets"]])
    bundle = TESTS_IMAGE.parent.parent.parent.relative_to(PRODUCTS)
    require(len(targets) == 1 and targets[0].get("TestBundlePath") == f"__TESTROOT__/{bundle}",
            "Xcode test plan does not identify the focused XCTest bundle")


def focused_app_check(plan, command, test_command, cases, bundle, *, arch, native, asan):
    """Build once, inspect the actual images, and run the bound plan without building."""
    check_source(plan)
    execute(command + ["build-for-testing"])
    paths, identities = focused_inputs()
    verify_focused_images(paths, arch, native=native, asan=asan)
    verify_focused_test_plan(paths["xctestrun"])
    require((paths, identities) == focused_inputs(), "focused test image or plan changed during inspection")
    check_source(plan)
    execute(test_command + ["-xctestrun", str(paths["xctestrun"]), "-resultBundlePath", str(bundle)] +
            [f"-only-testing:{APP}/{case}" for case in cases] + ["test-without-building"])
    require((paths, identities) == focused_inputs(), "focused test image or plan changed during execution")
    check_source(plan)
    images = {"binaries": [identities[key][0] for key in ("launcher", "tests")],
              "bundle_info": [identities[key][0] for key in ("app_info", "tests_info")],
              "xctestrun": identities["xctestrun"][0],
              "xctestrun_path": str(paths["xctestrun"].relative_to(PRODUCTS)),
              "app_code": {"path": str(paths["app_code"].relative_to(PRODUCTS)),
                           "sha256": identities["app_code"][0]}}
    return test_result(bundle, cases, arm64=native)[1], images


def app_checks(plan, manifest, root):
    """Execute full ordinary Debug or one source-bound focused build and test plan."""
    check_source(plan)
    host = profile()
    native = plan["risk"] == "D"
    require(not native or host["machine"] == "arm64", "the focused audio lane requires native arm64")
    dest = "platform=macOS,arch=arm64" if native else "platform=macOS"
    xcode = ["xcodebuild", "-project", PROJECT, "-scheme", "VoodooTrackerX", "-configuration", "Debug",
             "-destination", dest, "-derivedDataPath", "build", "CODE_SIGNING_ALLOWED=NO"]
    full = plan["risk"] in "EF"
    images = {}

    def select(settings, cases, label):
        test_command = ["xcodebuild", "-destination", dest, "-derivedDataPath", "build", "CODE_SIGNING_ALLOWED=NO"]
        result, images[label] = focused_app_check(
            plan, xcode + settings, test_command + settings, cases, root / f"{label}.xcresult",
            arch=host["machine"], native=native, asan=bool(settings))
        return result

    results = {}
    if full:
        bundle = root / RESULT_BUNDLE
        exclusions = [] if plan["incumbent"] else manifest["host_debug"]
        execute(xcode + ["-resultBundlePath", str(bundle)] +
                [f"-skip-testing:{APP}/{case}" for case in exclusions] + ["test"])
        names, results["app"] = test_result(bundle)
        images["app"] = [file_sha(image) for image in (APP_IMAGE, TESTS_IMAGE)]
        require(not (set(names) & set(exclusions)), "relocated host selectors executed in ordinary Debug")
        if plan["incumbent"] or output("git", "rev-parse", "HEAD:app", "HEAD:tests").split() == manifest["app_test_trees"]:
            key = "ordinary_app_baseline" if plan["incumbent"] else "ordinary_app_relocated"
            require(results["app"] == manifest[key], "ordinary app baseline roster changed")
    else:
        results["app"] = select([], plan["app"], "focused")
        if plan["asan"]:
            results["asan"] = select(["-enableAddressSanitizer", "YES", "-enableThreadSanitizer", "NO"],
                                     plan["asan"], "focused-asan")
        if plan["package"]:
            package_log = root / "focused-package.log"
            selector = "|".join(re.escape(case) + "$" for case in plan["package"])
            execute(["swift", "test", "-c", "debug", "--filter", selector], package_log)
            results["package"] = package_result(package_log, plan["package"])
    check_source(plan)
    require(host == profile(), "toolchain or runner changed during testing")
    return {"source": plan["source"], "tree": plan["tree"], "profile": host, "results": results,
            "images": images, "incumbent_baseline": plan["incumbent"] and full}


def emit(name, value):
    """Save a compact workflow output."""
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as stream:
        stream.write(f"{name}={json.dumps(value, separators=(',', ':'))}\n")


def qualification_summary(needs, root):
    """Report actual required job outcomes and publish reusable execution evidence."""
    scope = needs["scope"]
    if scope["result"] != "success" or not scope["outputs"].get("plan"):
        print("## Qualification blocked\n\nA verified scope plan is unavailable.")
        return False
    plan = json.loads(scope["outputs"]["plan"])
    credit = plan.get("credit")
    required = set()
    if not credit and plan["risk"] != "A":
        required.add("macos-checks")
    if not credit and plan["risk"] in "EF":
        required.add("rowstack1-arm64-asan")
    summary = [f"## Qualification {plan['risk']}", "",
               f"Source {plan['source']} · {plan['reason']}"]
    if credit:
        summary.append(f"Credited from PR run {credit['run']}, attempt {credit['attempt']}, source {credit['source']}.")
    run, attempt = int(os.environ["GITHUB_RUN_ID"]), int(os.environ["GITHUB_RUN_ATTEMPT"])
    outcomes = {}
    if any(needs[key]["result"] == "cancelled" for key in required):
        try:
            url = f"https://api.github.com/repos/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{run}/attempts/{attempt}/jobs"
            request = Request(url, headers={"Authorization": f"Bearer {os.environ['GH_TOKEN']}"})
            with urlopen(request, timeout=10) as response:
                outcomes = {job["name"]: job for job in json.load(response)["jobs"]}
        except (KeyError, OSError, ValueError):
            pass
    rows = {}
    valid = True
    for key, name, label in [("macos-checks", "macos-checks", "mac"),
                             ("rowstack1-arm64-asan", "ROWSTACK1 arm64 ASan default worker", "rowstack")]:
        result = needs[key]["result"]
        raw = needs[key]["outputs"].get("receipt")
        detail = json.loads(raw) if raw else {}
        job = outcomes.get(name, {})
        if key in required:
            passed = (result == "success" and detail.get("tree") == plan["tree"]
                      and detail.get("source") == plan["source"] and detail.get("profile"))
            valid = valid and bool(passed)
            if passed:
                rows[label] = detail
                result = "passed"
            elif result == "cancelled" and job.get("runner_id") == 0 and job.get("steps") == []:
                result = "runner unacquired"
            else:
                result = {"failure": "executed red", "success": "unverified result"}.get(result, result)
        else:
            valid = valid and result == "skipped"
            result = ("credited" if credit and (label == "mac" or plan["risk"] in "EF")
                      else "unrun by scope") if result == "skipped" else "unexpected execution"
        summary.append(f"- {name} · {result}")
    if plan["risk"] in "BCD":
        summary.append("Maintainer review verifies the declared reachability and named behavior coverage.")
    (root / "qualification.json").write_text(json.dumps(dict(plan=plan, run=run, attempt=attempt,
                                                              passed=valid, **rows), sort_keys=True))
    print("\n".join(summary))
    return valid


def main():
    """Dispatch workflow operations on the already bound event source."""
    action = sys.argv[1]
    if action == "docs":
        require(len(sys.argv) == 6 and sys.argv[2] == "--base" and sys.argv[4] == "--source",
                "expected docs --base SHA --source SHA")
        require(all(re.fullmatch(r"[a-f0-9]{40}", item) for item in (sys.argv[3], sys.argv[5])), "invalid docs commits")
        check_docs(sys.argv[3], sys.argv[5])
        return
    root = Path(os.environ["VTX_EVIDENCE"])
    root.mkdir(parents=True, exist_ok=True)
    if action == "summary":
        if not qualification_summary(json.loads(os.environ["VTX_RESULTS"]), root):
            sys.exit(1)
        return
    plan = json.loads(os.environ["VTX_PLAN"])
    manifest = json.loads(Path(os.environ["VTX_MANIFEST"]).read_text())
    if action == "app":
        receipt = app_checks(plan, manifest, root)
        (root / "app.json").write_text(json.dumps(receipt))
    elif action == "ordinary-receipt":
        check_source(plan)
        receipt = json.loads((root / "app.json").read_text())
        require(receipt["profile"] == profile(), "ordinary tools changed during package execution")
        if plan["risk"] in "EF":
            for target in ("parser", "render"):
                receipt["results"][target] = package_result(root / f"{target}.log")
                if plan["incumbent"] or output("git", "rev-parse", "HEAD:tests") == manifest["app_test_trees"][1]:
                    require(receipt["results"][target] == manifest["ordinary_package_baseline"][target],
                            "ordinary package baseline roster changed")
        emit("receipt", receipt)
    elif action == "rowstack-receipt":
        check_source(plan)
        native = profile()
        require(native["machine"] == "arm64", "ROWSTACK1 requires native arm64")
        image = Path(f"build/Build/Products/Debug/{APP}.xctest/Contents/MacOS/{APP}")
        require("libclang_rt.asan_osx_dynamic" in output("xcrun", "otool", "-L", str(image)),
                "ROWSTACK1 image lacks ASan linkage")
        _, roster = test_result(root / "rowstack1-arm64-asan.xcresult", [manifest["rowstack"]], arm64=True)
        emit("receipt", {"source": plan["source"], "tree": plan["tree"], "profile": native,
                         "roster": roster, "image_sha256": file_sha(image)})
    else:
        raise ValueError("unknown qualification action")


if __name__ == "__main__":
    main()
