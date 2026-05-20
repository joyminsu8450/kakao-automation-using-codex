# KakaoTalk Auto Welcome

`kmsg watch --json --include-system` 으로 특정 단톡방의 시스템 메시지를 감시하고, 새 입장자 감지 시 텍스트나 이미지를 자동 발송하는 작은 파이썬 래퍼입니다.

가장 안정적인 사용 방식은:

- 특정 단톡방을 감시
- "홍길동님이 들어왔습니다", "홍길동님을 초대했습니다" 같은 시스템 메시지를 감지
- 같은 단톡방으로 환영 메시지나 이미지를 자동 전송

개인톡 발송도 `target: "entrant"` 또는 `target: "both"`로 시도할 수 있지만, 이 경우에는 카카오톡 검색 결과에서 이름이 유일하게 잡혀야 해서 단톡방 회신보다 덜 안정적입니다.

## 전제 조건

- macOS
- 카카오톡 설치
- `kmsg` 설치 및 손쉬운 사용 권한 허용
- `python3` 사용 가능

`kmsg` 설치 예시는 원본 저장소 기준으로 아래와 같습니다.

```bash
brew install channprj/tap/kmsg
```

설치 후 확인:

```bash
kmsg status
kmsg chats --json
```

## 파일 구성

- `kakao_auto_welcome.py`: 감시 및 자동 발송 스크립트
- `config.example.json`: 예시 설정
- `tests/test_kakao_auto_welcome.py`: 파서/중복방지 테스트

## 빠른 시작

1. 설정 파일 수정

```bash
cp config.example.json config.json
```

수정할 핵심 값:

- `watch.chat`: 감시할 단톡방 이름
- `actions[].template`: 보낼 텍스트
- `dry_run`: 처음에는 `true` 유지 권장

이미지를 같이 보내고 싶다면 `actions` 배열에 아래 항목을 추가하면 됩니다.

```json
{
  "type": "image",
  "target": "room",
  "path": "/absolute/path/to/welcome.png"
}
```

2. 드라이런 실행

```bash
python3 kakao_auto_welcome.py --config config.json
```

3. 단톡방에 테스트 계정을 입장시키고 로그 확인

`dry_run: true` 상태에서는 실제 발송 대신 어떤 `kmsg` 명령을 실행할지 로그만 남깁니다.

4. 실제 발송으로 전환

설정에서 `dry_run`을 `false`로 바꾼 뒤 다시 실행합니다.

## 설정 설명

예시:

```json
{
  "watch": {
    "chat": "우리 단톡방",
    "poll_interval_seconds": 0.5,
    "room_chat_id": null
  },
  "filters": {
    "join_regexes": [
      "^(?P<names>.+?님)(?:이 들어왔습니다|이 입장했습니다|이 참여했습니다|이 참가했습니다|을 초대했습니다|을 초대했어요)\\.?$"
    ]
  },
  "actions": [
    {
      "type": "text",
      "target": "room",
      "template": "{names}님, 환영합니다."
    }
  ]
}
```

### `filters.join_regexes`

기본값은 아래 계열 문구를 잡습니다.

- `홍길동님이 들어왔습니다.`
- `홍길동님이 입장했습니다.`
- `홍길동님을 초대했습니다.`

카카오톡 UI 문구가 다르게 잡히면 로그에 찍힌 실제 시스템 메시지를 보고 정규식을 바꾸면 됩니다.

### `actions`

각 액션은 아래 조합을 지원합니다.

- `type: "text"`: `kmsg send`
- `type: "image"`: `kmsg send-image`
- `target: "room"`: 감시 중인 단톡방으로 전송
- `target: "entrant"`: 입장자 이름으로 개인톡 전송 시도
- `target: "both"`: 단톡방과 입장자 개인톡 둘 다 시도

텍스트 템플릿에서 사용할 수 있는 변수:

- `{name}`: 현재 입장자 1명
- `{names}`: 입장자 전체 목록
- `{count}`: 입장자 수
- `{chat}`: 감시 중인 채팅방 이름
- `{event_body}`: 원본 시스템 메시지

### `watch.room_chat_id`

텍스트를 단톡방으로 보낼 때는 `kmsg send --chat-id`를 쓰고 싶다면 여기 넣을 수 있습니다.

찾는 방법:

```bash
kmsg chats --json
```

주의:

- 현재 `kmsg send-image`는 README 기준으로 `--chat-id`가 없어서, 이미지 전송은 단톡방 이름 검색 경로를 사용합니다.
- 같은 이름의 방이 여러 개면 이미지 액션은 의도한 방이 아닐 수 있습니다.

## 실행 팁

- 처음에는 `dry_run: true`로 시스템 메시지가 어떻게 잡히는지 확인하세요.
- `log_system_messages: true`이면 날짜 구분선 같은 시스템 메시지도 모두 로그에 남습니다.
- `.runtime/state.json`에 최근 처리한 입장 이벤트 해시를 저장해서 중복 발송을 줄입니다.

## 테스트

```bash
python3 -m unittest discover -s tests
```

## 단톡 참여자 개인톡 전송

`kmsg`의 전역 검색창 포커스가 불안정할 때는, 열린 단톡방의 `대화상대 N명` 팝오버에서 참여자 셀을 더블클릭해 1:1 창을 먼저 연 뒤 전송하는 우회 스크립트를 사용할 수 있습니다.

전제:

- 대상 단톡방 창이 이미 열려 있어야 함
- 상단 `대화상대 N명` 버튼이 보이는 상태여야 함

예시:

```bash
python3 send_group_participant_dms.py \
  --chat "개발자_스터디_모임" \
  --message "개인톡보내기_성공." \
  --exclude "김민수"
```

관련 도구:

- `tools/list_participants.swift`: 팝오버에서 참여자 이름 추출
- `tools/click_participant.swift`: 참여자 셀 더블클릭으로 개인 대화창 열기
- `send_group_participant_dms.py`: 참여자별 개인톡 순차 전송 래퍼

## 알려진 제약

- 이 스크립트는 `kmsg`가 열어 주는 카카오톡 UI 상태에 의존합니다.
- 입장자 개인톡 자동 발송은 이름 중복, 검색 결과 우선순위 때문에 실패할 수 있습니다.
- `kmsg` 자체도 비공식 도구라서, 사용 전 관련 약관과 운영 정책은 직접 확인하는 게 좋습니다.
