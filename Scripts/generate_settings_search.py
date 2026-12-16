#!/usr/bin/env python3
"""Read the literal labels and help from Settings and write the bundled search index."""
import argparse
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCENES = ROOT / "App/Scenes"
OUTPUT = ROOT / "Resources/SettingsSearchContent.json"

# Each source span is owned by one page and, when applicable, one detail section.
ROUTES = {
    "general": [("SettingsWindowView.swift", "private var startupSettings", "private var resetSettingsRow")],
    "permissions": [("PermissionsSettingsBlock.swift",)],
    "backupSync": [("BackupSettingsBlock.swift",), ("WebDAVSettingsCard.swift",), ("WijetiHandoffSettingsBlock.swift",)],
    "advanced": [("BehaviourSettingsBlock.swift", "struct BehaviourSettingsBlock", "struct WindowSwitcherHotkeysBlock"),
                 ("SettingsWindowView.swift", "private var resetSettingsRow", "private var menuBarPane")],
    "menuBar": [("SettingsWindowView.swift", "private struct MenuBarHubSettingsBlock", None),
                ("MenuBarThawSettingsBlock.swift",)],
    "statusAudioDrives": [("SettingsWindowView.swift", "private var statusAudioDrivesPane", "private func metricRow")],
    "dockItems": [("SettingsLayoutPane+Widgets.swift", "private var dockPositionCard", "private var dockLayoutCard", "position"),
                  ("SettingsLayoutPane+Appearance.swift", "var geometrySections", "var chipSections", "layout"),
                  ("SettingsLayoutPane+Widgets.swift", "private var dockLayoutCard", "var barWidgetSections", "items"),
                  ("WidgetLookSettingsBlock.swift", "struct WidgetWingsSettingsBlock", "struct AppIconsSettingsBlock", "wings"),
                  ("SettingsLayoutPane+Widgets.swift", "private struct DockProfilesCard", "private struct DockProfileActionsKey", "profiles"),
                  ("WijetiPresetSettingsBlock.swift", None, None, "profiles")],
    "appIcons": [("WidgetLookSettingsBlock.swift", "private var iconLayout", "private var appGroups", "layout"),
                 ("WidgetLookSettingsBlock.swift", "private var appGroups", "private var iconFeedback", "groups"),
                 ("WidgetLookSettingsBlock.swift", "private var iconFeedback", "private struct DockIIConfigureSheet", "feedback")],
    "iconStudio": [("WidgetLookSettingsBlock.swift", "struct IconStudioSettingsBlock", "// MARK: - IS-5.1")],
    "appearance": [("SettingsAppearancePane.swift", "struct SettingsAppearancePane", "struct SettingsWallpaperPane")],
    "barWidgets": [("SettingsLayoutPane+Widgets.swift", "var barWidgetSections", None),
                   ("WidgetLookSettingsBlock.swift", None, "struct WidgetWingsSettingsBlock")],
    "wallpaper": [("SettingsAppearancePane.swift", "private var previewCard", "private var accentCard", "wallpaper"),
                  ("SettingsAppearancePane.swift", "private var accentCard", "private var musicCard", "accent"),
                  ("SettingsAppearancePane.swift", "private var musicCard", "private var musicStyleMatches", "music")],
    "music": [("SettingsAppearancePane.swift", "struct SettingsMusicPane", None)],
    "weather": [("SettingsWindowView.swift", "struct WeatherSettingsBlock", "struct MenuBarMetricRow")],
    "shelf": [("UtilitySettingsBlock.swift", "struct ShelfSettingsBlock", "struct AITrackingSettingsBlock"),
              ("FollowUpsSettingsBlock.swift", "struct TapeStyleSettingsCard", "struct PresetComparisonSettingsCard")],
    "notch": [("LiveIslandSettingsBlock.swift",),
              ("UtilitySettingsBlock.swift", "struct NotchHelpersSettingsBlock", "struct ClipboardSettingsPane"),
              ("FollowUpsSettingsBlock.swift", "struct PresetComparisonSettingsCard", "struct EnergySettingsCard")],
    "smartHome": [("SettingsSmartHomePane.swift",)],
    "sideDeck": [("SettingsSideDeckPane.swift",)],
    "edgeBars": [("SettingsLayoutPane+EdgeBars.swift",)],
    "controlCenter": [("SettingsLayoutPane+ControlCenter.swift", "private var controlCenterLayout", "private var controlCenterTiles", "placement"),
                      ("SettingsLayoutPane+ControlCenter.swift", "private var controlCenterTiles", "var notificationSections", "widgets"),
                      ("SettingsLayoutPane+ControlCenter.swift", "struct ControlCenterAppearanceSettings", "private var deadCentre", "placement")],
    "launcher": [("SettingsLayoutPane+Launcher.swift", "private var launcherPlacement", "private var launcherGrid", "placement"),
                 ("SettingsLayoutPane+Launcher.swift", "private var launcherGrid", "private var launcherCuration", "layout"),
                 ("SettingsLayoutPane+Launcher.swift", "private var launcherCuration", None, "search"),
                 ("UtilitySettingsBlock.swift", "struct LauncherSettingsBlock", "struct CommandBarSettingsBlock", "search")],
    "commandBar": [("UtilitySettingsBlock.swift", "struct CommandBarSettingsBlock", "struct NotchHelpersSettingsBlock")],
    "tools": [("UtilitySettingsBlock.swift", None, "struct ShelfSettingsBlock")],
    "aiTracking": [("UtilitySettingsBlock.swift", "struct AITrackingSettingsBlock", "struct TorrentSettingsBlock")],
    "downloads": [("UtilitySettingsBlock.swift", "struct TorrentSettingsBlock", "struct LauncherSettingsBlock")],
    "clipboard": [("UtilitySettingsBlock.swift", "struct ClipboardSettingsPane", None)],
    "radialDial": [("SettingsLayoutPane+Shortcuts.swift", "var radialDialSections", "var filteredFeatureShortcuts")],
    "shortcuts": [("SettingsLayoutPane+Shortcuts.swift", "var shortcutSections", "var keyboardSections"),
                  ("SettingsLayoutPane.swift", "static func shortcutActionName", None)],
    "keyboard": [("SettingsLayoutPane+Shortcuts.swift", "var keyboardSections", "var visualizerSections")],
    "keyVisualizer": [("SettingsLayoutPane+Shortcuts.swift", "var visualizerSections", "var mouseSections")],
    "mouse": [("SettingsLayoutPane+Shortcuts.swift", "var mouseSections", "var quitSections")],
    "mouseGestures": [("SettingsLayoutPane+Shortcuts.swift", "var gestureSections", "var radialDialSections"),
                      ("SettingsLayoutPane+Shortcuts.swift", "struct MultitouchGesturesSection", None)],
    "quitApps": [("SettingsLayoutPane+Shortcuts.swift", "var quitSections", "var gestureSections"),
                 ("SettingsLayoutPane+Shortcuts.swift", "struct QuitAppRulesTable", "struct MultitouchGesturesSection")],
    "tiling": [("BehaviourSettingsBlock.swift", "private var snappingSection", "private func filterBinding", "snapping"),
               ("SettingsTilingPane.swift", "private var tilingSettings", "private var workspaceSettings", "tiling")],
    "maximize": [("BehaviourSettingsBlock.swift", "struct GreenButtonSettingsBlock", "enum WindowManagementSection")],
    "windowManagement": [("BehaviourSettingsBlock.swift", "private var styleSection", "private var hotkeysSection", "style"),
                         ("BehaviourSettingsBlock.swift", "private var hotkeysSection", "private var orderingSection", "hotkeys"),
                         ("BehaviourSettingsBlock.swift", "private var orderingSection", "private var filteringSection", "ordering"),
                         ("BehaviourSettingsBlock.swift", "private var filteringSection", "private var hoverSection", "filtering")],
    "dockWindows": [("BehaviourSettingsBlock.swift", "private var hoverSection", "private var snappingSection", "hover"),
                    ("BehaviourSettingsBlock.swift", "struct DesktopWindowSettingsBlock", "struct WindowFrameSettingsBlock", "desktop")],
    "displaysSpaces": [("SettingsTilingPane.swift", "private var workspaceSettings", "private func layoutTile"),
                       ("BehaviourSettingsBlock.swift", "struct WindowFrameSettingsBlock", "struct DockLayeringSettingsBlock")],
    "desktop": [("Desktop/DesktopSettingsBlock.swift", "private var boxesSettings", "private var layoutSettings", "desktop"),
                ("Desktop/DesktopSettingsBlock.swift", "private var layoutSettings", "private var capsuleSettings", "layout"),
                ("Desktop/DesktopSettingsBlock.swift", "private var capsuleSettings", "private func pickPanoramaImage", "widgets"),
                ("Desktop/DesktopDisplaysSettingsCard.swift", None, None, "displays"),
                ("Desktop/DesktopPerformanceSettingsCard.swift", None, None, "performance"),
                ("FollowUpsSettingsBlock.swift", "struct EnergySettingsCard", "struct PluginManifestSettingsCard", "performance"),
                ("Desktop/DesktopSettingsBlock.swift", "struct DesktopSearchSettingsCard", None, "search")],
    "notifications": [("SettingsNotificationsPane.swift", "private var alertSettings", "private var historySettings", "alerts"),
                      ("SettingsNotificationsPane.swift", "private var historySettings", "private var eventSettings", "history"),
                      ("SettingsNotificationsPane.swift", "private var eventSettings", None, "alerts")],
    "experimental": [("SettingsTilingPane.swift", "private var statusCard", "private var namingCard", "status"),
                     ("SettingsTilingPane.swift", "private var namingCard", "private var presentationCard", "names"),
                     ("SettingsTilingPane.swift", "private var presentationCard", "private var colouringCard", "framing"),
                     ("SettingsTilingPane.swift", "private var colouringCard", "private var actionsCard", "colors"),
                     ("SettingsTilingPane.swift", "private var actionsCard", None, "actions")],
    "lockScreenWidgets": [("SettingsAppearancePane.swift", "struct LockScreenClockSettingsCard", "struct SettingsMusicPane")],
    "liveMusicWallpaper": [("ExperimentalSettingsBlock.swift", "struct ExperimentalSettingsBlock", "struct ExperimentalResetCard")],
    "labs": [("ExperimentalSettingsBlock.swift", "struct ExperimentalLabsSettingsBlock", None),
             ("BehaviourSettingsBlock.swift", "struct DockLayeringSettingsBlock", "struct GreenButtonSettingsBlock"),
             ("SettingsLayoutPane+ControlCenter.swift", "var notificationSections", "private var bannerStatusNote"),
             ("FollowUpsSettingsBlock.swift", "struct PluginManifestSettingsCard", None)],
}

