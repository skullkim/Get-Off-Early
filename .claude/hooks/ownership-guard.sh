#!/usr/bin/env bash
# PreToolUse(Edit|Write) 훅 — 남의 소유 파일 편집과 동결 중 편집을 **도구에서** 막는다.
#
# 왜 필요한가: 소유권·동결이 문서 규율뿐이었다. 2026-06 브로커링 도입 후 재발 0 이라 훅을
# 보류했으나(retro/log 2026-08), 2026-11-03 예약 빌드에서 시니어가 주니어 소유 파일을 덮어써
# 원본이 소실됐고(미커밋이라 복구 불가), 리더 동결 중 편집으로 게이트 1회가 무효가 됐다.
# 규칙을 아는 상태에서 어겼으므로 처방은 기억이 아니라 도구다.
#
# 무엇을 보는가 (프로젝트 루트 = 편집 대상에서 위로 올라가며 처음 만나는 `_workspace/`):
#   ① `_workspace/FREEZE` 가 있으면 → 팀원의 모든 Edit/Write 거부 (리더는 통과)
#   ② `_workspace/00_tasks.md` 의 `## 소유 경로` 표 `| 경로 glob | 소유자 |` 에서 대상이
#      매칭되고 소유자 ≠ 편집자면 → 거부. 매칭이 여럿이면 가장 긴 glob 이 이긴다.
# 편집자 = 훅 입력의 `agent_type`. 없으면 리더(메인 세션)로 보고 통과한다.
#   ⚠ 미실측: 팀원 프로세스의 훅 입력에 `agent_type` 이 실리는지는 2026-11-03 탐침 등록이
#   권한 정책에 막혀 재지 못했다. 안 실리면 이 훅은 아무것도 막지 않는다(fail-open) —
#   설치 후 `--probe` 절차(README)로 반드시 1회 재고, 결과를 harness-runtime.md 에 적는다.
#
# 사용: 훅으로(stdin JSON) · `--self-test`(fixture 로 차단/통과 양방향 확인)
set -uo pipefail

PY=/usr/bin/python3

run_guard() {
    "$PY" -c '
import fnmatch, json, os, sys

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)                       # 깨진 입력은 판정하지 않는다(편집을 막지 않음)

if data.get("tool_name") not in ("Edit", "Write", "MultiEdit", "NotebookEdit"):
    sys.exit(0)
ti = data.get("tool_input") or {}
target = ti.get("file_path") or ti.get("notebook_path") or ""
if not target:
    sys.exit(0)
target = os.path.abspath(os.path.join(data.get("cwd") or os.getcwd(), target))
actor = data.get("agent_type") or ""

def find_root(p):
    d = os.path.dirname(p)
    while True:
        if os.path.isdir(os.path.join(d, "_workspace")):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent

def deny(reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": reason}}, ensure_ascii=False))
    sys.exit(0)

root = find_root(target)
if root is None or not actor:
    sys.exit(0)                       # 하네스 빌드 밖이거나 리더 — 판정 대상 아님
rel = os.path.relpath(target, root)

freeze = os.path.join(root, "_workspace", "FREEZE")
if os.path.exists(freeze):
    note = open(freeze, encoding="utf-8", errors="replace").read().strip()[:300] or "사유 미기재"
    deny(f"[소유권 훅] 리더가 트리를 동결했다(_workspace/FREEZE): {note}. "
         f"편집하지 말고 리더의 해제 통지를 기다려라. 대상: {rel}")

tasks = os.path.join(root, "_workspace", "00_tasks.md")
if not os.path.exists(tasks):
    sys.exit(0)
rows, in_table = [], False
for line in open(tasks, encoding="utf-8", errors="replace"):
    s = line.strip()
    if s.startswith("#"):
        in_table = s.lstrip("#").strip().startswith("소유 경로")
        continue
    if not in_table or not s.startswith("|"):
        continue
    cells = [c.strip().strip("`") for c in s.strip("|").split("|")]
    if len(cells) < 2 or set(cells[0]) <= set("-: ") or cells[0] in ("경로", "경로 glob"):
        continue
    rows.append((cells[0], cells[1]))

hits = [(g, o) for g, o in rows if fnmatch.fnmatch(rel, g) or rel.startswith(g.rstrip("/") + "/")]
if not hits:
    sys.exit(0)
glob, owner = max(hits, key=lambda h: len(h[0]))
if owner and owner != actor:
    deny(f"[소유권 훅] {rel} 은 {owner} 소유다(00_tasks.md 소유 경로 `{glob}`). "
         f"편집하지 말고 리더에게 상태를 보고해 소유권 재배정을 받아라 ({actor}).")
sys.exit(0)
'
}

