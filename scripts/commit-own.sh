#!/usr/bin/env bash
# 공유 트리 커밋 래퍼 — 남의 소유 파일이 내 커밋에 섞이는 것을 **도구에서** 막는다.
#
# 왜: 공유 git 인덱스·작업 트리에서 여러 팀원이 일할 때, 커밋 경로를 "트리에서 바뀐 파일 전체"
# (`git diff --name-only`, `git status`)로 만들면 남의 미커밋 작업이 내 커밋에 섞인다.
# 몸풀기 빌드에서 1차 3회 + v2 1회(2026-11-29, 시니어가 주니어 2명의 미커밋 11파일을 커밋) 났다.
# Edit/Write 를 막는 ownership-guard 훅은 git commit 을 보지 못한다. 그래서 커밋 자체를 검사한다.
#
# 사용:
#   commit-own.sh --as <내 이름> -m "<메시지>" [-m "<본문>"] -- <경로>...
#   commit-own.sh --self-test
# 검사(하나라도 걸리면 커밋하지 않고 exit 1):
#   ① 경로를 하나 이상 손으로 적었는가(".", "*", 저장소 루트 금지)
#   ② 적은 경로 아래의 바뀐 파일 중 `_workspace/00_tasks.md` `## 소유 경로` 표에서 **남의 소유**인 것이 없는가
#      (소유자 칸의 첫 낱말 = 이름. 가장 긴 glob 이 이긴다. `{a,b}` 펼침 지원. 표에 없는 경로는 통과)
#   ③ 인덱스에 적은 경로 밖의 파일이 스테이징돼 있지 않은가(공유 인덱스 혼입)
#   ④ `_workspace/FREEZE` 가 있으면 `_workspace/` 밖 경로는 거부(리더 동결)
# 통과하면 `git commit -m … -- <경로>` 를 실행하고 git 출력을 **거르지 않고** 그대로 보인다
# (출력 필터가 "fatal" 을 숨겨 실패한 커밋을 놓친 사례가 있다). 종료 코드는 git 의 것.
set -uo pipefail
PY=/usr/bin/python3

check() { # $1=actor, 나머지=경로. stdout: 거부 사유 줄들(없으면 통과)
    "$PY" - "$@" <<'PYEOF'
import fnmatch, os, re, subprocess, sys
actor, paths = sys.argv[1], sys.argv[2:]
root = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip()
os.chdir(root)
bad = []
if not paths:
    bad.append("경로가 없다 — 커밋할 경로를 손으로 적어라")
for p in paths:
    if p.strip() in (".", "*", "./", "/", "") or os.path.abspath(p) == root:
        bad.append(f"경로 '{p}' 는 너무 넓다 — 내가 고친 파일만 적어라")

def expand(g):
    m = re.search(r"\{([^{}]*)\}", g)
    if not m:
        return [g]
    out = []
    for alt in m.group(1).split(","):
        out += expand(g[:m.start()] + alt + g[m.end():])
    return out

rows, in_table = [], False
tasks = os.path.join("_workspace", "00_tasks.md")
if os.path.exists(tasks):
    for line in open(tasks, encoding="utf-8", errors="replace"):
        s = line.strip()
        if s.startswith("#"):
            in_table = s.lstrip("#").strip().startswith("소유 경로")
            continue
        if not in_table or not s.startswith("|"):
            continue
        cells = [c.strip() for c in s.strip("|").split("|")]
        if len(cells) < 2 or set(cells[0]) <= set("-: ") or cells[0].startswith("경로"):
            continue
        owner = re.split(r"[\s(（]", cells[1].strip("` "), 1)[0]
        for g in re.findall(r"`([^`]+)`", cells[0]) or [cells[0]]:
            for e in expand(g.strip()):
                rows.append((e, owner))

def owner_of(rel):
    hits = [(g, o) for g, o in rows if fnmatch.fnmatch(rel, g) or rel.startswith(g.rstrip("*").rstrip("/") + "/")]
    return max(hits, key=lambda h: len(h[0])) if hits else None

def git_lines(*args):
    r = subprocess.run(["git", *args], capture_output=True, text=True)
    return [l for l in r.stdout.splitlines() if l]

changed = set()
for line in git_lines("status", "--porcelain", "--untracked-files=all", "--", *paths):
    changed.add(line[3:].split(" -> ")[-1].strip('"'))
for rel in sorted(changed):
    hit = owner_of(rel)
    if hit and hit[1] and hit[1] != actor:
        bad.append(f"{rel} 은 {hit[1]} 소유다(표 `{hit[0]}`) — 내 커밋에 넣지 마라")

staged = set(git_lines("diff", "--cached", "--name-only"))
inside = set(git_lines("diff", "--cached", "--name-only", "--", *paths)) if paths else set()
for rel in sorted(staged - inside):
    bad.append(f"{rel} 이 적은 경로 밖에서 스테이징돼 있다(공유 인덱스) — `git restore --staged {rel}` 후 다시")

if os.path.exists(os.path.join("_workspace", "FREEZE")):
    for rel in sorted(changed):
        if not rel.startswith("_workspace/"):
            bad.append(f"{rel}: 리더가 동결 중(_workspace/FREEZE) — 해제 통지를 기다려라")
for b in bad:
    print(b)
PYEOF
}

