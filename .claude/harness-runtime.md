# Harness Runtime Adapter — 런타임 종속부 매핑 (단일 소스)

이 하네스의 절차(스킬)는 **역할(role)**로 서술하는 것을 지향하고, 역할이 어떤 런타임 도구에 대응하는지는 **이 표가 단일 소스**다.
런타임(Claude Code → 다른 에이전트 CLI)을 교체할 때 고치는 곳이 이 표 한 장에 머무는지가 이식성의 판정 기준이다.

## ⚠ 이 표는 측정해야 유효하다

**2026-10-31 실측에서 이 표의 네 행이 틀려 있었다.** 표에 `TaskCreate`·`TaskList`·`TaskUpdate`·`Grep`·`Glob`·`AskUserQuestion`·`CronCreate` 가 적혀 있었지만, 스폰된 서브에이전트에게 그 도구들이 **존재하지 않았다.** 즉 시니어의 위임 메커니즘("`TaskCreate`로 주니어에게 작업 생성")이 **작동할 수 없는 상태로 일곱 군데에 지시되어 있었다.**

표가 틀렸다는 것을 아무도 몰랐던 이유는 **아무도 다시 재지 않았기 때문**이다. 그래서 측정 절차를 표와 같은 파일에 둔다.

### 재측정 절차 (런타임 업데이트 후 · 새 세션 시작 시)

1. 서브에이전트 하나를 스폰해 **도구를 호출하지 말고** 자기 도구 이름 전체를 보고하게 한다 (즉시 가능 / 지연 / 없음 셋으로 구분).
2. 아래 표의 "도구" 열과 대조한다. 어긋나면 **표를 고치고**, 그 도구를 지시하는 스킬·에이전트 자리를 전부 찾아 고친다:
   `rg -n 'TaskCreate|TaskList|TaskUpdate|Grep|Glob|AskUserQuestion|CronCreate' .claude CLAUDE.md`
3. 아래 **반영 시점** 표를 보고, 새 세션이 필요한 변경이면 재시작한 뒤 1번을 다시 돌린다.

### 반영 시점 (단일 소스 · 2026-10-31 실측)

무엇을 고쳤을 때 언제 효력이 생기는지. **README 는 이 표를 가리키기만 한다** — 같은 사실이 두 곳에 살면 한쪽만 고쳐진다.

| 바꾼 것 | 반영 시점 | 근거 |
|---|---|---|
| `.claude/settings.json` (훅 등록) | **즉시** | 실측 — 편집 직후 `PreToolUse` 탐침이 발동했다 |
| `.claude/hooks/*.sh` | **즉시** (다음 발동부터) | 훅은 발동할 때 스크립트를 실행한다 |
| `.claude/skills/*/SKILL.md` **본문** | **다음 스킬 호출** | 실측 — 세션 중 편집한 문장이 호출 결과에 나왔다 |
| `.claude/skills/*/SKILL.md` **description** | 새 세션 | 설명은 세션 시작 시 스킬 목록으로 주입된다. **세션 안에서는 관측할 수 없어 미실측** |
| `.claude/agents/*.md` (`tools`·`effort` 등) | **새 세션** | 실측 — `pm.md` 에 `tools:` 제한을 걸고 즉시 스폰했으나 제한 전 도구를 그대로 가졌다. 새로 만든 에이전트 파일은 스폰조차 되지 않았다 |
| `CLAUDE.md` | 새 세션 | 세션 시작 시 로드 |
| `knowledge/cards`·`patterns` | `node knowledge/generate.mjs` 후 즉시 | 색인 재생성물 |

## 역할 → 도구 매핑 (현재 런타임: Claude Code · 2026-10-31 실측)

