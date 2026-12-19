#!/usr/bin/env python3
"""Fail fast on Codemagic if the source tree is incomplete or inconsistent.

Standard library only, so it runs before any tool installation.
"""

import json
import plistlib
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT_DIR = ROOT / "Downloads" / "ChatGPTWebV15"
APP_DIR = PROJECT_DIR / "ChatGPTWebView"

REQUIRED_FILES = [
    ROOT / "codemagic.yaml",
    PROJECT_DIR / "AppDelegate.swift",
    PROJECT_DIR / "ChatGPTWebV15.xcodeproj" / "project.pbxproj",
    PROJECT_DIR
    / "ChatGPTWebV15.xcodeproj"
    / "xcshareddata"
    / "xcschemes"
    / "ChatGPTWebV15.xcscheme",
    APP_DIR / "ViewController.swift",
    APP_DIR / "SettingsViewController.swift",
    APP_DIR / "Info.plist",
    APP_DIR / "ChatGPTWebView.entitlements",
    APP_DIR / "Assets.xcassets" / "AppIcon.appiconset" / "Contents.json",
    APP_DIR / "Assets.xcassets" / "AccentColor.colorset" / "Contents.json",
]

errors = []


def check(condition, message):
    if condition:
        print("ok -", message)
    else:
        errors.append(message)
        print("FAIL -", message)


for path in REQUIRED_FILES:
    check(path.is_file(), "exists: %s" % path.relative_to(ROOT))

view_controller = (APP_DIR / "ViewController.swift").read_text(encoding="utf-8")
settings = (APP_DIR / "SettingsViewController.swift").read_text(encoding="utf-8")
app_delegate = (PROJECT_DIR / "AppDelegate.swift").read_text(encoding="utf-8")
project = (PROJECT_DIR / "ChatGPTWebV15.xcodeproj" / "project.pbxproj").read_text(
    encoding="utf-8"
)
codemagic = (ROOT / "codemagic.yaml").read_text(encoding="utf-8")

check("safeAreaLayoutGuide" in view_controller, "web view is pinned to the safe area")
check("case mobile" in view_controller, "Mobile display mode exists")
check("case pc" in view_controller, "PC display mode exists")
check("Macintosh" in view_controller, "PC mode uses a Mac user agent")
check("preferredContentMode = .mobile" in view_controller,
      "viewport stays phone-width for the mobile layout")
check("settingsButton.alpha = 1" in view_controller,
      "settings button does not idle-fade")
check("CookieEntryView(" not in app_delegate + view_controller + settings,
      "no call to the missing CookieEntryView")
check("DisplayMode.allCases" in settings, "settings exposes both display modes")
check("centerDot" in view_controller, "Dot avatar/pill centring is installed")
check('max-w-"]{max-width' not in view_controller,
      "no broad max-width override that shifts the Dot header")
check("WKWebsiteDataStore(forIdentifier:" in view_controller,
      "extra accounts get isolated persistent data stores")
# Its completion handler receives a Bool; an empty closure fails to compile
# (Codemagic log 2026-12-19).
check("remove(forIdentifier: uuid) { _ in }" in view_controller,
      "data-store removal completion takes its Bool argument")
check("beginBackgroundTask" in view_controller,
      "background grace period is requested")
check("WKWebsiteDataTypeDiskCache" in view_controller
      and "WKWebsiteDataTypeCookies" not in view_controller,
      "cache clear keeps cookies/login")
check("AppearanceMode.allCases" in settings and "ChatTheme.allCases" in settings,
      "settings exposes appearance and chat themes")
check("cgpt-show-older" in view_controller,
      "light mode can reveal collapsed older turns")
check("ChatGPTWebView" in project and "PBXFileSystemSynchronizedRootGroup" in project,
      "app sources are a synchronized group in the Xcode project")
check("ChatGPTWebV15 - iOS IPA unsigned (ESign)" in codemagic,
      "Codemagic workflow name is present")
check("artifacts/ChatGPTWebV15-unsigned.ipa" in codemagic,
      "Codemagic artifact path is present")
# xcodebuild rejects -derivedDataPath together with -target; it requires
# -scheme (build log 2026-12-19). Keep the shared scheme and this pairing.
check('-scheme "$SCHEME_NAME"' in codemagic,
      "Codemagic builds with the shared scheme")
check("-target" not in codemagic,
      "Codemagic does not combine -target with -derivedDataPath")

scheme_path = (
    PROJECT_DIR
    / "ChatGPTWebV15.xcodeproj"
    / "xcshareddata"
    / "xcschemes"
    / "ChatGPTWebV15.xcscheme"
)
try:
    scheme_root = ET.parse(scheme_path).getroot()
    references = scheme_root.iter("BuildableReference")
    blueprint_ids = {ref.get("BlueprintIdentifier") for ref in references}
    check(
        blueprint_ids == {"60A707C42DD5BE7300672D6A"}
        and "60A707C42DD5BE7300672D6A /* ChatGPTWebV15 */" in project,
        "shared scheme points at the ChatGPTWebV15 target",
    )
except Exception as error:  # noqa: BLE001 - report and fail the build
    check(False, "shared scheme is valid XML (%s)" % error)

with open(APP_DIR / "Info.plist", "rb") as handle:
    info = plistlib.load(handle)
check(info.get("CFBundleShortVersionString") == "1.2", "Info.plist version is 1.2")
check("UILaunchStoryboardName" not in info,
      "Info.plist does not reference a missing launch storyboard")
check("UILaunchScreen" in info, "Info.plist declares a generated launch screen")

with open(APP_DIR / "ChatGPTWebView.entitlements", "rb") as handle:
    entitlements = plistlib.load(handle)
check("com.apple.security.app-sandbox" not in entitlements,
      "no macOS sandbox entitlement on the iOS app")

for relative in [
    "Assets.xcassets/Contents.json",
    "Assets.xcassets/AccentColor.colorset/Contents.json",
]:
    try:
        json.loads((APP_DIR / relative).read_text(encoding="utf-8"))
        check(True, "valid JSON: %s" % relative)
    except Exception as error:  # noqa: BLE001 - report and fail the build
        check(False, "valid JSON: %s (%s)" % (relative, error))

if errors:
    print("\nPreflight failed with %d error(s)." % len(errors))
    sys.exit(1)
print("\nPreflight passed.")