LITERAL = r'"((?:[^"\\]|\\.)*)"'
LABEL = re.compile(
    r'\b(?:Settings\w*Row|SettingsCard|PermissionRow|DisclosureGroup|Toggle|Button|TextField|Picker)\(\s*'
    r'(?:Text\(\s*(?:verbatim:\s*)?|String\(localized:\s*)?' + LITERAL
)
HELP = re.compile(r'(?:note:|info:|\.help\()\s*(?:Text\(\s*|String\(localized:\s*)' + LITERAL)
ACTION_NAME = re.compile(r'case \.\w+:\s*return String\(localized:\s*' + LITERAL)


def span(filename, start=None, end=None, section=None):
    source = (SCENES / filename).read_text(encoding="utf-8")
    head = source.index(start) if start else 0
    tail = source.index(end, head + 1) if end else len(source)
    return source[head:tail], section


def literals(pattern, source):
    for match in pattern.finditer(source):
        try:
            value = json.loads(f'"{match[1]}"')
        except json.JSONDecodeError:
            continue  # Swift interpolations depend on the current user data.
        if value.strip():
            yield match.start(), value


def inventory():
    result = {}
    for route, parts in ROUTES.items():
        rows = {}
        for part in parts:
            source, section = span(*part)
            labels = sorted([*literals(LABEL, source), *literals(ACTION_NAME, source)])
            for index, (offset, label) in enumerate(labels):
                end = labels[index + 1][0] if index + 1 < len(labels) else len(source)
                row = rows.setdefault((section, label), {"label": label})
                if section:
                    row["section"] = section
                for _, help_text in literals(HELP, source[offset:end]):
                    captions = row.setdefault("captions", [])
                    if help_text not in captions:
                        captions.append(help_text)
        result[route] = list(rows.values())
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the bundled index without writing")
    args = parser.parse_args()
    content = "{\n" + ",\n".join(
        "  " + json.dumps(tab) + ": [\n" + ",\n".join(
            "    " + json.dumps(row, ensure_ascii=False) for row in rows
        ) + "\n  ]" for tab, rows in inventory().items()
    ) + "\n}\n"
    if args.check:
        if not OUTPUT.exists() or OUTPUT.read_text(encoding="utf-8") != content:
            parser.error("Settings search content is stale. Run this script without --check.")
    else:
        OUTPUT.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