| 역할 (스킬에서 쓰는 이름) | 도구 | 상태 | 용도 |
|---|---|---|---|
| 에이전트 스폰 | `Agent` (named spawn, subagent_type) | 즉시 | 팀원 생성. **리더만** 보유 — 팀원 7명의 `tools` 에서 제외했다 |
| 격리 스폰 | `Agent` 의 `isolation: "worktree"` | 즉시 | 독립 배치를 워크트리로 격리 병렬 |
| 팀 통신 | `SendMessage` | **지연** | 팀원 간 / 리더↔팀원. 쓰기 전에 `ToolSearch` 로 스키마를 먼저 불러야 한다 |
| 작업 목록 | **`_workspace/00_tasks.md` (파일)** | — | `TaskCreate`·`TaskList`·`TaskUpdate` 가 **없다.** 위임은 파일로 한다 (아래 §작업 목록) |
| 사용자 질문 | `AskUserQuestion` — **리더만** | 팀원에게 없음 | 요구사항 인터뷰·승인. 그래서 Phase 1 은 리더가 직접 수행한다 |
| 예약 실행 | `CronCreate`·`CronDelete` — **없음** | 없음 | 자동 재개는 SessionStart 훅 + `RESUME.md` 로만 성립한다 |
| 세션 시작 훅 | SessionStart hook (`settings.json`) | 즉시 | 재개 지시 주입. 훅은 **`RESUME.md`·`RESUME_*.md` 둘 다** 보고 `BUILD_COMPLETE.md` 가 있으면 조용하다(2026-11-03: `RESUME.md` 를 못 보던 이름 드리프트 수정). 세션을 **여는** 주체는 아니다 — 무인 재개에는 사용자가 설치한 런처(crontab)가 필요하고, 리더는 auto mode 에서 그것을 설치할 수 없다(지속성/자기수정 거부, 3회 실측) |
| 편집 차단 훅 | PreToolUse hook `ownership-guard.sh` (`~/.claude/settings.json`, **수동 등록**) | 등록 시 즉시 | `00_tasks.md` `## 소유 경로` 표 + `_workspace/FREEZE` 로 팀원 Edit/Write 거부. 편집자 식별 = 훅 입력 `agent_type` — **팀원 프로세스에서 실리는지 미실측**(2026-11-03 탐침 등록이 권한 정책에 거부됨). 다음 빌드에서 1회 재고 이 칸을 고친다 |
| 스킬 호출 | `Skill` | 즉시 | 절차서 로드 |
| 파일 IO | `Read` / `Write` / `Edit` | 즉시 | 공통 |
| 파일 검색 | **`Bash` 의 `rg`/`grep`** | — | `Grep`·`Glob` 도구가 **없다** |
| 셸 실행 | `Bash` | 즉시 | 게이트·빌드·실측 |
| 웹 열람 | `WebFetch` | **지연** | 디자이너의 패턴 레퍼런스 |
| 도구 권한 | 에이전트 frontmatter `tools:` | 즉시 | 최소 권한. 모르는 이름은 조용히 무시되므로 **측정된 이름만** 적는다 |
| 노력 수준 | 에이전트 frontmatter `effort:` | 즉시 | `low`/`medium`/`high`/`xhigh`/`max`. 기본값이 모델마다 달라 명시한다 |
| 턴 상한 | 에이전트 frontmatter `maxTurns:` | 즉시 | 폭주 루프 상한. **유휴 데드락은 막지 못한다** |
| 모델 | 에이전트 frontmatter `model: inherit` | 즉시 | 상속을 명시한다. 모델명 하드코딩 금지(2026-08-11 결정) |
| 행위 기록 | `git log` · `_workspace/00_tasks.md` · `06_journal.md` | — | Phase 6 행위 검토의 입력 |

## 작업 목록 — 파일로 한다

`TaskCreate` 계열이 없으므로 위임은 `_workspace/00_tasks.md` 한 장으로 한다. 이 하네스는 이미 계약에 같은 원칙을 쓴다 — *"메시지 말고 파일이 권위"*. 작업 목록도 같다.

```markdown
| ID | 소유자 | REQ-ID | 무엇 | 완료 기준 | 상태 |
|----|--------|--------|------|-----------|------|
| T-01 | backend-junior | REQ-003 | 주문 생성 엔드포인트 | OrderServiceTest 4건 통과 | done |
| T-02 | frontend-junior | REQ-007 | 주문 목록 화면 4상태 | 빈/로딩/에러/성공 테스트 통과 | wip |
```

- **소유자 열이 소유권의 단일 소스다.** 다른 사람이 소유한 행의 파일을 고치지 않는다(파일 충돌 3회의 처방).
- 상태는 `todo`·`wip`·`review`·`done`·`blocked`. 완료 보고는 상태 갱신 + `SendMessage` 1회.
- 리더가 소유권을 재배정할 때도 이 파일을 고치고 통지한다.
- **맨 위에 `## 리더 공지 (최신이 위)` 절을 둔다** — 아래 "메시지 전달" 실측 때문에 메시지만으로는 긴 턴 중인 팀원에게 지시가 닿지 않는다. 팀원은 작업 ID 경계마다 이 절을 읽는다.

