#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shlex
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any


DEFAULT_JOIN_REGEXES = (
    r"^(?P<names>.+?님)(?:이 들어왔습니다|이 입장했습니다|이 참여했습니다|이 참가했습니다|을 초대했습니다|을 초대했어요)\.?$",
)
VALID_ACTION_TYPES = {"text", "image"}
VALID_ACTION_TARGETS = {"room", "entrant", "both"}
NAME_WITH_HONORIFIC_RE = re.compile(r"(.+?)님")
LEADING_CONNECTOR_RE = re.compile(r"^(?:과|와|및|그리고|,|/|&|\s)+")
TRAILING_CONNECTOR_RE = re.compile(r"(?:과|와|및|그리고|,|/|&|\s)+$")
MULTI_NAME_SPLIT_RE = re.compile(r"\s*(?:,|/|&|그리고|및)\s*")


class ConfigError(ValueError):
    pass


@dataclass(frozen=True)
class WatchOptions:
    chat: str
    poll_interval_seconds: float
    keep_window: bool
    deep_recovery: bool
    trace_ax: bool
    room_chat_id: str | None


@dataclass(frozen=True)
class Action:
    type: str
    target: str
    template: str | None = None
    path: Path | None = None


@dataclass(frozen=True)
class Config:
    config_path: Path
    base_dir: Path
    kmsg_path: str
    watch: WatchOptions
    join_regexes: tuple[str, ...]
    actions: tuple[Action, ...]
    dry_run: bool
    log_system_messages: bool
    dedupe_ttl_seconds: int
    inter_action_delay_seconds: float
    restart_delay_seconds: float
    state_file: Path


@dataclass(frozen=True)
class PlannedDispatch:
    kind: str
    recipient: str
    entrant_name: str | None
    action: Action


class JSONEventStream:
    def __init__(self) -> None:
        self._buffer = ""
        self._decoder = json.JSONDecoder()

    def feed(self, chunk: str) -> list[dict[str, Any]]:
        self._buffer += chunk
        events: list[dict[str, Any]] = []

        while True:
            stripped = self._buffer.lstrip()
            if not stripped:
                self._buffer = ""
                break

            brace_index = stripped.find("{")
            if brace_index == -1:
                self._buffer = ""
                break
            if brace_index > 0:
                stripped = stripped[brace_index:]

            try:
                payload, index = self._decoder.raw_decode(stripped)
            except json.JSONDecodeError:
                self._buffer = stripped
                break

            if isinstance(payload, dict):
                events.append(payload)
            self._buffer = stripped[index:]

        return events


class RecentEventStore:
    def __init__(self, path: Path, ttl_seconds: int) -> None:
        self.path = path
        self.ttl_seconds = ttl_seconds
        self.entries: dict[str, float] = {}
        self._load()

    def _load(self) -> None:
        if not self.path.exists():
            return
        try:
            payload = json.loads(self.path.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            return
        if isinstance(payload, dict):
            raw_entries = payload.get("entries", {})
            if isinstance(raw_entries, dict):
                self.entries = {
                    str(key): float(value)
                    for key, value in raw_entries.items()
                    if isinstance(value, (int, float))
                }
        self.prune()

    def prune(self, now: float | None = None) -> None:
        now = now or time.time()
        cutoff = now - self.ttl_seconds
        self.entries = {
            fingerprint: timestamp
            for fingerprint, timestamp in self.entries.items()
            if timestamp >= cutoff
        }

    def contains(self, fingerprint: str, now: float | None = None) -> bool:
        self.prune(now)
        return fingerprint in self.entries

    def mark(self, fingerprint: str, now: float | None = None) -> None:
        now = now or time.time()
        self.entries[fingerprint] = now
        self.prune(now)
        self._save()

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        payload = {"entries": self.entries}
        temp_path = self.path.with_suffix(f"{self.path.suffix}.tmp")
        temp_path.write_text(
            json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True),
            encoding="utf-8",
        )
        temp_path.replace(self.path)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Watch a KakaoTalk group chat through kmsg and auto-send welcome text/images."
    )
    parser.add_argument(
        "--config",
        default="config.example.json",
        help="Path to the JSON config file. Defaults to ./config.example.json",
    )
    return parser.parse_args(argv)


