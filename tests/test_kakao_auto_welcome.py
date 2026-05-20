from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from kakao_auto_welcome import (
    Action,
    Config,
    JSONEventStream,
    PlannedDispatch,
    RecentEventStore,
    WatchOptions,
    build_event_fingerprint,
    extract_joined_members,
    plan_dispatches,
)


class JSONEventStreamTests(unittest.TestCase):
    def test_feed_parses_pretty_json_stream(self) -> None:
        stream = JSONEventStream()
        chunks = [
            '{\n  "chat": "테스트방",\n  "event": "system",\n  "message": {\n',
            '    "body": "홍길동님이 들어왔습니다."\n  }\n}\n\n{\n',
            '  "chat": "테스트방",\n  "event": "message",\n  "message": {\n',
            '    "body": "안녕하세요"\n  }\n}\n\n',
        ]

        parsed = []
        for chunk in chunks:
            parsed.extend(stream.feed(chunk))

        self.assertEqual(2, len(parsed))
        self.assertEqual("system", parsed[0]["event"])
        self.assertEqual("message", parsed[1]["event"])


class JoinParsingTests(unittest.TestCase):
    def test_extract_joined_members_single(self) -> None:
        names = extract_joined_members(
            "홍길동님이 들어왔습니다.",
            (
                r"^(?P<names>.+?님)(?:이 들어왔습니다|을 초대했습니다)\.?$",
            ),
        )
        self.assertEqual(["홍길동"], names)

    def test_extract_joined_members_multiple(self) -> None:
        names = extract_joined_members(
            "홍길동님과 김철수님을 초대했습니다.",
            (
                r"^(?P<names>.+?님)(?:이 들어왔습니다|을 초대했습니다)\.?$",
            ),
        )
        self.assertEqual(["홍길동", "김철수"], names)


class DispatchPlanningTests(unittest.TestCase):
    def test_plan_dispatches_room_and_entrant(self) -> None:
        config = Config(
            config_path=Path("/tmp/config.json"),
            base_dir=Path("/tmp"),
            kmsg_path="kmsg",
            watch=WatchOptions(
                chat="환영방",
                poll_interval_seconds=0.5,
                keep_window=False,
                deep_recovery=False,
                trace_ax=False,
                room_chat_id=None,
            ),
            join_regexes=(),
            actions=(
                Action(type="text", target="both", template="{names}", path=None),
            ),
            dry_run=True,
            log_system_messages=True,
            dedupe_ttl_seconds=60,
            inter_action_delay_seconds=0.0,
            restart_delay_seconds=0.0,
            state_file=Path("/tmp/state.json"),
        )

        dispatches = plan_dispatches(config, ["홍길동", "김철수"])

        self.assertEqual(
            [
                PlannedDispatch(kind="room", recipient="환영방", entrant_name="홍길동", action=config.actions[0]),
                PlannedDispatch(kind="entrant", recipient="홍길동", entrant_name="홍길동", action=config.actions[0]),
                PlannedDispatch(kind="entrant", recipient="김철수", entrant_name="김철수", action=config.actions[0]),
            ],
            dispatches,
        )


class RecentEventStoreTests(unittest.TestCase):
    def test_store_prunes_old_entries(self) -> None:
        with tempfile.TemporaryDirectory() as temp_dir:
            path = Path(temp_dir) / "state.json"
            store = RecentEventStore(path, ttl_seconds=5)
            fingerprint = build_event_fingerprint("방", "홍길동님이 들어왔습니다", "10:00", ["홍길동"])
            store.mark(fingerprint, now=100.0)
            self.assertTrue(store.contains(fingerprint, now=102.0))
            self.assertFalse(store.contains(fingerprint, now=106.0))


if __name__ == "__main__":
    unittest.main()
