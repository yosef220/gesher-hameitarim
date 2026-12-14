#!/usr/bin/env python3
# Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
"""מרכז הבקרה מציג הסבר וכפתור כשהמיקום כבוי ב-Windows (פריט 12ב, גל 6; בלי בנייה).

הקטע מוסתר כברירת מחדל ומופיע רק כשמפתח ב-ConsentStore אומר Deny. מיתר לא מפעיל את המיקום
במקום המשתמש, ולכן יש רק כפתור שפותח את ms-settings:privacy-location. המראה והלחיצה נבדקים
ידנית (docs/he/11-wave6-manual-checks.md).
"""
import json
import re
import unittest
import xml.dom.minidom
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KEYS = ("cp_location_title", "cp_location_off_hint", "cp_location_open_settings", "cp_location_open_failed")


class PanelLocationHint(unittest.TestCase):
    def test_section_is_hidden_until_known_off(self):
        text = (ROOT / "tools/package/gesher-panel-dashboard.xaml").read_text(encoding="utf-8")
        xml.dom.minidom.parseString(text.encode("utf-8"))
        section = re.search(r'<StackPanel Name="LocationSection"[^>]*>', text).group(0)
        self.assertIn('Visibility="Collapsed"', section)
        self.assertIn('Name="BtnLocationSettings"', text)
        for key in KEYS[:3]:
            self.assertIn("Text_" + key, text)

    def test_messages_exist_in_both_languages(self):
        data = json.loads((ROOT / "tools/i18n/messages.json").read_text(encoding="utf-8"))["messages"]
        for key in KEYS:
            self.assertTrue(data[key]["he"] and data[key]["en"], key)
        self.assertIn("{0}", data["cp_location_open_failed"]["he"])
        # הודעת השגיאה הדינמית מבודדת לכיוון, כמו שאר הדיאלוגים.
        self.assertIn("⁨{0}⁩", data["cp_location_open_failed"]["he"])

    def test_only_an_explicit_deny_counts(self):
        script = (ROOT / "tools/package/gesher-control-panel.ps1").read_text(encoding="utf-8-sig")
        body = script[script.index("function Test-WindowsLocationBlocked"):script.index("function Update-LocationHint")]
        for path in ("HKLM", "HKCU", "NonPackaged", "CapabilityAccessManager\\ConsentStore\\location"):
            self.assertIn(path, body)
        self.assertIn("-eq 'Deny'", body)
        # מפתח חסר או לא קריא אינו "כבוי".
        self.assertIn("catch { }", body)
        self.assertTrue(body.rstrip().endswith("return $false\n}") or "return $false" in body)

    def test_button_opens_windows_location_settings(self):
        script = (ROOT / "tools/package/gesher-control-panel.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("Start-Process -FilePath 'ms-settings:privacy-location'", script)
        self.assertIn("Update-LocationHint", script[script.index("Update-WebView }"):][:200])


if __name__ == "__main__":
    unittest.main()