def load_config(config_path: Path) -> Config:
    if not config_path.exists():
        raise ConfigError(f"설정 파일이 없습니다: {config_path}")

    try:
        raw = json.loads(config_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise ConfigError(f"설정 파일 JSON 파싱 실패: {exc}") from exc

    if not isinstance(raw, dict):
        raise ConfigError("설정 파일 최상위는 JSON object여야 합니다.")

    base_dir = config_path.parent.resolve()
    watch_raw = raw.get("watch", {})
    filters_raw = raw.get("filters", {})
    actions_raw = raw.get("actions", [])

    if not isinstance(watch_raw, dict):
        raise ConfigError("'watch'는 object여야 합니다.")
    if not isinstance(filters_raw, dict):
        raise ConfigError("'filters'는 object여야 합니다.")
    if not isinstance(actions_raw, list) or not actions_raw:
        raise ConfigError("'actions'는 비어 있지 않은 배열이어야 합니다.")

    chat = str(watch_raw.get("chat", "")).strip()
    if not chat:
        raise ConfigError("'watch.chat'이 필요합니다.")

    poll_interval = float(watch_raw.get("poll_interval_seconds", 0.5))
    if poll_interval < 0.2 or poll_interval > 10.0:
        raise ConfigError("'watch.poll_interval_seconds'는 0.2 이상 10.0 이하여야 합니다.")

    watch = WatchOptions(
        chat=chat,
        poll_interval_seconds=poll_interval,
        keep_window=bool(watch_raw.get("keep_window", False)),
        deep_recovery=bool(watch_raw.get("deep_recovery", False)),
        trace_ax=bool(watch_raw.get("trace_ax", False)),
        room_chat_id=_normalize_optional_string(watch_raw.get("room_chat_id")),
    )

    join_regexes = filters_raw.get("join_regexes", list(DEFAULT_JOIN_REGEXES))
    if not isinstance(join_regexes, list) or not join_regexes:
        raise ConfigError("'filters.join_regexes'는 비어 있지 않은 문자열 배열이어야 합니다.")
    for regex in join_regexes:
        if not isinstance(regex, str) or not regex.strip():
            raise ConfigError("'filters.join_regexes'에는 비어 있지 않은 문자열만 들어갈 수 있습니다.")
        re.compile(regex)

    actions = tuple(_parse_action(item, base_dir) for item in actions_raw)

    state_file_value = raw.get("state_file", ".runtime/state.json")
    if not isinstance(state_file_value, str) or not state_file_value.strip():
        raise ConfigError("'state_file'은 문자열이어야 합니다.")
    state_file = _resolve_path(state_file_value, base_dir)

    config = Config(
        config_path=config_path.resolve(),
        base_dir=base_dir,
        kmsg_path=str(raw.get("kmsg_path", "kmsg")).strip() or "kmsg",
        watch=watch,
        join_regexes=tuple(join_regexes),
        actions=actions,
        dry_run=bool(raw.get("dry_run", True)),
        log_system_messages=bool(raw.get("log_system_messages", True)),
        dedupe_ttl_seconds=int(raw.get("dedupe_ttl_seconds", 86400)),
        inter_action_delay_seconds=float(raw.get("inter_action_delay_seconds", 1.0)),
        restart_delay_seconds=float(raw.get("restart_delay_seconds", 3.0)),
        state_file=state_file,
    )
    _validate_runtime(config)
    return config


def _parse_action(raw: Any, base_dir: Path) -> Action:
    if not isinstance(raw, dict):
        raise ConfigError("각 action은 object여야 합니다.")

    action_type = str(raw.get("type", "")).strip()
    target = str(raw.get("target", "")).strip()

    if action_type not in VALID_ACTION_TYPES:
        raise ConfigError(f"지원하지 않는 action.type 입니다: {action_type}")
    if target not in VALID_ACTION_TARGETS:
        raise ConfigError(f"지원하지 않는 action.target 입니다: {target}")

    if action_type == "text":
        template = raw.get("template")
        if not isinstance(template, str) or not template.strip():
            raise ConfigError("text action에는 비어 있지 않은 'template'이 필요합니다.")
        return Action(type=action_type, target=target, template=template.strip(), path=None)

    path_value = raw.get("path")
    if not isinstance(path_value, str) or not path_value.strip():
        raise ConfigError("image action에는 비어 있지 않은 'path'가 필요합니다.")
    return Action(
        type=action_type,
        target=target,
        template=None,
        path=_resolve_path(path_value, base_dir),
    )


def _validate_runtime(config: Config) -> None:
    if config.dedupe_ttl_seconds <= 0:
        raise ConfigError("'dedupe_ttl_seconds'는 1 이상이어야 합니다.")
    if config.inter_action_delay_seconds < 0:
        raise ConfigError("'inter_action_delay_seconds'는 음수일 수 없습니다.")
    if config.restart_delay_seconds < 0:
        raise ConfigError("'restart_delay_seconds'는 음수일 수 없습니다.")

    for action in config.actions:
        if action.type == "image" and (action.path is None or not action.path.exists()):
            raise ConfigError(f"이미지 파일을 찾을 수 없습니다: {action.path}")

    if shutil.which(config.kmsg_path) is None and not Path(config.kmsg_path).exists():
        raise ConfigError(
            f"'kmsg' 실행 파일을 찾을 수 없습니다: {config.kmsg_path}\n"
            "먼저 kmsg를 설치하고 PATH 또는 'kmsg_path'를 확인해 주세요."
        )

    try:
        help_output = subprocess.run(
            [config.kmsg_path, "--help"],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
    except (FileNotFoundError, subprocess.CalledProcessError) as exc:
        raise ConfigError(f"kmsg 도움말 확인에 실패했습니다: {exc}") from exc

    if "watch" not in help_output:
        raise ConfigError(
            "현재 설치된 kmsg는 'watch' 명령을 지원하지 않습니다.\n"
            "이 자동화는 'kmsg watch --json --include-system'을 지원하는 버전이 필요합니다."
        )


def _resolve_path(value: str, base_dir: Path) -> Path:
    candidate = Path(value).expanduser()
    if not candidate.is_absolute():
        candidate = (base_dir / candidate).resolve()
    return candidate


def _normalize_optional_string(value: Any) -> str | None:
    if value is None:
        return None
    normalized = str(value).strip()
    return normalized or None


def normalize_space(value: str) -> str:
    return " ".join(value.replace("\u00a0", " ").split())


def clean_member_name(value: str) -> str:
    candidate = normalize_space(value.strip())
    candidate = LEADING_CONNECTOR_RE.sub("", candidate)
    candidate = TRAILING_CONNECTOR_RE.sub("", candidate)
    candidate = candidate.strip("()[]{}<>")
    candidate = normalize_space(candidate)
    return candidate


def parse_names_blob(blob: str) -> list[str]:
    normalized = normalize_space(blob)
    extracted: list[str] = []

    for match in NAME_WITH_HONORIFIC_RE.finditer(normalized):
        candidate = clean_member_name(match.group(1))
        if candidate:
            extracted.append(candidate)

    if not extracted:
        parts = [clean_member_name(part) for part in MULTI_NAME_SPLIT_RE.split(normalized)]
        extracted.extend(part for part in parts if part)

    return unique_preserving_order(extracted)


def extract_joined_members(message_body: str, join_regexes: tuple[str, ...]) -> list[str]:
    body = normalize_space(message_body.rstrip())
    for regex in join_regexes:
        match = re.match(regex, body)
        if not match:
            continue

        group_dict = match.groupdict()
        if group_dict.get("names"):
            return parse_names_blob(group_dict["names"])
        if group_dict.get("name"):
            name = clean_member_name(group_dict["name"])
            return [name] if name else []
        if match.groups():
            return parse_names_blob(match.group(1))

    return []


def unique_preserving_order(values: list[str]) -> list[str]:
    seen: set[str] = set()
    ordered: list[str] = []
    for value in values:
        if value in seen:
            continue
        seen.add(value)
        ordered.append(value)
    return ordered


def build_event_fingerprint(chat: str, body: str, time_raw: str | None, joined_members: list[str]) -> str:
    payload = "\u001f".join([chat, time_raw or "", body, "|".join(joined_members)])
    return hashlib.sha1(payload.encode("utf-8")).hexdigest()


def plan_dispatches(config: Config, joined_members: list[str]) -> list[PlannedDispatch]:
    dispatches: list[PlannedDispatch] = []
    for action in config.actions:
        if action.target in {"room", "both"}:
            dispatches.append(
                PlannedDispatch(
                    kind="room",
                    recipient=config.watch.chat,
                    entrant_name=joined_members[0] if joined_members else None,
                    action=action,
                )
            )

        if action.target in {"entrant", "both"}:
            for entrant_name in joined_members:
                dispatches.append(
                    PlannedDispatch(
                        kind="entrant",
                        recipient=entrant_name,
                        entrant_name=entrant_name,
                        action=action,
                    )
                )

    return dispatches


def render_template(
    template: str,
    *,
    chat: str,
    joined_members: list[str],
    entrant_name: str | None,
    event_body: str,
) -> str:
    context = {
        "chat": chat,
        "count": len(joined_members),
        "event_body": event_body,
        "name": entrant_name or (joined_members[0] if joined_members else ""),
        "names": ", ".join(joined_members),
    }
    try:
        return template.format_map(context)
    except KeyError as exc:
        raise ConfigError(f"지원하지 않는 템플릿 변수입니다: {exc}") from exc


def build_watch_command(config: Config) -> list[str]:
    command = [
        config.kmsg_path,
        "watch",
        config.watch.chat,
        "--json",
        "--include-system",
        "--poll-interval",
        str(config.watch.poll_interval_seconds),
    ]
    if config.watch.keep_window:
        command.append("--keep-window")
    if config.watch.deep_recovery:
        command.append("--deep-recovery")
    if config.watch.trace_ax:
        command.append("--trace-ax")
    return command


def build_send_command(config: Config, dispatch: PlannedDispatch, event_body: str, joined_members: list[str]) -> list[str]:
    if dispatch.action.type == "text":
        message = render_template(
            dispatch.action.template or "",
            chat=config.watch.chat,
            joined_members=joined_members,
            entrant_name=dispatch.entrant_name,
            event_body=event_body,
        )
        if dispatch.kind == "room" and config.watch.room_chat_id:
            command = [config.kmsg_path, "send", "--chat-id", config.watch.room_chat_id, message]
        else:
            command = [config.kmsg_path, "send", dispatch.recipient, message]
    else:
        command = [config.kmsg_path, "send-image", dispatch.recipient, str(dispatch.action.path)]

    if config.watch.keep_window:
        command.append("--keep-window")
    if config.watch.deep_recovery:
        command.append("--deep-recovery")
    if config.watch.trace_ax:
        command.append("--trace-ax")
    return command


def log(message: str) -> None:
    timestamp = time.strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{timestamp}] {message}", flush=True)


def handle_event(event: dict[str, Any], config: Config, recent_events: RecentEventStore) -> None:
    if event.get("event") != "system":
        return

    message = event.get("message", {})
    if not isinstance(message, dict):
        return

    body = str(message.get("body", "")).strip()
    if not body:
        return

    if config.log_system_messages:
        log(f"system event: {body}")

    joined_members = extract_joined_members(body, config.join_regexes)
    if not joined_members:
        return

    fingerprint = build_event_fingerprint(
        chat=str(event.get("chat", config.watch.chat)),
        body=body,
        time_raw=message.get("time_raw"),
        joined_members=joined_members,
    )
    if recent_events.contains(fingerprint):
        log(f"skip duplicate join event for {', '.join(joined_members)}")
        return

    dispatches = plan_dispatches(config, joined_members)
    if not dispatches:
        log("join event detected, but there are no matching actions to dispatch.")
        recent_events.mark(fingerprint)
        return

    log(f"join detected: {', '.join(joined_members)}")
    had_success = False
    had_failure = False

    for index, dispatch in enumerate(dispatches):
        command = build_send_command(config, dispatch, body, joined_members)
        display_command = shlex.join(command)

        if config.dry_run:
            log(f"[dry-run] {dispatch.kind} -> {dispatch.recipient}: {display_command}")
            had_success = True
        else:
            try:
                result = subprocess.run(
                    command,
                    check=True,
                    capture_output=True,
                    text=True,
                )
                stdout = result.stdout.strip()
                if stdout:
                    log(f"kmsg output: {stdout}")
                log(f"sent {dispatch.action.type} to {dispatch.recipient}")
                had_success = True
            except subprocess.CalledProcessError as exc:
                had_failure = True
                stderr = exc.stderr.strip() if exc.stderr else str(exc)
                log(f"send failed for {dispatch.recipient}: {stderr}")

        if index < len(dispatches) - 1 and config.inter_action_delay_seconds > 0:
            time.sleep(config.inter_action_delay_seconds)

    if had_success:
        recent_events.mark(fingerprint)
        if had_failure:
            log("join event had partial failures, but it was marked as handled to avoid duplicate welcomes.")


def run_watch_loop(config: Config) -> int:
    recent_events = RecentEventStore(config.state_file, config.dedupe_ttl_seconds)
    command = build_watch_command(config)

    while True:
        log(f"starting watcher: {shlex.join(command)}")
        parser = JSONEventStream()
        try:
            process = subprocess.Popen(
                command,
                stdout=subprocess.PIPE,
                stderr=None,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
            )
        except FileNotFoundError as exc:
            raise ConfigError(f"kmsg 실행 실패: {exc}") from exc

        try:
            assert process.stdout is not None
            for line in process.stdout:
                for event in parser.feed(line):
                    handle_event(event, config, recent_events)
        except KeyboardInterrupt:
            process.terminate()
            process.wait(timeout=5)
            log("watcher stopped by user")
            return 0

        return_code = process.wait()
        if return_code == 0:
            log("watcher exited normally")
        else:
            log(f"watcher exited with code {return_code}")

        if config.restart_delay_seconds == 0:
            return return_code

        log(f"restarting watcher in {config.restart_delay_seconds} seconds")
        time.sleep(config.restart_delay_seconds)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        config = load_config(Path(args.config).expanduser())
        log(f"loaded config: {config.config_path}")
        return run_watch_loop(config)
    except ConfigError as exc:
        print(f"설정 오류: {exc}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("\n중단되었습니다.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
