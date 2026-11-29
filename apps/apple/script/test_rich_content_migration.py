#!/usr/bin/env python3
"""Upgrade preservation at the actual SQLite migration boundary."""
from __future__ import annotations

import json
import sqlite3
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MIGRATIONS = ROOT / "schema" / "migrations"
FIRST = "1760000000100_0000_aaaaaaaaaaaaaaaa"
NEXT = "1760000000200_0000_bbbbbbbbbbbbbbbb"
NOW = "2026-07-20T10:00:00.000Z"
RICH = json.dumps({"schemaVersion": 1, "source": 'שלום "source"',
                   "plainText": "שלום", "snapshot": {"values": {"checked": True}}},
                  ensure_ascii=False)


class RichContentMigrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.executescript((ROOT / "schema" / "schema.sql").read_text())
        for migration in sorted(MIGRATIONS.glob("[0-9][0-9][0-9]_*.sql")):
            if int(migration.name[:3]) < 7:
                self.db.executescript(migration.read_text())

    def seed_pair(self, prefix: str, live: str, base: str, content: str | None) -> str:
        notes = 'Legacy notes\nשלום "unchanged"'
        self.db.execute(
            "INSERT INTO tasks (id,title,body,version,content_version,schedule_version,"
            "lifecycle_version,archive_version,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
            (prefix, "Legacy", notes, live, FIRST, live, FIRST, FIRST, NOW, NOW))
        self.db.execute(
            "INSERT INTO task_reminders (id,task_id,reminder_at,version,created_at) VALUES (?,?,?,?,?)",
            (prefix + "-reminder", prefix, NOW, live, NOW))
        shadow = json.dumps({"rich_content": content, "future_field": "keep"}, ensure_ascii=False)
        for kind, entity_id in (("task", prefix), ("task_reminder", prefix + "-reminder")):
            self.db.execute(
                "INSERT INTO sync_payload_shadow (entity_type,entity_id,base_version,"
                "payload_schema_version,raw_payload_json,source_device_id,updated_at) "
                "VALUES (?,?,?,5,?,'old-client',?)", (kind, entity_id, base, shadow, NOW))
        return shadow

    def upgrade(self) -> None:
        self.db.executescript((MIGRATIONS / "007_rich_content.sql").read_text())

    def assert_pair(self, prefix: str, live: str, base: str,
                    expected: str | None, shadow: str) -> None:
        self.assertEqual(self.db.execute(
            "SELECT rich_content,body,version,content_version,schedule_version,lifecycle_version,"
            "archive_version FROM tasks WHERE id=?", (prefix,)).fetchone(),
            (expected, 'Legacy notes\nשלום "unchanged"', live, FIRST, live, FIRST, FIRST))
        self.assertEqual(self.db.execute(
            "SELECT rich_content,version,reminder_at FROM task_reminders WHERE id=?",
            (prefix + "-reminder",)).fetchone(), (expected, live, NOW))
        for kind, entity_id in (("task", prefix), ("task_reminder", prefix + "-reminder")):
            self.assertEqual(self.db.execute(
                "SELECT base_version,raw_payload_json FROM sync_payload_shadow "
                "WHERE entity_type=? AND entity_id=?", (kind, entity_id)).fetchone(), (base, shadow))

    def test_matching_task_and_reminder_restore_exact_document_without_clock_or_notes_changes(self):
        shadow = self.seed_pair("matched", NEXT, NEXT, RICH)
        self.upgrade()
        self.assert_pair("matched", NEXT, NEXT, RICH, shadow)

    def test_older_or_newer_shadow_cannot_bypass_promotion_provenance(self):
        states = (("older-shadow", NEXT, FIRST), ("newer-shadow", FIRST, NEXT))
        shadows = {name: self.seed_pair(name, live, base, RICH) for name, live, base in states}
        self.upgrade()
        for name, live, base in states:
            with self.subTest(provenance=name):
                self.assert_pair(name, live, base, None, shadows[name])

    def test_matching_explicit_null_stays_clear_and_preserves_shadow_for_startup(self):
        shadow = self.seed_pair("cleared", NEXT, NEXT, None)
        self.upgrade()
        self.assert_pair("cleared", NEXT, NEXT, None, shadow)


if __name__ == "__main__":
    unittest.main()