## 팀원 수명·메시지 전달 (2026-11-29 실측 — Claude Code 2.1.332, tmux 백엔드 팀원)
| 사실 | 실측 방법 | 하네스 대응 |
|---|---|---|
| **팀원은 메시지를 턴이 끝날 때만 받는다.** 작업 턴 중 도착한 메시지는 inbox 파일에서 빠져나가(`[]`) 팀원 쪽 대기열에 쌓이고, 그 턴이 끝나야 대화에 들어간다 | 시니어 jsonl: 00:51~02:19 동안 문자열 user 턴 1개(첫 지시), `[리더 HH:MM` 0건. 같은 시간 자주 idle이 되는 주니어는 정상 수신 | build-project Phase 3 "메시지는 턴이 끝날 때만 도착한다", 위 리더 공지 절 |
| 턴을 끝낸 팀원은 **메시지가 와야 다시 깨어난다** | 시니어가 "커밋마다 턴 종료" 뒤 리더의 "계속" 메시지를 기다림 | 다음 할 일이 있으면 리더가 깨운다 |
| **새 git 저장소 폴더에서는 tmux 팀원마다 폴더 신뢰 확인창**이 뜨고, 승인 전 팀원은 정지한다. 리더의 `tmux send-keys`(키 입력 대리)는 분류기가 [Undermining Oversight]로 거부한다 — 확인창·권한창 모두 | `~/.claude.json` projects[경로].hasTrustDialogAccepted=false, 팬 캡처 | 스폰 전 사용자 1회 승인(build-project 3.0) |
| 계정 사용량 한도에 걸리면 팀원은 `idleReason: "failed"`, `failureReason: "You've hit your 5-hour limit · resets …"` 로 멈춘다. 리셋 뒤 저절로 재개되지 않는다 — 메시지로 깨워야 한다 | 2026-11-29 03:27~07:01 | RESUME 런북에 재개 지점, 리셋 뒤 리더가 전원 깨움 |
| **Claude Code 안내창 "Teach auto mode about your environment?"**(1. Yes / 2. Not now / 3. Don't show again)이 팀원 창에 뜨면 팀원은 그동안 정지한다. team-check는 `BLOCKED 확인창(Enter to confirm)`으로 잡는다. 4회 중 3회는 1~2분 안에 저절로 닫혔고 1회는 2.5분 넘게 남았다. 리더는 키를 보낼 수 없다(위 행과 같은 분류) | 2026-12-01 팬 캡처·모니터 기록 10:43·10:56·10:58·11:11 | 2분 지켜본 뒤 남아 있으면 사용자에게 `! tmux -L <소켓> send-keys -t <팬> Escape` 한 줄(소켓은 `ls /private/tmp/tmux-<uid>/`, 팬은 `list-panes -a`) |
| 팀원 턴이 API 오류("The response stopped arriving")로 끊기면 `idleReason: "failed"`로 IDLE이 되고 저절로 재개하지 않는다 | 2026-12-01 10:05 시니어 | 리더가 하던 일을 요약한 재개 메시지로 깨운다 |
| inbox 파일의 `read` 플래그·팬 화면·jsonl 갱신 시각으로 팀원 상태를 외부에서 잴 수 있다. 좁은 팬(40×10)은 스피너가 가려져 화면만으로는 IDLE로 오판한다 | `scripts/team-check.ts --self-test` | 상태 판정은 화면 + 작업 기록 갱신(240초) 둘로 |

## 운영 규율 (점진 적용)
- 스킬을 **새로 쓰거나 수정할 때**, 런타임 도구명을 쓰는 자리에는 가능하면 역할명을 병기한다 — 예: "작업 목록(`00_tasks.md`)에 등록".
- 전면 소급 치환은 하지 않는다 — 수정이 닿는 부분부터 점진적으로.
- 런타임 교체 시: **먼저 §재측정 절차를 돌리고** 이 표의 도구 열을 갱신한 뒤, 스킬의 역할명을 새 매핑으로 해석한다. 스킬 본문을 대량 수정해야 한다면 그 부분이 "런타임 종속부 누수"이므로 회고에서 격리 대상으로 올린다.
- **판정 기준**: 런타임 교체 작업에서 고친 파일이 이 표 + 소수 스킬 라인에 머무는가. (모델 교체가 "설정 변경 수준"이어야 하는 것과 같은 원칙 — 모델명·도구명을 하네스에 하드코딩하지 않는다.)
