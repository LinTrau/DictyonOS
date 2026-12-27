#!/usr/bin/env python3
"""Point git dependencies in a Cargo.toml at their vendored copies.

Used by dictyonos/kernel.nix.

rustPlatform.fetchCargoVendor keeps git-sourced crates under
source-git-N/<name>-<version>. Cargo refuses to resolve a *replaced* git source
without a pre-existing lockfile ("the source ... requires a lock file to be
present first before it can be used against vendored source code"), and
cargo-osdk regenerates its base crate -- a fresh workspace with no lock -- on
every build. Rewriting the workspace-level git dependencies to plain path
dependencies removes git from the resolution graph entirely, which is both
offline-safe and lockfile-free.

The vendored directories are exactly the revisions the lockfile pins, so the
rewrite is semantics-preserving. Renamed dependencies
(`alias = { package = "name", git = ... }`) are matched by their package name,
and multi-line tables with rev/tag/branch as the last item are handled.
"""
import os
import re
import sys


def vendored_crates(vendor_dir):
    """Map crate name -> path of its vendored copy."""
    crates = {}
    for entry in sorted(os.listdir(vendor_dir)):
        if not entry.startswith("source-git-"):
            continue
        source_dir = os.path.join(vendor_dir, entry)
        for crate in sorted(os.listdir(source_dir)):
            # Directory names look like <name>-<semver> (including pre-release
            # or build suffixes like foo-0.1.0-alpha.1).
            match = re.match(
                r"^(.*?)-(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?)$",
                crate,
            )
            if not match:
                match = re.match(r"^(.*?)-(\d[^-]*)$", crate)
            name = match.group(1) if match else crate
            crates.setdefault(name, os.path.join(source_dir, crate))
    return crates


def dependency_blocks(text):
    """Yield (dep_name, start, end) spans of `name = { ... }` blocks."""
    for match in re.finditer(r"(?m)^[ \t]*([A-Za-z0-9_-]+)[ \t]*=[ \t]*\{", text):
        dep_name = match.group(1)
        start = match.end() - 1
        depth = 0
        i = start
        in_string = False
        while i < len(text):
            ch = text[i]
            if in_string:
                if ch == "\\":
                    i += 2
                    continue
                if ch == '"':
                    in_string = False
            elif ch == '"':
                in_string = True
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    yield dep_name, start, i + 1
                    break
            i += 1


def rewrite(text, crates, path_root=None):
    spans = list(dependency_blocks(text))
    out = text
    rewritten = []
    # Each key is matched with a left boundary so `some_git`, `some_rev` or
    # `package_name` are never mistaken for `git`, `rev` or `package`.
    # Whitespace classes include newlines: a dependency table may span lines
    # and rev/tag/branch may be the last item without a trailing comma.
    git_item = r'(?<![A-Za-z0-9_-])git[ \t]*=[ \t]*"([^"]*)"'
    package_item = r'(?<![A-Za-z0-9_-])package[ \t]*=[ \t]*"([^"]*)"'
    rev_item = r'(?<![A-Za-z0-9_-])(?:rev|tag|branch)[ \t]*=[ \t]*"[^"]*"'
    # Walk backwards so earlier spans keep their offsets.
    for dep_name, start, end in reversed(spans):
        block = out[start:end]
        git = re.search(git_item, block)
        if not git:
            continue
        repo_name = git.group(1).rstrip("/").rsplit("/", 1)[-1]
        if repo_name.endswith(".git"):
            repo_name = repo_name[:-4]
        package = re.search(package_item, block)
        if package:
            # Renamed dependency: `alias = { package = "real", git = ... }`
            # is vendored under the package name, not the alias.
            name = package.group(1)
        elif dep_name in crates:
            name = dep_name
        else:
            name = repo_name
        if name not in crates:
            continue
        target = crates[name]
        if path_root is not None:
            # Caller keeps its own (writable, patched) copy of each crate; use the
            # same directory name under that root.
            target = os.path.join(path_root, os.path.basename(target))
        block = re.sub(git_item, lambda _m: 'path = "%s"' % target, block, count=1)
        # Strip rev/tag/branch whether it sits before or after git = "...",
        # single- or multi-line, and whether it is the last item (no trailing
        # comma) or not.
        block = re.sub(r',[ \t\r\n]*' + rev_item, "", block)
        block = re.sub(rev_item + r'[ \t\r\n]*,[ \t\r\n]*', "", block)
        out = out[:start] + block + out[end:]
        rewritten.append(name)
    return out, sorted(rewritten)


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit("usage: vendor-git-deps.py Cargo.toml VENDOR_DIR [PATH_ROOT]")
    manifest, vendor_dir = sys.argv[1], sys.argv[2]
    path_root = sys.argv[3] if len(sys.argv) == 4 else None
    crates = vendored_crates(vendor_dir)
    with open(manifest, encoding="utf-8") as fh:
        text = fh.read()
    new_text, rewritten = rewrite(text, crates, path_root)
    if not rewritten:
        print("vendor-git-deps: no git dependency needed rewriting")
        return
    with open(manifest, "w", encoding="utf-8") as fh:
        fh.write(new_text)
    for name in rewritten:
        target = os.path.join(path_root, os.path.basename(crates[name])) if path_root else crates[name]
        print("vendor-git-deps: %s -> %s" % (name, target))


if __name__ == "__main__":
    main()
