#!/usr/bin/env bash
# Strip SideInstaller down to the Tools and About tabs, and remove the
# "not installed from the official site" warning.
#
# Run against a SideInstaller checkout:
#   bash Sources/SideInstaller/strip.sh Sources/SideInstaller/Upstream
#
# The edits are exact-match, fail-fast replacements. If upstream changes the
# text, this script exits non-zero instead of producing a half-patched tree.
set -euo pipefail

UPSTREAM="${1:-}"
if [ -z "$UPSTREAM" ]; then
  echo "usage: $0 <sideinstaller-checkout>" >&2
  exit 2
fi
if [ ! -f "$UPSTREAM/ios-app/RootView.swift" ]; then
  echo "error: $UPSTREAM/ios-app/RootView.swift not found" >&2
  exit 2
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 - "$UPSTREAM" "$HERE/Overlay" <<'PY'
import pathlib, shutil, sys

upstream = pathlib.Path(sys.argv[1])
overlay = pathlib.Path(sys.argv[2])
app = upstream / "ios-app"


def patch(path: pathlib.Path, old: str, new: str, label: str) -> None:
    text = path.read_text(encoding="utf-8")
    if new in text and old not in text:
        print(f"    already applied: {label}")
        return
    if text.count(old) != 1:
        sys.exit(f"error: {label}: expected 1 match in {path.name}, found {text.count(old)}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    print(f"    {label}")


def delete_struct(path: pathlib.Path, name: str) -> None:
    """Delete a top-level `struct Name: View { ... }` by counting braces."""
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    start = None
    for i, line in enumerate(lines):
        if line.startswith(f"struct {name}: View {{"):
            start = i
            break
    if start is None:
        print(f"    already applied: delete {name}")
        return
    depth = 0
    for j in range(start, len(lines)):
        depth += lines[j].count("{") - lines[j].count("}")
        if depth == 0 and j > start:
            del lines[start:j + 1]
            break
    else:
        sys.exit(f"error: delete {name}: unbalanced braces")
    # Drop the doc comment block above the struct, and the blank line after it.
    while start > 0 and lines[start - 1].lstrip().startswith("///"):
        del lines[start - 1]
        start -= 1
    while start < len(lines) and lines[start].strip() == "":
        del lines[start]
    path.write_text("".join(lines), encoding="utf-8")
    print(f"    delete {name}")


print("==> Tabs: keep Tools and About only")
root = app / "RootView.swift"
patch(root,
      "    private enum Page: Hashable {\n        case install, myApps, tools, about\n    }",
      "    private enum Page: Hashable {\n        // Install and My apps removed: the host handles installing.\n        case tools, about\n    }",
      "Page enum")
patch(root,
      '    @State private var page: Page = .install',
      '    @State private var page: Page = .tools',
      "default tab")
patch(root,
      """            ContentView()
                .tabItem { Label(L("Install"), systemImage: "square.and.arrow.down") }
                .tag(Page.install)
            MyAppsView(manager: appsManager)
                .tabItem { Label(L("My apps"), systemImage: "square.grid.2x2") }
                .tag(Page.myApps)
""",
      "",
      "remove Install and My apps tab items")
patch(root,
      """        // A link's install or pairing file ends up on the Install tab, so its
        // popup comes up over that.
        .onChange(of: engine.pendingLink) { _, link in
            if link != nil { page = .install }
        }
""",
      "",
      "remove the link-to-Install-tab handler")

print("==> Remove the unofficial-site check")
patch(app / "AccountViews.swift",
      """    @EnvironmentObject private var loc: Localizer
    @State private var unofficial = false
    let onConfirm: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            if unofficial {
                VStack(spacing: 24) {
                    OfficialSourceWarning()
                    OfficialSourceWarningActions(onBack: { unofficial = false }, onConfirm: onConfirm)
                }
                .transition(.cardAppear)
            } else {
                VStack(spacing: 24) {
                    OfficialSourceQuestion()
                    OfficialSourceAnswers(onYes: onConfirm) { unofficial = true }
                }
                .transition(.cardAppear)
            }
        }
        .animation(.smooth(duration: 0.35), value: unofficial)
    }
""",
      """    let onConfirm: () -> Void

    /// The unofficial-site check is removed in this build. The type stays as a
    /// no-op so the sign-in flows that present it compile unchanged.
    var body: some View {
        Color.clear.task { onConfirm() }
    }
""",
      "OfficialSourceCheck body")
patch(app / "AccountViews.swift",
      """/// Asked once, before an Apple ID is first typed in: was this copy downloaded
/// from sideinstaller.net? The app is open source, so anyone can publish a
/// copy that sends the Apple ID somewhere else. \"No\" says why that's a risk
/// and where the official app is, with only Back to answer again.
///
/// The first-run setup lays the same pieces out as a page of its own
/// (`SetupView`), with the buttons at its foot.
""",
      """/// The unofficial-site check is gone: this build is a module inside a host,
/// not a SideInstaller download.
""",
      "OfficialSourceCheck docs")
patch(app / "AccountViews.swift",
      "// MARK: - Official download check",
      "// MARK: - Official download check (removed)",
      "OfficialSourceCheck section header")
patch(app / "AccountViews.swift",
      "    /// Set once the user says the app came from sideinstaller.net.\n",
      "    /// Kept as the existing settings key so saved preferences still read.\n",
      "OfficialSourceCheck defaultsKey doc")

for name in ("OfficialSourceQuestion", "OfficialSourceAnswers",
             "OfficialSourceWarning", "OfficialSourceWarningActions"):
    delete_struct(app / "AccountViews.swift", name)

print("==> First-run setup: drop the source page")
welcome = app / "WelcomeView.swift"
patch(welcome,
      "    case terms, source, account",
      "    case terms, account",
      "SetupPage cases")
patch(welcome,
      "        if !defaults.bool(forKey: OfficialSourceCheck.defaultsKey) { return .source }\n",
      "",
      "resume skips the source page")
patch(welcome,
      "        case .source:\n            SourcePage {\n                confirmedOfficialSource = true\n                advance(to: .account)\n            }\n",
      "",
      "pageView drops the source page")
patch(welcome,
      "                advance(to: confirmedOfficialSource ? .account : .source)",
      "                advance(to: .account)",
      "terms page goes straight to the account page")
patch(welcome,
      '    @AppStorage(OfficialSourceCheck.defaultsKey) private var confirmedOfficialSource = false\n',
      "",
      "drop the unused confirmedOfficialSource flag")

# Delete the SourcePage view itself.
lines = welcome.read_text(encoding="utf-8").splitlines(keepends=True)
start = next((i for i, l in enumerate(lines) if l.startswith("private struct SourcePage: View {")), None)
if start is not None:
    depth = 0
    for j in range(start, len(lines)):
        depth += lines[j].count("{") - lines[j].count("}")
        if depth == 0 and j > start:
            del lines[start:j + 1]
            break
    while start > 0 and lines[start - 1].lstrip().startswith("///"):
        del lines[start - 1]
        start -= 1
    welcome.write_text("".join(lines), encoding="utf-8")
    print("    delete SourcePage")

print("==> Settings: add the WireGuard export row")
patch(app / "SettingsView.swift",
      "                tunnelSection\n",
      "                tunnelSection\n                SIDLoopbackExportSection()\n",
      "SIDLoopbackExportSection()")

print("==> Delete the standalone installer pages")
# AppsView.swift stays: it is the "Sideloaded apps" tool tile on the Tools tab.
for name in ("ContentView.swift", "MyAppsView.swift"):
    target = app / name
    if target.exists():
        target.unlink()
        print(f"    delete ios-app/{name}")
    else:
        print(f"    already applied: delete ios-app/{name}")

print("==> Copy the overlay")
for src in sorted(overlay.glob("*.swift")):
    shutil.copy2(src, app / src.name)
    print(f"    {src.name}")

# Fail if anything still points at the deleted pages.
unwanted = ("ContentView()", "MyAppsView(", "OfficialSourceWarning(",
            "SourcePage", "case .source", "SetupPage.source")
bad = []
for swift in sorted(app.glob("*.swift")):
    text = swift.read_text(encoding="utf-8")
    for needle in unwanted:
        if needle in text:
            bad.append(f"{swift.name}: {needle}")
if bad:
    sys.exit("error: stripped tree still references removed UI:\n  " + "\n  ".join(bad))

print("==> Stripped tree is clean")
PY