self_test() {
    local tmp fails=0
    tmp="$(mktemp -d)"
    (
        cd "$tmp" && git init -q && git config user.email t@t && git config user.name t
        mkdir -p _workspace apps/web/a apps/web/b
        cat > _workspace/00_tasks.md <<'MD'
## 소유 경로
| 경로 glob | 소유자 |
|---|---|
| `apps/web/**` | senior (2026-11-29 10:32) |
| `apps/web/{a,c}/**` (T1) | junior-a (리더 배정) |
MD
        echo 1 > apps/web/a/x.ts; echo 1 > apps/web/b/y.ts; echo 1 > apps/web/z.ts
        git add -A && git commit -qm init
        echo 2 > apps/web/a/x.ts; echo 2 > apps/web/b/y.ts
    ) || { echo "  FAIL: fixture"; return 1; }
    probe() { # $1 기대(deny|allow) $2 설명 $3 actor 나머지=경로
        local want="$1" desc="$2" actor="$3"; shift 3
        local out; out="$(cd "$tmp" && check "$actor" "$@" 2>&1)"
        if printf '%s' "$out" | grep -q 'Error\|Traceback'; then
            echo "  FAIL: $desc (스크립트 오류: $out)"; fails=$((fails + 1)); return
        fi
        if { [ "$want" = deny ] && [ -n "$out" ]; } || { [ "$want" = allow ] && [ -z "$out" ]; }; then
            echo "  ok: $desc"
        else
            echo "  FAIL: $desc (출력: ${out:-<없음>})"; fails=$((fails + 1))
        fi
    }
    probe deny  "시니어가 트리 전체 경로로 커밋 → 주니어 파일 섞임 거부(7ebcf88 재현)" senior apps/web
    probe allow "시니어가 자기 파일만"                                           senior apps/web/b/y.ts
    probe allow "주니어가 brace glob 소유 파일"                                  junior-a apps/web/a/x.ts
    probe deny  "주니어가 시니어 파일"                                           junior-a apps/web/b/y.ts
    probe deny  "경로 '.' 거부"                                                  senior .
    (cd "$tmp" && git add apps/web/a/x.ts)
    probe deny  "남이 스테이징해 둔 파일이 인덱스에 있음 → 거부"                senior apps/web/b/y.ts
    (cd "$tmp" && git restore --staged apps/web/a/x.ts)
    echo "동결" > "$tmp/_workspace/FREEZE"
    probe deny  "동결 중 앱 경로 거부"                                           senior apps/web/b/y.ts
    rm -f "$tmp/_workspace/FREEZE"
    # 커밋 동작(2026-11-30 회고): 새 파일은 지정 경로만 add, 커밋에 Committed-As 트레일러
    echo new > "$tmp/apps/web/b/new.ts"
    local cout who tracked other
    cout="$(cd "$tmp" && commit_paths senior -m "t" -- apps/web/b/new.ts 2>&1)"
    who="$(cd "$tmp" && git log -1 --format='%(trailers:key=Committed-As,valueonly)' | tr -d '\n')"
    tracked="$(cd "$tmp" && git ls-files -- apps/web/b/new.ts)"
    other="$(cd "$tmp" && git diff --name-only HEAD~1 HEAD)"
    if [ "$who" = "senior" ] && [ "$tracked" = "apps/web/b/new.ts" ] && [ "$other" = "apps/web/b/new.ts" ]; then
        echo "  ok: 새 파일만 커밋 + Committed-As: senior"
    else
        echo "  FAIL: 새 파일 커밋/트레일러 (who=${who:-<없음>} tracked=${tracked:-<없음>} 바뀐 파일=${other:-<없음>} 출력=$cout)"; fails=$((fails + 1))
    fi
    # 폴더 경로: 그 안의 새 파일이 전부 들어가고, 폴더 밖 새 파일·무시 파일은 안 들어간다
    mkdir -p "$tmp/apps/web/b/dir/sub"
    echo a > "$tmp/apps/web/b/dir/n1.ts"; echo b > "$tmp/apps/web/b/dir/sub/n2.ts"; echo c > "$tmp/apps/web/b/outside.ts"
    echo 'ignored.log' > "$tmp/.gitignore"; (cd "$tmp" && git add .gitignore && git commit -qm ignore); echo x > "$tmp/apps/web/b/dir/ignored.log"
    cout="$(cd "$tmp" && commit_paths senior -m "d" -- apps/web/b/dir 2>&1)"
    other="$(cd "$tmp" && git diff --name-only HEAD~1 HEAD | sort | tr '\n' ' ')"
    if [ "$other" = "apps/web/b/dir/n1.ts apps/web/b/dir/sub/n2.ts " ]; then
        echo "  ok: 폴더 경로 → 그 안 새 파일만(밖·무시 파일 제외)"
    else
        echo "  FAIL: 폴더 경로 새 파일 (바뀐 파일=${other:-<없음>} 출력=$cout)"; fails=$((fails + 1))
    fi
    rm -rf "$tmp"
    if [ "$fails" -eq 0 ]; then echo "commit-own 자기 검사: 통과"; else echo "commit-own 자기 검사: 실패 ${fails}건"; return 1; fi
}

