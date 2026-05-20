#!/usr/bin/env python3
from __future__ import annotations

import argparse
import subprocess
import sys
import time
from pathlib import Path


ROOT = Path(__file__).resolve().parent
TOOLS_DIR = ROOT / "tools"
LIST_SCRIPT = TOOLS_DIR / "list_participants.swift"
CLICK_SCRIPT = TOOLS_DIR / "click_participant.swift"
SEND_IMAGE_SCRIPT = TOOLS_DIR / "send_image_in_open_chat.swift"
OPEN_CHAT_SCRIPT = TOOLS_DIR / "open_chat_from_list.swift"
ROW_FINDER_SCRIPT = TOOLS_DIR / "find_chat_row_in_list.swift"
OPEN_FRIEND_SEARCH_SCRIPT = TOOLS_DIR / "open_chat_via_search.swift"


def run(command: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, check=check, capture_output=True, text=True)


def compile_tool(source: Path, output: Path) -> None:
    run(["swiftc", str(source), "-o", str(output)])


def list_participants(binary: Path, chat_title: str) -> list[str]:
    result = run([str(binary), chat_title])
    return [line.strip() for line in result.stdout.splitlines() if line.strip()]


def click_participant(
    binary: Path,
    chat_title: str,
    participant_name: str,
    click_mode: str = "cell",
    click_count: int = 2,
) -> subprocess.CompletedProcess[str]:
    return run([str(binary), chat_title, participant_name, click_mode, str(click_count)])


def open_chat_from_list(binary: Path, chat_title: str) -> subprocess.CompletedProcess[str]:
    return run([str(binary), chat_title])


def open_friend_via_search(binary: Path, participant_name: str) -> subprocess.CompletedProcess[str]:
    return run([str(binary), participant_name])


def parse_window_titles(output: str) -> list[str]:
    titles: list[str] = []
    for raw_line in output.splitlines():
        line = raw_line.strip()
        if line.startswith("window="):
            titles.append(line.partition("=")[2])
    return titles


def resolve_window_title(titles: list[str], target: str) -> str | None:
    for title in titles:
        if title == target:
            return title

    dated_prefix = f"{target},"
    for title in titles:
        if title.startswith(dated_prefix):
            return title

    return None


def target_window_is_open(output: str, target: str) -> bool:
    return resolve_window_title(parse_window_titles(output), target) is not None


def chat_row_is_available(binary: Path, chat_title: str) -> bool:
    result = run([str(binary), chat_title], check=False)
    counts: dict[str, int] = {}
    for raw_line in result.stdout.splitlines():
        line = raw_line.strip()
        if "=" not in line:
            continue
        key, _, value = line.partition("=")
        if key not in {"count", "visible_count"}:
            continue
        try:
            counts[key] = int(value)
        except ValueError:
            continue

    visible_count = counts.get("visible_count")
    if visible_count is not None:
        return visible_count > 0
    return counts.get("count", 0) > 0


def ensure_dm_window(
    *,
    click_binary: Path,
    open_binary: Path,
    row_binary: Path,
    friend_search_binary: Path,
    group_chat: str,
    target: str,
    initial_result: subprocess.CompletedProcess[str],
    delay_seconds: float,
) -> subprocess.CompletedProcess[str]:
    result = initial_result
    titles = parse_window_titles(result.stdout)
    if resolve_window_title(titles, target) is not None:
        return result

    # KakaoTalk sometimes opens the DM window first with an empty title.
    if "" in titles:
        retry_result = click_participant(click_binary, group_chat, target)
        result = retry_result
        if target_window_is_open(result.stdout, target):
            return result

    for retry_mode, retry_count in [("button", 1), ("action", 1)]:
        retry_result = click_participant(click_binary, group_chat, target, retry_mode, retry_count)
        result = retry_result
        if target_window_is_open(result.stdout, target):
            return result

    if delay_seconds > 0:
        time.sleep(delay_seconds)

    try:
        return open_friend_via_search(friend_search_binary, target)
    except subprocess.CalledProcessError as search_error:
        if not chat_row_is_available(row_binary, target):
            raise search_error

        if delay_seconds > 0:
            time.sleep(delay_seconds)
        return open_chat_from_list(open_binary, target)


def send_text_dm(participant_name: str, message: str) -> subprocess.CompletedProcess[str]:
    return run(["kmsg", "send", participant_name, message, "--deep-recovery", "--keep-window"])


