#!/usr/bin/env python3
"""Read-only V15 preservation audit for Batch 04 gate P2.

Covers four preservation contracts without building, signing or packaging:
  * C ABI: pin the public header digest, compile a layout probe against the
    canonical header and linked native core, and compare structure layout,
    enum values and the complete exported symbol set with the checked-in
    manifest.
  * Swift/ObjC reflection: enumerate NSObject/@objc/selector use, reject
    string-based dynamic lookups, verify WKScriptMessageHandler names against
    the bundled legacy bridge and pin the approved `#if DEBUG` guard sites.
  * License/notice preservation: reuse the canonical static resource
    membership audit and verify package dependency metadata plus asset lock
    license records are not silently removed. Complete third-party clearance
    is explicitly not claimed.
  * Diagnostics: verify release settings keep external dSYM symbolication and
    production journals out of DEBUG guards, and record the journal markers
    that the protection readiness report checks inside the actual binary.

This audit is source/app read-only. Regenerating the ABI manifest is an
explicit maintainer action with `--emit-abi-manifest`; ordinary CI never writes.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

SCHEMA = "nyc-v15-preservation-audit.v1"
ABI_SCHEMA = "nyc-v15-c-abi-manifest.v1"
HEADER = "Engine/Native/Interop/NYCNativeCore.h"
CORE = ("Engine/Native/World/NYCNativeCore.cpp", "Engine/Native/World/NYCTraffic.cpp")
MANIFEST = "Tools/CI/v15-abi-manifest.json"
ALLOWED_LICENSES = {"CC0-1.0", "CC-BY-SA-4.0", "CMU Motion Capture Database terms", "MIT"}
BASELINE_LICENSE_FIELDS = 162
PINNED_NOTICE_IDENTITIES = {
    "Attribution.txt": (845, "491daf723d148a04e89bbb1301078a572c2ea51d0e7836b21749ffe328429e90"),
    "Slop-New-York-LICENSE.txt": (1064, "4055bb326062de5f065b294022ebdc54cdcc3954f8499d4f1d19b8c86a4dd7e8"),
    "Three.js-LICENSE.txt": (1081, "8b378ebe60e2fe500158cb0ac71cb5e8b7d92953c2abcc63a0eb90499653b5bc"),
}
DEBUG_GUARD_ALLOWLIST = {
    "Apps/NYC-iOS/NYCGameBridge.swift": 1,
    "Apps/NYC-iOS/NYCWebView.swift": 2,
    "Apps/NYC-iOS/NativeV8/NYCV15PlayPanel.swift": 1,
    "Apps/NYC-iOS/Runtime/NYCV7DebugScreen.swift": 1,
}
DIAGNOSTIC_SOURCES = (
    "Apps/NYC-iOS/NYCGameBridge.swift",
    "Apps/NYC-iOS/NativeV8/NYCV8Runtime.swift",
    "Apps/NYC-iOS/NativeV8/NYCV8Performance.swift",
    "Apps/NYC-iOS/NativeV8/NYCV8Preview.swift",
)
DIAGNOSTIC_MARKERS = ("v15CorePipeline", "v15StartupStage", "v15RenderPass", "v15ActorFrame")
EXPECTED_SETTING_LINES = (
    "SWIFT_OPTIMIZATION_LEVEL: \"-O\"",
    "DEAD_CODE_STRIPPING: YES",
    "DEBUG_INFORMATION_FORMAT: dwarf-with-dsym",
    "ENABLE_TESTABILITY: NO",
)
FORBIDDEN_HEADER_TOKENS = ("unsigned", "long", "short", "signed", "size_t",
                           "intptr_t", "uintptr_t", "BOOL", "bool")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"),
                      ensure_ascii=False, allow_nan=False).encode()


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def regular_bytes(path, limit=32 * 1024 * 1024):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), "regular file required: " + str(path))
    size = path.stat().st_size
    require(0 < size <= limit, "file extent invalid: " + str(path))
    return path.read_bytes()


def load_tool(repo, name):
    path = Path(repo).resolve() / "Tools" / "CI" / (name + ".py")
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def parse_header(text):
    stripped = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    stripped = re.sub(r"//.*", "", stripped)
    structs = []
    for match in re.finditer(
            r"typedef\s+struct\s*(?:[A-Za-z_]\w*)?\s*\{([^{}]*)\}\s*([A-Za-z_]\w*)\s*;", stripped):
        body, name = match.group(1), match.group(2)
        fields = []
        for declaration in body.split(";"):
            declaration = declaration.strip()
            if not declaration:
                continue
            require(":" not in declaration, "bitfield is not a stable C ABI: " + name)
            field = re.match(
                r"(.+?)\s+([A-Za-z_]\w*(?:\s*,\s*\*?[A-Za-z_]\w*)*)$", declaration)
            require(field is not None, "unparsed struct field in " + name)
            field_type = field.group(1).strip()
            require(field_type.startswith("NYC") or field_type in
                    ("int32_t", "uint32_t", "uint64_t", "double", "float"),
                    "unexpected ABI field type in %s: %s" % (name, field_type))
            for item in field.group(2).split(","):
                fields.append((field_type, item.strip().lstrip("*")))
        structs.append((name, fields))
    enums = []
    for match in re.finditer(r"\benum\s*(?:[A-Za-z_]\w*)?\s*\{([^{}]*)\}\s*;", stripped):
        for part in match.group(1).split(","):
            part = part.strip()
            if not part:
                continue
            key = part.split("=", 1)[0].strip()
            require(re.fullmatch(r"[A-Z][A-Z0-9_]*", key) is not None,
                    "unexpected enum constant: " + key)
            enums.append(key)
    without_structs = re.sub(r"typedef\s+struct[^;]*;", "", stripped)
    functions = sorted(set(re.findall(r"\b(nyc_[a-z0-9_]+)\s*\(", without_structs)))
    return structs, sorted(set(enums)), functions


def header_hygiene(text):
    stripped = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    stripped = re.sub(r"//.*", "", stripped)
    problems = []
    if "#ifndef NYC_NATIVE_CORE_H" not in stripped or "#define NYC_NATIVE_CORE_H" not in stripped:
        problems.append("missing include guard")
    if "extern \"C\"" not in stripped:
        problems.append("missing extern C")
    if re.search(r"#\s*pragma\s+pack", text):
        problems.append("packed layout directive")
    for token in FORBIDDEN_HEADER_TOKENS:
        if re.search(r"\b" + token + r"\b", stripped):
            problems.append("non-fixed-width ABI token: " + token)
    includes = re.findall(r"#\s*include\s*<([^>]+)>", stripped)
    if includes != ["stdint.h"]:
        problems.append("unexpected header includes: " + ",".join(includes))
    if re.search(r"\bstatic\s+inline\b", stripped):
        problems.append("header-defined function threatens single ABI owner")
    return problems


def compiler_identity(compiler):
    try:
        done = subprocess.run([compiler, "--version"], capture_output=True,
                              text=True, timeout=20, check=False)
    except OSError:
        return "unknown"
    first = (done.stdout or done.stderr).splitlines()
    return first[0][:160] if first else "unknown"


def probe_abi(repo, header_text, structs, enums, functions, cache_dir=None):
    compiler = os.environ.get("CXX") or next(
        (name for name in ("clang++", "g++", "c++") if shutil.which(name)), None)
    require(compiler is not None, "no C++ compiler available for ABI probe")
    cache = Path(cache_dir).resolve() if cache_dir else None
    identity = compiler_identity(compiler)
    # Cache only objects compiled from the same native header closure. Both
    # current core units include headers within Engine/Native; conservatively
    # fingerprint every native header rather than guessing direct includes.
    native = Path(repo).resolve() / "Engine" / "Native"
    header_inputs = []
    for path in sorted(native.rglob("*")):
        if path.suffix in {".h", ".hh", ".hpp", ".hxx", ".inc", ".inl", ".ipp"}:
            header_inputs.append((path.relative_to(native).as_posix(),
                                  sha256_bytes(regular_bytes(path, 64 * 1024 * 1024))))
    compiler_path = str(Path(shutil.which(compiler) or compiler).resolve())
    cache_context = sha256_bytes(json.dumps(
        {"headers": header_inputs, "compiler": compiler_path, "version": identity,
         "environment": {key: os.environ.get(key, "") for key in (
             "PATH", "CPATH", "CPLUS_INCLUDE_PATH", "SDKROOT",
             "MACOSX_DEPLOYMENT_TARGET", "DEVELOPER_DIR")}},
        sort_keys=True, separators=(",", ":")).encode())
    probe_lines = [
        "#include <cstddef>",
        "#include <cstdint>",
        "#include <cstdio>",
        "#include \"NYCNativeCore.h\"",
        "int main() {",
    ]
    for name, _ in structs:
        probe_lines.append(
            f'  std::printf("struct\\t%s\\t%zu\\t%zu\\n", "{name}", sizeof({name}), alignof({name}));')
    for name, fields in structs:
        for _, field_name in fields:
            probe_lines.append(
                f'  std::printf("field\\t%s\\t%s\\t%zu\\n", "{name}", "{field_name}", '
                f'offsetof({name}, {field_name}));')
    for name in enums:
        probe_lines.append(f'  std::printf("enum\\t%s\\t%d\\n", "{name}", (int){name});')
    for name in functions:
        probe_lines.append(f'  std::printf("function\\t%s\\n", "{name}");')
    for index, name in enumerate(functions):
        probe_lines.append(f"  auto symbol_{index} = &{name}; (void)symbol_{index};")
    probe_lines.append("  return 0;")
    probe_lines.append("}")
    with tempfile.TemporaryDirectory(prefix="nyc-abi-") as scratch:
        scratch_path = Path(scratch)
        probe = scratch_path / "probe.cpp"
        probe.write_text("\n".join(probe_lines) + "\n", encoding="utf-8")
        objects = []
        compile_steps = [
            ([compiler, "-std=c++20", "-O0", "-Wall", "-Wextra", "-Werror",
              "-I", str(Path(repo).resolve() / Path(HEADER).parent), "-c", str(probe),
              "-o", str(scratch_path / "probe.o")], "probe"),
        ]
        cached_objects = []
        to_cache = []
        for index, source in enumerate(CORE):
            target = scratch_path / ("core%d.o" % index)
            source_bytes = regular_bytes(Path(repo).resolve() / source, 64 * 1024 * 1024)
            key = sha256_bytes(("probe-object-v2\n" + cache_context + "\n-std=c++20 -O0 -w\n" +
                                source + "\n" + sha256_bytes(source_bytes)).encode())
            cached = (cache / (key + ".o")) if cache is not None else None
            if cached is not None and cached.is_file() and not cached.is_symlink():
                cached_objects.append(str(cached))
                continue
            compile_steps.append(([compiler, "-std=c++20", "-O0", "-w", "-c",
                                   str(Path(repo).resolve() / source), "-o", str(target)],
                                  source))
            if cached is not None:
                cache.mkdir(parents=True, exist_ok=True)
                cached_objects.append(str(cached))
                to_cache.append((str(target), str(cached)))
            else:
                cached_objects.append(str(target))
        binary = scratch_path / "abi-probe"
        try:
            for command, label in compile_steps:
                done = subprocess.run(command, capture_output=True, text=True,
                                      timeout=180, check=False)
                require(done.returncode == 0,
                        "ABI probe compilation failed (%s): %s" % (label, done.stderr[-500:]))
            for staged, cached_name in to_cache:
                temporary = Path(cached_name + ".tmp-%d" % os.getpid())
                shutil.copyfile(staged, temporary)
                os.replace(temporary, cached_name)
            objects = [str(scratch_path / "probe.o")] + cached_objects
            done = subprocess.run([compiler] + objects + ["-o", str(binary)],
                                  capture_output=True, text=True, timeout=180, check=False)
            require(done.returncode == 0, "ABI symbol link failed: " + done.stderr[-500:])
            done = subprocess.run([str(binary)], capture_output=True, text=True,
                                  timeout=60, check=False)
            require(done.returncode == 0, "ABI probe execution failed")
        except subprocess.TimeoutExpired as error:
            raise ValueError("ABI probe timed out: " + str(error)) from error
        observed = {"structs": {}, "enums": {}, "functions": []}
        pending_order = []
        for line in done.stdout.splitlines():
            parts = line.split("\t")
            if parts[0] == "struct":
                _, name, size, align = parts
                observed["structs"][name] = {"size": int(size), "align": int(align), "fields": {}}
            elif parts[0] == "field":
                _, name, field, offset = parts
                observed["structs"][name]["fields"][field] = int(offset)
            elif parts[0] == "enum":
                _, name, value = parts
                observed["enums"][name] = int(value)
            elif parts[0] == "function":
                observed["functions"].append(parts[1])
        require(set(observed["structs"]) == {name for name, _ in structs},
                "ABI probe structure set mismatch")
        require(set(observed["enums"]) == set(enums), "ABI probe enum set mismatch")
        require(observed["functions"] == sorted(functions), "ABI probe function set mismatch")
        observed["functions"] = sorted(observed["functions"])
    return observed, compiler, compiler_identity(compiler)


def build_manifest(header_bytes, probe_result):
    return {
        "schema": ABI_SCHEMA,
        "header": HEADER,
        "headerSHA256": sha256_bytes(header_bytes),
        "structs": probe_result["structs"],
        "enums": probe_result["enums"],
        "functions": probe_result["functions"],
    }


def audit_reflection(repo):
    app_root = Path(repo).resolve() / "Apps" / "NYC-iOS"
    files = sorted(app_root.rglob("*.swift"))
    require(files, "Swift sources missing")
    objc_classes = []
    objc_members = []
    selectors = []
    string_lookups = []
    mirror_sites = []
    debug_guards = {}
    debug_sources = []
    registered = set()
    production_registered = set()
    js_post_names = set()
    for path in files:
        relative = path.relative_to(Path(repo).resolve()).as_posix()
        text = path.read_text(encoding="utf-8", errors="strict")
        first = next((line.strip() for line in text.splitlines() if line.strip()), "")
        if re.match(r"#if\s+\(?DEBUG\b|#if\s+\(DEBUG\b", first):
            debug_sources.append(relative)
        for match in re.finditer(r"\bclass\s+([A-Za-z_]\w*)\s*:\s*([^{]+)\{", text):
            bases = [part.strip() for part in match.group(2).split(",") if part.strip()]
            if any(re.match(r"^(?:NSObject|@unchecked\s+NSObject)$", base) for base in bases):
                objc_classes.append({"name": match.group(1), "file": relative,
                                     "bases": bases})
        for match in re.finditer(
                r"@objc\s+(?:(?:private|fileprivate|internal|public|open|final|override|"
                r"nonisolated|static|class)\s+)*(func|var|let)\s+([A-Za-z_]\w*)", text):
            objc_members.append({"file": relative, "kind": match.group(1),
                                 "name": match.group(2)})
        for match in re.finditer(
                r"#selector\(\s*([A-Za-z_][\w.]*)\.([A-Za-z_]\w*)\s*(?:\([^)]*\))?\s*\)", text):
            selectors.append({"file": relative, "type": match.group(1).split(".")[-1],
                              "method": match.group(2)})
        for match in re.finditer(
                r"NSClassFromString|NSSelectorFromString|\bSelector\s*\(|#keyPath|"
                r"value\s*\(\s*forKey|setValue\s*\(", text):
            line = text.count("\n", 0, match.start()) + 1
            string_lookups.append({"file": relative, "line": line, "token": match.group(0)})
        mirror_sites.extend(re.findall(r"\bMirror\s*\(", text))
        guards = len(re.findall(
            r"^[ \t]*#if\s+(?:DEBUG\b|\(DEBUG\b|\(?\s*DEBUG\s*\|\|)", text, flags=re.M))
        if guards:
            debug_guards[relative] = guards
        added_production = []
        for match in re.finditer(
                r"userContentController\.add(?:ScriptMessageHandler)?\(\s*[^,]+,\s*"
                r"(?:contentWorld:[^,]+,\s*)?name:\s*\"([^\"]+)\"", text):
            registered.add(match.group(1))
            if relative == "Apps/NYC-iOS/NYCWebView.swift":
                added_production.append(match.group(1))
        if added_production:
            production_registered.update(added_production)
        for match in re.finditer(r"messageHandlers\.([A-Za-z_]\w*)\.postMessage", text):
            js_post_names.add(match.group(1))
    class_names = {row["name"] for row in objc_classes}
    objc_names = {row["name"] for row in objc_members}
    unresolved = [row for row in selectors
                  if row["method"] not in objc_names or row["type"] not in class_names]
    production_text = (app_root / "NYCWebView.swift").read_text(encoding="utf-8")
    handler_dispatch = {name: production_text.count('"' + name + '"')
                        for name in sorted(registered)}
    city_html = regular_bytes(Path(repo).resolve() / "Assets" / "City" / "index.html",
                              64 * 1024 * 1024).decode("utf-8", "replace")
    handlers_in_city = sorted(name for name in registered if name in city_html)
    return {
        "swiftFileCount": len(files),
        "objcClasses": objc_classes,
        "objcMembers": objc_members,
        "selectors": selectors,
        "unresolvedSelectors": unresolved,
        "stringLookupSites": string_lookups,
        "mirrorSites": len(mirror_sites),
        "registeredHandlers": sorted(registered),
        "productionHandlers": sorted(production_registered),
        "handlerNameOccurrences": handler_dispatch,
        "postMessageHandlers": sorted(js_post_names),
        "handlersPresentInBundledCity": handlers_in_city,
        "debugGuards": dict(sorted(debug_guards.items())),
        "debugOnlySources": sorted(debug_sources),
    }


def read_project_setting_blocks(repo):
    text = regular_bytes(Path(repo).resolve() / "project.yml", 256 * 1024).decode("utf-8")
    lines = text.splitlines()
    blocks = {}
    for target in ("Release", "NativeRC"):
        for index, line in enumerate(lines):
            if line.strip() == target + ":" and line.startswith("        "):
                indent = len(line) - len(line.lstrip(" "))
                body = []
                for following in lines[index + 1:]:
                    if following.strip() and (len(following) - len(following.lstrip(" "))) <= indent:
                        break
                    body.append(following.strip())
                blocks[target] = body
                break
    return text, blocks


def read_lock_inventory(repo):
    rows = []
    total_fields = 0
    values = set()
    for path in sorted((Path(repo).resolve() / "Tools" / "CI").glob("*lock*.json")):
        data = regular_bytes(path, 4 * 1024 * 1024)
        text = data.decode("utf-8")
        found = re.findall(r'"license"\s*:\s*"([^"]+)"', text)
        total_fields += len(found)
        values.update(found)
        rows.append({"file": path.name, "bytes": len(data),
                     "sha256": sha256_bytes(data), "licenseFields": len(found),
                     "licenses": sorted(set(found))})
    return rows, total_fields, sorted(values)


def audit_license(repo, source_commit, app=None):
    membership = load_tool(repo, "v15-static-resource-membership")
    static = membership.inspect(Path(repo).resolve(), app=Path(app).resolve() if app else None,
                                source_commit=source_commit)
    package = json.loads(regular_bytes(Path(repo).resolve() / "package-lock.json",
                                       8 * 1024 * 1024))
    manifest = json.loads(regular_bytes(Path(repo).resolve() / "package.json", 256 * 1024))
    packages = package["packages"]
    production = {}
    pending = list((packages[""].get("dependencies") or {}).keys())
    seen = set()
    while pending:
        name = pending.pop()
        if name in seen:
            continue
        seen.add(name)
        key = "node_modules/" + name
        require(key in packages, "production dependency missing from lock: " + name)
        row = packages[key]
        production[name] = {k: row.get(k) for k in
                            ("version", "license", "resolved", "integrity")}
        pending.extend((row.get("dependencies") or {}).keys())
    dev_roots = list((packages[""].get("devDependencies") or {}).keys())
    dev_packages = sorted(key for key in packages
                          if key.startswith("node_modules/esbuild") or
                          key.startswith("node_modules/@esbuild/"))
    three = production.get("three")
    package_ok = (manifest.get("dependencies", {}).get("three") == "0.187.0"
                  and three is not None and three.get("version") == "0.187.0"
                  and three.get("license") == "MIT"
                  and three.get("resolved") == "https://registry.npmjs.org/three/-/three-0.187.0.tgz"
                  and isinstance(three.get("integrity"), str)
                  and three["integrity"].startswith("sha512-")
                  and len(three["integrity"]) > 60
                  and all(row.get("license") == "MIT" for row in production.values())
                  and all(packages[key].get("license") == "MIT" for key in dev_packages))
    locks, total_fields, values = read_lock_inventory(repo)
    provenance_doc = regular_bytes(Path(repo).resolve() / "Docs" / "SOURCE_PROVENANCE.md",
                                   512 * 1024).decode("utf-8")
    provenance_ok = ("MIT" in provenance_doc and "ODbL" in provenance_doc
                     and "Slop New York" in provenance_doc)
    return {
        "staticMembership": {
            "sourceInventoryVerified": static["sourceInventoryVerified"],
            "appMembershipVerified": static["appMembershipVerified"],
            "memberCount": static["memberCount"],
            "totalBytes": static["totalBytes"],
            "members": static["members"],
            "originalLicenseExact": static["originalLicenseExact"],
            "threeLicenseExact": static["threeLicenseExact"],
            "threeLicenseVersion": static["threeLicenseVersion"],
            "geographicAttributionPresent": static["geographicAttributionPresent"],
            "noticeLicenseComplete": static["noticeLicenseComplete"],
            "pendingLicenseReviews": static["pendingLicenseReviews"],
        },
        "packageClosure": {
            "productionRoots": sorted(manifest.get("dependencies", {})),
            "productionResolved": production,
            "developmentRoots": sorted(dev_roots),
            "developmentLockEntries": len(dev_packages),
            "developmentShippedInApp": False,
            "allLockedLicenseFieldsPresent": package_ok,
        },
        "assetLocks": {
            "locks": locks,
            "totalExplicitLicenseFields": total_fields,
            "licenseValues": values,
            "locksWithoutExplicitLicenseField": [row["file"] for row in locks
                                                  if row["licenseFields"] == 0],
        },
        "sourceProvenanceDoc": {
            "present": True,
            "bytes": len(provenance_doc.encode("utf-8")),
            "sha256": sha256_bytes(provenance_doc.encode("utf-8")),
            "claimsMitAndOdbl": provenance_ok,
        },
    }


def audit_diagnostics(repo):
    text, blocks = read_project_setting_blocks(repo)
    settings = {}
    problems = []
    for configuration in ("Release", "NativeRC"):
        body = blocks.get(configuration)
        if body is None:
            problems.append("missing configuration block: " + configuration)
            continue
        for line in EXPECTED_SETTING_LINES:
            if line not in body:
                problems.append("%s missing %s" % (configuration, line))
        conditions = [line for line in body if line.startswith("SWIFT_ACTIVE_COMPILATION_CONDITIONS:")]
        if configuration == "NativeRC":
            if not conditions or "NYC_V8_RC" not in conditions[0] or "DEBUG" in conditions[0]:
                problems.append("NativeRC compilation conditions must be NYC_V8_RC without DEBUG")
        elif conditions and "DEBUG" in conditions[0].split():
            problems.append("Release must not define DEBUG")
        settings[configuration] = {
            "optimization": "-O" if "SWIFT_OPTIMIZATION_LEVEL: \"-O\"" in body else "unknown",
            "deadCodeStripping": "DEAD_CODE_STRIPPING: YES" in body,
            "debugInformation": "DEBUG_INFORMATION_FORMAT: dwarf-with-dsym" in body,
            "testability": "ENABLE_TESTABILITY: NO" in body,
            "conditions": conditions[0].split(":", 1)[1].strip() if conditions else "",
        }
    required_sources = []
    missing_sources = []
    for relative in DIAGNOSTIC_SOURCES:
        path = Path(repo).resolve() / relative
        if path.is_file():
            required_sources.append(relative)
        else:
            missing_sources.append(relative)
    app_root = Path(repo).resolve() / "Apps" / "NYC-iOS"
    all_swift = "\n".join(path.read_text(encoding="utf-8", errors="replace")
                          for path in sorted(app_root.rglob("*.swift")))
    markers = {marker: ('"' + marker + '"') in all_swift for marker in DIAGNOSTIC_MARKERS}
    bridging = "SWIFT_OBJC_BRIDGING_HEADER: Engine/Native/Interop/NYCNativeCore.h" in text
    return {
        "configurations": settings,
        "bridgingHeaderConfigured": bridging,
        "requiredDiagnosticSources": required_sources,
        "missingDiagnosticSources": missing_sources,
        "journalMarkersInSource": markers,
        "settingsProblems": problems,
    }


def run_audit(repo, source_commit, app=None, cache_dir=None):
    repo = Path(repo).resolve()
    require(re.fullmatch(r"[0-9a-f]{40}", source_commit) is not None, "exact source commit required")
    header_bytes = regular_bytes(repo / HEADER, 4 * 1024 * 1024)
    header_text = header_bytes.decode("utf-8")
    structs, enums, functions = parse_header(header_text)
    hygiene = header_hygiene(header_text)
    observed, compiler, compiler_version = probe_abi(
        repo, header_text, structs, enums, functions, cache_dir=cache_dir)
    generated_manifest = build_manifest(header_bytes, observed)
    manifest = json.loads(regular_bytes(repo / MANIFEST, 4 * 1024 * 1024))
    manifest_digest = sha256_bytes(canonical(manifest))
    generated_digest = sha256_bytes(canonical(generated_manifest))
    abi_exact = manifest == generated_manifest
    silgen = sorted(set(re.findall(
        r"@_silgen_name\(\s*\"([^\"]+)\"\s*\)",
        "\n".join(path.read_text(encoding="utf-8", errors="replace")
                  for path in sorted((repo / "Apps" / "NYC-iOS").rglob("*.swift"))))))
    silgen_unresolved = [name for name in silgen if name not in set(functions)]
    reflection = audit_reflection(repo)
    license_result = audit_license(repo, source_commit, app)
    diagnostics = audit_diagnostics(repo)
    project_text, _ = read_project_setting_blocks(repo)
    checks = {}

    def check(name, condition, detail):
        checks[name] = {"pass": bool(condition), "detail": detail}

    debug_screen = (repo / "Apps" / "NYC-iOS" / "Runtime" / "NYCV7DebugScreen.swift")
    debug_screen_gated = (debug_screen.is_file() and "NYC_V7_PREVIEW" in
                          debug_screen.read_text(encoding="utf-8", errors="replace"))
    release_conditions = " ".join(
        row.get("conditions", "") for row in diagnostics["configurations"].values())
    exclusion_ok = (debug_screen_gated and
                    "Apps/NYC-iOS/Runtime/NYCV7DebugScreen.swift" in reflection["debugOnlySources"]
                    and "NYC_V7_PREVIEW" not in release_conditions
                    and not re.search(r"\bDEBUG\b", release_conditions))
    check("reflectionDebugOnlyExcluded", exclusion_ok,
          {"debugOnlySources": reflection["debugOnlySources"],
           "releaseConditions": release_conditions})

    check("abiHeaderHygiene", not hygiene, hygiene or "fixed-width LP64 C ABI header")
    check("abiManifestExact", abi_exact,
          {"manifestSHA256": manifest_digest, "generatedSHA256": generated_digest,
           "headerSHA256": generated_manifest["headerSHA256"]})
    check("abiSymbolsLinked", len(observed["functions"]) == len(functions) and bool(functions),
          {"functions": len(functions), "structs": len(observed["structs"]),
           "enums": len(observed["enums"]), "compiler": compiler_version})
    check("abiSwiftImport", not silgen_unresolved,
          {"silgenNames": silgen, "unresolved": silgen_unresolved})
    check("abiBridgingHeader", diagnostics["bridgingHeaderConfigured"], HEADER)
    check("reflectionObjcAndSelectors", all(
        m["kind"] in ("func", "var", "let") for m in reflection["objcMembers"]) and
        not reflection["unresolvedSelectors"] and bool(reflection["selectors"]),
        {"objcClasses": len(reflection["objcClasses"]),
         "objcMembers": len(reflection["objcMembers"]),
         "selectors": len(reflection["selectors"]),
         "unresolved": reflection["unresolvedSelectors"]})
    check("reflectionNoStringLookup", not reflection["stringLookupSites"],
          reflection["stringLookupSites"] or "no NSClassFromString/NSSelectorFromString/KVC sites")
    check("reflectionBridgeHandlers",
          bool(reflection["productionHandlers"]) and
          "veillinkGame" in reflection["productionHandlers"] and
          set(reflection["postMessageHandlers"]) <= set(reflection["registeredHandlers"]) and
          "veillinkGame" in reflection["handlersPresentInBundledCity"] and
          all(reflection["handlerNameOccurrences"].get(name, 0) >= 2
              for name in reflection["registeredHandlers"]),
          {"registered": reflection["registeredHandlers"],
           "production": reflection["productionHandlers"],
           "inCity": reflection["handlersPresentInBundledCity"],
           "occurrences": reflection["handlerNameOccurrences"]})
    check("reflectionDebugGuards", reflection["debugGuards"] == DEBUG_GUARD_ALLOWLIST,
          {"observed": reflection["debugGuards"], "allowlist": DEBUG_GUARD_ALLOWLIST})
    static = license_result["staticMembership"]
    observed_notices = {}
    for name in sorted(PINNED_NOTICE_IDENTITIES):
        data = regular_bytes(Path(repo) / "Assets" / "Notices" / name, 256 * 1024)
        observed_notices[name] = (len(data), sha256_bytes(data))
    notices_pinned = all(observed_notices[name] == expected
                         for name, expected in PINNED_NOTICE_IDENTITIES.items())
    check("licenseNoticesExact",
          static["sourceInventoryVerified"] and static["originalLicenseExact"]
          and static["threeLicenseExact"] and static["geographicAttributionPresent"]
          and notices_pinned
          and (app is None or static["appMembershipVerified"]),
          {"appVerified": static["appMembershipVerified"],
           "threeLicenseVersion": static["threeLicenseVersion"],
           "memberCount": static["memberCount"],
           "pinnedNotices": {name: observed_notices[name] == expected
                             for name, expected in PINNED_NOTICE_IDENTITIES.items()},
           "observedNoticeIdentities": {name: list(value)
                                        for name, value in observed_notices.items()}})
    check("licensePackageClosure",
          license_result["packageClosure"]["allLockedLicenseFieldsPresent"],
          {"production": sorted(license_result["packageClosure"]["productionResolved"]),
           "developmentEntries": license_result["packageClosure"]["developmentLockEntries"]})
    locks = license_result["assetLocks"]
    check("licenseAssetLockRecords",
          locks["totalExplicitLicenseFields"] >= BASELINE_LICENSE_FIELDS
          and set(locks["licenseValues"]) <= ALLOWED_LICENSES
          and license_result["sourceProvenanceDoc"]["present"]
          and license_result["sourceProvenanceDoc"]["claimsMitAndOdbl"],
          {"explicitLicenseFields": locks["totalExplicitLicenseFields"],
           "baseline": BASELINE_LICENSE_FIELDS,
           "licenseValues": locks["licenseValues"],
           "locksWithoutExplicitLicenseField": locks["locksWithoutExplicitLicenseField"]})
    check("diagnosticsReleaseSettings", not diagnostics["settingsProblems"],
          diagnostics["settingsProblems"] or diagnostics["configurations"])
    check("diagnosticsSourcesPresent", not diagnostics["missingDiagnosticSources"] and
          all(diagnostics["journalMarkersInSource"].values()),
          {"required": diagnostics["requiredDiagnosticSources"],
           "markers": diagnostics["journalMarkersInSource"]})
    passed = all(row["pass"] for row in checks.values())
    return {
        "schema": SCHEMA,
        "sourceCommit": source_commit,
        "scope": "read-only source and optional simulator-app audit; no IPA, signing or release acceptance",
        "passed": passed,
        "checks": checks,
        "abi": {
            "manifestPath": MANIFEST,
            "manifestSHA256": manifest_digest,
            "headerSHA256": generated_manifest["headerSHA256"],
            "structCount": len(observed["structs"]),
            "enumCount": len(observed["enums"]),
            "functionCount": len(observed["functions"]),
            "compiler": compiler_version,
            "structs": observed["structs"],
            "enums": observed["enums"],
            "functions": observed["functions"],
        },
        "reflection": reflection,
        "license": license_result,
        "diagnostics": diagnostics,
        "limitations": [
            "License audit preserves notices, package metadata and lock license records; it does not complete missing license clearance.",
            "Reflection audit is static source inspection; actual simulator compilation is covered separately by the Apple SDK workflow.",
            "ABI probe runs on the host LP64 architecture; the Apple arm64 simulator run independently compares the same pinned manifest.",
        ],
        "actualIPA": False,
        "releaseAccepted": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo", type=Path)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--cache-dir", type=Path,
                        help="optional shared cache for the two compiled core objects")
    parser.add_argument("--emit-abi-manifest", type=Path,
                        help="write the ABI manifest for an explicitly reviewed header change")
    args = parser.parse_args()
    repo = args.repo.resolve()
    if args.emit_abi_manifest is not None:
        header_bytes = regular_bytes(repo / HEADER, 4 * 1024 * 1024)
        text = header_bytes.decode("utf-8")
        structs, enums, functions = parse_header(text)
        hygiene = header_hygiene(text)
        require(not hygiene, "cannot emit manifest for invalid ABI header: " + "; ".join(hygiene))
        observed, _, _ = probe_abi(repo, text, structs, enums, functions)
        manifest = build_manifest(header_bytes, observed)
        args.emit_abi_manifest.write_text(
            json.dumps(manifest, sort_keys=True, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({"manifest": str(args.emit_abi_manifest),
                          "sha256": sha256_bytes(canonical(manifest))}, sort_keys=True))
        return
    require(args.output is not None, "--output is required for an audit run")
    app = args.app.resolve() if args.app else None
    result = run_audit(repo, args.source_commit, app, cache_dir=args.cache_dir)
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(json.dumps({"passed": result["passed"],
                      "checks": {key: value["pass"] for key, value in result["checks"].items()},
                      "abiManifestSHA256": result["abi"]["manifestSHA256"],
                      "structs": result["abi"]["structCount"],
                      "enums": result["abi"]["enumCount"],
                      "functions": result["abi"]["functionCount"],
                      "actualIPA": False}, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()