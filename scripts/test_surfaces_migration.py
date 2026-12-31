"""Upgrade a database with one chat to several chats and read what became of it.

Needs psql and DATABASE_URL of a server where the role may create databases:
    DATABASE_URL=postgres://... python3 scripts/test_surfaces_migration.py
"""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from urllib.parse import urlsplit, urlunsplit


ROOT = Path(__file__).resolve().parents[1]
STEP = "0169_mattermost__surfaces.sql"
SERVER = os.environ.get("DATABASE_URL")

MATTERMOST = "abcdefghijklmnopqrstuvwxyz"
SLACK = "U0ABC123"
DISCORD = "123456789012345678"

# Numbers are what Telegram and WhatsApp share. 101 to 106 differ only in what
# the database says about each; the rest is history that says nothing of them.
HISTORY = f"""
insert into installation.setting values ('KUMONREN_TELEGRAM_TOKEN', 'x', true);
insert into mattermost.account (mattermost_user_id, person_id) values
  ('101', 'telegram-post'), ('102', 'whatsapp-post'), ('103', 'whatsapp-chat'),
  ('104', 'both-posts'), ('105', 'post-and-chat'), ('106', 'no-evidence'),
  ('{MATTERMOST}', 'mattermost'), ('{SLACK}', 'slack'), ('{DISCORD}', 'discord');
insert into mattermost.post (post_id, channel_id, mattermost_user_id) values
  ('101-1', '101', '101'), ('wa-a', '102', '102'), ('104-1', '104', '104'),
  ('wa-b', '104', '104'), ('105-1', '105', '105'),
  ('-200-g3', '-200', '999'), ('wa-c', '998', '998');
insert into mattermost.whatsapp_chat (channel_id, phone, written_ms) values
  ('103', '103', 1), ('105', '105', 1), ('998', '998', 1);
insert into mattermost.imported_account values
  ('101', 'telegram-post'), ('104', 'both-posts'), ('106', 'no-evidence'),
  ('107', 'removed');
"""

ACCOUNTS = {
    "101": "telegram",
    "102": "whatsapp",
    "103": "whatsapp",
    # Evidence of both chats: the link is of neither until it is made again.
    "104": "unknown",
    "105": "unknown",
    "106": "unknown",
    MATTERMOST: "mattermost",
    SLACK: "slack",
    DISCORD: "discord",
}


@unittest.skipUnless(SERVER and shutil.which("psql"), "needs psql and DATABASE_URL")
class SurfacesMigrationTest(unittest.TestCase):
    def setUp(self):
        self.name = f"surfaces_{os.getpid()}"
        self.url = urlunsplit(urlsplit(SERVER)._replace(path=f"/{self.name}"))
        self.psql(SERVER, f"create database {self.name}")
        self.addCleanup(
            self.psql, SERVER, f"drop database {self.name} with (force)"
        )
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.before, self.after = work / "before", work / "after"
        self.before.mkdir()
        self.after.mkdir()
        for migration in sorted((ROOT / "migrations").glob("*.sql")):
            if migration.name < STEP:
                shutil.copy(migration, self.before)
                shutil.copy(migration, self.after)
        shutil.copy(ROOT / "migrations" / STEP, self.after)

    def psql(self, url, sql):
        return subprocess.run(
            ["psql", url, "-XqAt", "-F", " ", "-v", "ON_ERROR_STOP=1", "-c", sql],
            check=True, capture_output=True, text=True,
        ).stdout.splitlines()

    def migrate(self, directory):
        subprocess.run(
            ["sh", str(ROOT / "scripts" / "migrate.sh"), str(directory)],
            check=True, capture_output=True, text=True,
            env=dict(os.environ, DATABASE_URL=self.url),
        )

    def rows(self, sql):
        return [tuple(line.split(" ")) for line in self.psql(self.url, sql)]

    def test_each_link_goes_where_its_own_history_says(self):
        self.migrate(self.before)
        self.psql(self.url, HISTORY)
        self.migrate(self.after)

        self.assertEqual(
            dict(self.rows(
                "select mattermost_user_id, surface from mattermost.account"
            )),
            ACCOUNTS,
        )
        # A linked number without a chat may be imported again; a removed one
        # stays removed on both.
        self.assertEqual(
            sorted(self.rows(
                "select mattermost_user_id, surface"
                " from mattermost.imported_account"
            )),
            [("101", "telegram"), ("107", "telegram"), ("107", "whatsapp")],
        )
        self.assertEqual(
            dict(self.rows("select post_id, surface from mattermost.post")),
            {
                "101-1": "telegram", "104-1": "telegram", "105-1": "telegram",
                "-200-g3": "telegram", "wa-a": "whatsapp", "wa-b": "whatsapp",
                "wa-c": "whatsapp",
            },
        )


if __name__ == "__main__":
    unittest.main()