def send_image_dm(participant_name: str, image_path: Path) -> subprocess.CompletedProcess[str]:
    image_binary = Path("/tmp/send_image_in_open_chat")
    return run([str(image_binary), participant_name, str(image_path)])


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Send a DM to each participant in an open KakaoTalk group chat without relying on global search focus."
    )
    parser.add_argument("--chat", required=True, help="Open group chat window title")
    payload_group = parser.add_mutually_exclusive_group(required=True)
    payload_group.add_argument("--message", help="DM text to send")
    payload_group.add_argument("--image", help="Image file to send")
    parser.add_argument(
        "--exclude",
        action="append",
        default=[],
        help="Participant name to skip. Repeatable.",
    )
    parser.add_argument(
        "--delay-seconds",
        type=float,
        default=0.7,
        help="Delay between participant interactions",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Only list targets and planned actions without sending.",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        sys.stdout.reconfigure(line_buffering=True)
    except Exception:
        pass

    list_binary = Path("/tmp/list_participants")
    click_binary = Path("/tmp/click_participant")
    image_binary = Path("/tmp/send_image_in_open_chat")
    open_binary = Path("/tmp/open_chat_from_list")
    row_binary = Path("/tmp/find_chat_row_in_list")
    friend_search_binary = Path("/tmp/open_friend_via_search")
    compile_tool(LIST_SCRIPT, list_binary)
    compile_tool(CLICK_SCRIPT, click_binary)
    compile_tool(SEND_IMAGE_SCRIPT, image_binary)
    compile_tool(OPEN_CHAT_SCRIPT, open_binary)
    compile_tool(ROW_FINDER_SCRIPT, row_binary)
    compile_tool(OPEN_FRIEND_SEARCH_SCRIPT, friend_search_binary)

    try:
        participants = list_participants(list_binary, args.chat)
    except subprocess.CalledProcessError as exc:
        print(exc.stderr.strip() or exc.stdout.strip() or str(exc), file=sys.stderr)
        return 1

    excludes = set(args.exclude)
    targets = [name for name in participants if name not in excludes]

    if not targets:
        print("No DM targets found after exclusions.", flush=True)
        return 0

    print(f"participants={participants}", flush=True)
    print(f"targets={targets}", flush=True)

    if args.dry_run:
        for target in targets:
            if args.message:
                print(f"[dry-run] would open DM and send to {target}: {args.message}", flush=True)
            else:
                print(f"[dry-run] would open DM and send image to {target}: {args.image}", flush=True)
        return 0

    failures: list[str] = []
    image_path = Path(args.image).expanduser().resolve() if args.image else None
    if image_path is not None and not image_path.exists():
        print(f"Image file not found: {image_path}", file=sys.stderr)
        return 1

    for index, target in enumerate(targets):
        print(f"== {target} ==", flush=True)
        try:
            try:
                resolved_result = open_friend_via_search(friend_search_binary, target)
                if resolved_result.stdout.strip():
                    print(resolved_result.stdout.strip(), flush=True)
            except subprocess.CalledProcessError:
                click_result = click_participant(click_binary, args.chat, target)
                if click_result.stdout.strip():
                    print(click_result.stdout.strip(), flush=True)

                time.sleep(args.delay_seconds)

                resolved_result = ensure_dm_window(
                    click_binary=click_binary,
                    open_binary=open_binary,
                    row_binary=row_binary,
                    friend_search_binary=friend_search_binary,
                    group_chat=args.chat,
                    target=target,
                    initial_result=click_result,
                    delay_seconds=args.delay_seconds,
                )
                if resolved_result is not click_result and resolved_result.stdout.strip():
                    print(resolved_result.stdout.strip(), flush=True)
                if resolved_result is not click_result and args.delay_seconds > 0:
                    time.sleep(args.delay_seconds)
        except subprocess.CalledProcessError as exc:
            failures.append(target)
            print(exc.stderr.strip() or exc.stdout.strip() or f"failed to open DM for {target}", file=sys.stderr)
            continue

        try:
            if args.message:
                send_result = send_text_dm(target, args.message)
            else:
                assert image_path is not None
                window_title = resolve_window_title(parse_window_titles(resolved_result.stdout), target) or target
                send_result = send_image_dm(window_title, image_path)
            if send_result.stdout.strip():
                print(send_result.stdout.strip(), flush=True)
        except subprocess.CalledProcessError as exc:
            failures.append(target)
            print(exc.stderr.strip() or exc.stdout.strip() or f"failed to send DM to {target}", file=sys.stderr)

        if index < len(targets) - 1:
            time.sleep(args.delay_seconds)

    if failures:
        print(f"failed_targets={failures}", flush=True)
        return 2

    print("all targets completed", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
