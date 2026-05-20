from __future__ import annotations

import subprocess
import unittest
from pathlib import Path
from unittest import mock

import send_group_participant_dms as dm


class DirectMessageWindowRecoveryTests(unittest.TestCase):
    def test_target_window_is_open_when_dm_title_includes_date_suffix(self) -> None:
        output = "window=고아라, 2026. 5. 2.\nwindow=ESF 광주지구 전체톡방\nwindow=카카오톡\n"

        self.assertTrue(dm.target_window_is_open(output, "고아라"))
        self.assertEqual("고아라, 2026. 5. 2.", dm.resolve_window_title(dm.parse_window_titles(output), "고아라"))

    def test_non_opening_cell_click_retries_button_before_list_fallback(self) -> None:
        initial = subprocess.CompletedProcess(
            args=["click"],
            returncode=0,
            stdout="CLICK 고은 mode=cell count=2 @ 274,515\nwindow=ESF 광주지구 전체톡방\nwindow=카카오톡\n",
            stderr="",
        )
        retried = subprocess.CompletedProcess(
            args=["click"],
            returncode=0,
            stdout="CLICK 고은 mode=button count=1 @ 250,515\nwindow=고은, 2026. 5. 4.\nwindow=ESF 광주지구 전체톡방\nwindow=카카오톡\n",
            stderr="",
        )

        with mock.patch.object(
            dm,
            "click_participant",
            side_effect=[retried],
        ) as click_mock, mock.patch.object(dm, "open_chat_from_list") as open_mock, mock.patch.object(
            dm, "chat_row_is_available", return_value=True
        ):
            result = dm.ensure_dm_window(
                click_binary=Path("/tmp/click_participant"),
                open_binary=Path("/tmp/open_chat_from_list"),
                row_binary=Path("/tmp/find_chat_row_in_list"),
                friend_search_binary=Path("/tmp/open_friend_via_search"),
                group_chat="ESF 광주지구 전체톡방",
                target="고은",
                initial_result=initial,
                delay_seconds=0.0,
            )

        self.assertEqual(retried, result)
        click_mock.assert_called_once_with(Path("/tmp/click_participant"), "ESF 광주지구 전체톡방", "고은", "button", 1)
        open_mock.assert_not_called()

    def test_blank_titled_window_retries_direct_open_before_list_fallback(self) -> None:
        initial = subprocess.CompletedProcess(
            args=["click"],
            returncode=0,
            stdout="CLICK 박찬영 mode=cell count=2 @ 416,397\nwindow=\nwindow=개발자_스터디_모임\nwindow=카카오톡\n",
            stderr="",
        )
        retried = subprocess.CompletedProcess(
            args=["click"],
            returncode=0,
            stdout="CLICK 박찬영 mode=cell count=2 @ 416,397\nwindow=박찬영\nwindow=개발자_스터디_모임\nwindow=카카오톡\n",
            stderr="",
        )

        with mock.patch.object(dm, "click_participant", return_value=retried) as click_mock, mock.patch.object(
            dm, "open_chat_from_list"
        ) as open_mock, mock.patch.object(dm, "chat_row_is_available", return_value=True):
            result = dm.ensure_dm_window(
                click_binary=Path("/tmp/click_participant"),
                open_binary=Path("/tmp/open_chat_from_list"),
                row_binary=Path("/tmp/find_chat_row_in_list"),
                friend_search_binary=Path("/tmp/open_friend_via_search"),
                group_chat="개발자_스터디_모임",
                target="박찬영",
                initial_result=initial,
                delay_seconds=0.0,
            )

        self.assertEqual(retried, result)
        click_mock.assert_called_once_with(Path("/tmp/click_participant"), "개발자_스터디_모임", "박찬영")
        open_mock.assert_not_called()

    def test_friend_search_fallback_runs_before_chat_list_recovery(self) -> None:
        initial = subprocess.CompletedProcess(
            args=["click"],
            returncode=0,
            stdout="CLICK 기명제 mode=cell count=2 @ 337,775\nwindow=카카오톡\nwindow=ESF 광주지구 전체톡방\n",
            stderr="",
        )
        searched = subprocess.CompletedProcess(
            args=["search"],
            returncode=0,
            stdout="OPEN_FRIEND_DM 기명제 @ 416,360\nwindow=기명제\nwindow=카카오톡\nwindow=ESF 광주지구 전체톡방\n",
            stderr="",
        )

        with mock.patch.object(
            dm,
            "click_participant",
            side_effect=[
                subprocess.CompletedProcess(args=["click"], returncode=0, stdout="window=카카오톡\nwindow=ESF 광주지구 전체톡방\n", stderr=""),
                subprocess.CompletedProcess(args=["click"], returncode=0, stdout="window=카카오톡\nwindow=ESF 광주지구 전체톡방\n", stderr=""),
            ],
        ), mock.patch.object(dm, "chat_row_is_available", return_value=True), mock.patch.object(
            dm, "open_chat_from_list"
        ) as open_mock, mock.patch.object(dm, "open_friend_via_search", return_value=searched) as search_mock:
            result = dm.ensure_dm_window(
                click_binary=Path("/tmp/click_participant"),
                open_binary=Path("/tmp/open_chat_from_list"),
                row_binary=Path("/tmp/find_chat_row_in_list"),
                friend_search_binary=Path("/tmp/open_friend_via_search"),
                group_chat="ESF 광주지구 전체톡방",
                target="기명제",
                initial_result=initial,
                delay_seconds=0.0,
            )

        self.assertEqual(searched, result)
        open_mock.assert_not_called()
        search_mock.assert_called_once_with(Path("/tmp/open_friend_via_search"), "기명제")

    def test_chat_list_recovery_is_last_resort_after_friend_search_failure(self) -> None:
        initial = subprocess.CompletedProcess(
            args=["click"],
            returncode=0,
            stdout="CLICK 정연 mode=cell count=2 @ 337,775\nwindow=카카오톡\nwindow=ESF 광주지구 전체톡방\n",
            stderr="",
        )
        opened = subprocess.CompletedProcess(
            args=["open"],
            returncode=0,
            stdout="OPEN_CHAT 정연 @ 416,360\nwindow=정연\nwindow=카카오톡\n",
            stderr="",
        )
        search_error = subprocess.CalledProcessError(
            returncode=1,
            cmd=["search"],
            output="",
            stderr="Search result not found: 정연",
        )

        with mock.patch.object(
            dm,
            "click_participant",
            side_effect=[
                subprocess.CompletedProcess(args=["click"], returncode=0, stdout="window=카카오톡\nwindow=ESF 광주지구 전체톡방\n", stderr=""),
                subprocess.CompletedProcess(args=["click"], returncode=0, stdout="window=카카오톡\nwindow=ESF 광주지구 전체톡방\n", stderr=""),
            ],
        ), mock.patch.object(dm, "open_friend_via_search", side_effect=search_error), mock.patch.object(
            dm, "chat_row_is_available", return_value=True
        ), mock.patch.object(dm, "open_chat_from_list", return_value=opened) as open_mock:
            result = dm.ensure_dm_window(
                click_binary=Path("/tmp/click_participant"),
                open_binary=Path("/tmp/open_chat_from_list"),
                row_binary=Path("/tmp/find_chat_row_in_list"),
                friend_search_binary=Path("/tmp/open_friend_via_search"),
                group_chat="ESF 광주지구 전체톡방",
                target="정연",
                initial_result=initial,
                delay_seconds=0.0,
            )

        self.assertEqual(opened, result)
        open_mock.assert_called_once_with(Path("/tmp/open_chat_from_list"), "정연")


if __name__ == "__main__":
    unittest.main()