self_test() {
    local tmp fails=0 out
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/_workspace" "$tmp/apps/mobile/app"
    cat > "$tmp/_workspace/00_tasks.md" <<'MD'
# 작업 목록
| ID | 소유자 | REQ-ID | 무엇 | 완료 기준 | 상태 |
|---|---|---|---|---|---|
| FE-82 | frontend-junior | REQ-086 | 설정 | 그린 | wip |

## 소유 경로
| 경로 glob | 소유자 |
|---|---|
| apps/mobile/app.json | frontend-junior |
| apps/mobile/app/(member)/withdraw* | frontend-junior |
| apps/mobile/ | frontend-senior |
MD
    probe() { # $1 기대(deny|allow) $2 actor $3 상대경로 $4 설명
        local json
        json="$("$PY" -c 'import json,sys; d={"tool_name":"Edit","tool_input":{"file_path":sys.argv[1]}}
if sys.argv[2]: d["agent_type"]=sys.argv[2]
print(json.dumps(d))' "$tmp/$3" "$2")"
        # stderr 를 함께 본다 — 스크립트가 깨지면 출력이 비어 "통과" 케이스가 거짓으로 통과한다(실측)
        out="$(printf '%s' "$json" | run_guard 2>&1)"
        if printf '%s' "$out" | grep -q 'Error\|Traceback'; then
            printf '  FAIL: %s (스크립트 오류: %s)\n' "$4" "$out" >&2; fails=$((fails + 1)); return
        fi
        if { [ "$1" = deny ] && printf '%s' "$out" | grep -q '"deny"'; } || { [ "$1" = allow ] && [ -z "$out" ]; }; then
            printf '  ok: %s\n' "$4"
        else
            printf '  FAIL: %s (출력: %s)\n' "$4" "${out:-<없음>}" >&2; fails=$((fails + 1))
        fi
    }
    probe deny  frontend-senior "apps/mobile/app.json"               "시니어가 주니어 소유 파일을 편집 → 거부(A1 재현)"
    probe allow frontend-junior "apps/mobile/app.json"               "소유자 본인 → 통과"
    probe deny  frontend-senior "apps/mobile/app/(member)/withdraw.tsx" "glob 매칭 → 거부(A2 재현)"
    probe allow frontend-senior "apps/mobile/app/(member)/home.tsx"  "더 긴 glob 이 없으면 디렉터리 소유자 → 통과"
    probe deny  frontend-junior "apps/mobile/app/(member)/home.tsx"  "디렉터리 접두 매칭 → 거부"
    probe allow ""              "apps/mobile/app.json"               "agent_type 없음(리더) → 통과"
    probe allow backend-senior  "README.md"                          "표에 없는 경로 → 통과"
    echo "리더 동결" > "$tmp/_workspace/FREEZE"
    probe deny  frontend-junior "apps/mobile/app.json"               "동결 중 → 소유자도 거부(A3 재현)"
    probe allow ""              "apps/mobile/app.json"               "동결 중에도 리더 → 통과"
    rm -f "$tmp/_workspace/FREEZE"
    out="$(printf 'not json' | run_guard)"
    if [ -z "$out" ]; then printf '  ok: 깨진 입력 → 판정 안 함\n'; else printf '  FAIL: 깨진 입력에 출력\n' >&2; fails=$((fails + 1)); fi
    rm -rf "$tmp"
    [ "$fails" = 0 ] && echo "ownership-guard self-test: 10/10 ok" || { echo "ownership-guard self-test: FAIL $fails" >&2; return 1; }
}

case "${1:-}" in
    --self-test) self_test ;;
    *) run_guard ;;
esac