# 지정 경로만 커밋한다. 아직 추적되지 않은 새 파일은 그 경로만 add 하고(남의 새 파일은 건드리지 않음),
# 행위 검토가 git만으로 "누가"를 알 수 있게 Committed-As 트레일러를 붙인다.
commit_paths() { # $1 actor, 이어서 -m <메시지>... -- <경로>...
    local actor="$1"; shift
    local m=() p=() new=() x
    while [ $# -gt 0 ]; do
        case "$1" in
            -m) m+=(-m "$2"); shift 2 ;;
            --) shift; p=("$@"); break ;;
            *) echo "commit_paths: 알 수 없는 인자 $1" >&2; return 2 ;;
        esac
    done
    # 지정 경로(파일 또는 폴더) 아래의 추적 안 된 새 파일만 모은다. 폴더 경로면 그 안의 새 파일 전부
    # (2026-12-01: 폴더 경로로 커밋하자 새 파일 17개가 빠져 그 커밋 단독으로는 클린 체크아웃이 깨졌다).
    for x in "${p[@]}"; do
        while IFS= read -r f; do
            [ -n "$f" ] && new+=("$f")
        done < <(git ls-files --others --exclude-standard -- "$x")
    done
    if [ ${#new[@]} -gt 0 ]; then git add -- "${new[@]}" || return 1; fi
    git commit "${m[@]}" --trailer "Committed-As: $actor" -- "${p[@]}"
}

if [ "${1:-}" = "--self-test" ]; then self_test; exit $?; fi

actor=""; msgs=(); paths=()
while [ $# -gt 0 ]; do
    case "$1" in
        --as) actor="$2"; shift 2 ;;
        -m) msgs+=(-m "$2"); shift 2 ;;
        --) shift; paths=("$@"); break ;;
        *) echo "알 수 없는 인자: $1 (사용: --as <이름> -m <메시지> -- <경로>...)" >&2; exit 2 ;;
    esac
done
[ -n "$actor" ] || { echo "--as <내 이름> 이 필요하다" >&2; exit 2; }
[ ${#msgs[@]} -gt 0 ] || { echo "-m <메시지> 가 필요하다" >&2; exit 2; }

reasons="$(check "$actor" "${paths[@]}")"
if [ -n "$reasons" ]; then
    echo "[commit-own] 커밋하지 않았다:" >&2
    printf '%s\n' "$reasons" | while IFS= read -r r; do printf '  - %s\n' "$r"; done >&2
    exit 1
fi
commit_paths "$actor" "${msgs[@]}" -- "${paths[@]}"
