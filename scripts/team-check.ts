// 팀원 실제 상태 실측기 — 리더가 "진행 중"이라고 말하기 전에 돌린다.
// 사용(프로젝트 안 아무 폴더에서 — git 최상위를 루트로 잡는다): node <하네스 루트>/scripts/team-check.ts [--watch] [--self-test] [--team session-<리더 세션 ID 앞 8자>] [--expect-idle a,b]
// 출처: 2026-11-29 health-app 빌드에서 리더가 만든 도구(시니어 75분 신뢰 확인창 정지·메시지 미수신을 잡으려고). 프로젝트 루트(git 최상위, git 밖이면 cwd)로 작업 기록 폴더를 찾는다.
// 출력: 팀원별 한 줄 `이름 상태 unread=N 근거`. 상태: BLOCKED · WORKING · IDLE · DEAD · UNKNOWN
// --watch: 30초마다 재측정, 상태가 바뀐 팀원만 출력(Monitor 이벤트용). IDLE+미읽음 3분, IDLE 5분(--expect-idle a,b 제외), 전원 10분 정지도 출력.
import { readFileSync, readdirSync, statSync, openSync, readSync, closeSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';

type State = 'BLOCKED' | 'WORKING' | 'IDLE' | 'DEAD' | 'UNKNOWN';
type Verdict = { state: State; why: string };
type Member = { agentId: string; name: string; tmuxPaneId?: string };
type Team = { leadProcess: { pid: number }; members: Member[] };
type InboxMessage = { read?: boolean };

const BLOCK_PATTERNS: Array<[RegExp, string]> = [
  [/trust this folder/i, '폴더 신뢰 확인창'],
  [/Enter to confirm/i, '확인창(Enter to confirm)'],
  [/Do you want to (proceed|make this edit|create|run)/i, '권한 확인창'],
  [/❯\s*1\.\s*Yes/, '선택 확인창'],
  [/usage limit|rate limit|limit reached/i, '사용량 한도'],
  [/Please run \/login|authentication_error|OAuth token has expired/i, '인증 만료'],
];

// 막지 않는 것으로 실측된 안내창 — "❯ 1. Yes"가 있어 BLOCK_PATTERNS의 선택 확인창에 걸리므로 먼저 본다.
// 2026-12-01: 이 창이 2분 넘게 떠 있는 동안 팀원이 메시지를 받고 커밋했다(백엔드 22:27~22:33).
// 그래서 입력 대기로 보고, 작업 기록이 갱신 중이면 measure()가 WORKING으로 올린다.
// 정말 막혔다면 메시지가 안 읽힌다 — --watch의 "IDLE+미읽음 3분" 규칙이 잡는다.
const NOTICE_PATTERNS: Array<[RegExp, string]> = [[/Teach auto mode about your/i, '안내창(Teach auto mode) — 입력 대기로 봄']];

export function classifyPane(text: string): Verdict {
  const tail = text.split('\n').filter((l) => l.trim() !== '').slice(-20).join('\n');
  for (const [re, why] of NOTICE_PATTERNS) if (re.test(tail)) return { state: 'IDLE', why };
  for (const [re, why] of BLOCK_PATTERNS) if (re.test(tail)) return { state: 'BLOCKED', why };
  if (/esc to interrupt/i.test(tail)) return { state: 'WORKING', why: '작업 표시(esc to interrupt)' };
  // 좁은 팬에서는 "esc to interrupt"가 잘린다 — 진행 스피너 "Hatching… (5s" 형태로도 판정
  if (/…\s*\(\d+(\.\d+)?[smh]/.test(tail)) return { state: 'WORKING', why: '진행 스피너' };
  return { state: 'IDLE', why: '입력 대기' };
}

// 작업 기록(jsonl) 앞부분에서 팀원 이름·팀 이름을 뽑는다. 리더 본인 기록에는 둘 다 없다.
export function parseTranscriptHead(head: string): { agent: string; team: string } | null {
  const agent = /"agentName":"([^"]+)"/.exec(head)?.[1];
  const team = /"teamName":"([^"]+)"/.exec(head)?.[1];
  return agent && team ? { agent, team } : null;
}

// 팀원 이름 → 가장 최근 작업 기록의 수정 시각(ms). 좁은 팬에서 스피너가 가려져도 작업 여부를 잰다.
function transcriptMtimes(projectRoot: string, teamName: string): Map<string, number> {
  const dir = join(homedir(), '.claude', 'projects', projectRoot.replaceAll('/', '-'));
  const out = new Map<string, number>();
  for (const f of readdirSync(dir)) {
    if (!f.endsWith('.jsonl')) continue;
    const path = join(dir, f);
    const buf = Buffer.alloc(65536);
    const fd = openSync(path, 'r');
    const n = readSync(fd, buf, 0, buf.length, 0);
    closeSync(fd);
    const id = parseTranscriptHead(buf.subarray(0, n).toString('utf8'));
    if (!id || id.team !== teamName) continue;
    const mtime = statSync(path).mtimeMs;
    if (mtime > (out.get(id.agent) ?? 0)) out.set(id.agent, mtime);
  }
  return out;
}

const LOG_FRESH_MS = 240_000; // 긴 Bash(2~4분) 동안 IDLE로 오판하지 않게(QA bisect 실측)

/** 작업 기록 폴더 이름의 기준 = 프로젝트 루트. 하위 폴더에서 띄워도 같은 루트를 잡게 git 최상위 폴더를 쓰고, git 밖이면 cwd(2026-12-04: 리더 셸이 _workspace 하위에 있을 때 띄워 "측정 실패") */
function projectRootOf(cwd: string): string {
  try {
    return execFileSync('git', ['-C', cwd, 'rev-parse', '--show-toplevel'], { encoding: 'utf8' }).trim() || cwd;
  } catch {
    return cwd;
  }
}

function selfTest(): void {
  const heads: Array<[string, string | null]> = [
    ['{"type":"agent-setting"}\n{"agentName":"fe-junior-moves","teamName":"session-110ab07e"}', 'fe-junior-moves'],
    ['{"type":"mode","sessionId":"x"}', null],
    ['{"agentName":"backend-senior"}', null],
  ];
  for (const [head, want] of heads) {
    const got = parseTranscriptHead(head)?.agent ?? null;
    if (got !== want) { console.error(`FAIL parseTranscriptHead want=${want} got=${got}`); process.exit(1); }
  }
  const cases: Array<[string, State]> = [
    [' Quick safety check: Is this a project you created or one you trust?\n ❯ No, exit\n   Yes, I trust this folder\n Enter to confirm · Esc to cancel', 'BLOCKED'],
    [' Do you want to proceed?\n ❯ 1. Yes\n   2. No', 'BLOCKED'],
    // 실제 팬 캡처(2026-12-01 backend-senior-v32) — "❯ 1. Yes"가 있어도 막지 않는 안내창
    ['────────────────────────────────────────\n  Teach auto mode about your\n  environment?\n\n  Auto mode works better when it knows\n  your environment. Takes about a\n  minute.\n\n  ❯ 1. Yes', 'IDLE'],
    ['✻ Cogitating… (12s · ↑ 1.2k tokens · esc to interrupt)\n❯ ', 'WORKING'],
    ['› Message from @team-lead (ctrl+o to expand)\n✳ Hatching… (5s · ↓ 138 tokens · thought for 1s)\n❯ ', 'WORKING'],
    ['✶ Ideating… (5s · thought for 2s)\n───── @frontend-senior ─\n❯ ', 'WORKING'],
    ['✢ Running… (1m 20s · ↓ 3.1k tokens)\n❯ ', 'WORKING'],
    ['✻ Cogitated for 5m 40s · done 11:39 PM\n─── @product-designer ─\n❯ ', 'IDLE'],
    ['', 'IDLE'],
  ];
  let fail = 0;
  for (const [text, want] of cases) {
    const got = classifyPane(text).state;
    if (got !== want) { fail++; console.error(`FAIL want=${want} got=${got} :: ${JSON.stringify(text.slice(0, 60))}`); }
  }
  // 프로젝트 루트: 이 하네스 저장소의 하위 폴더(scripts)에서 잡아도 최상위와 같아야 한다
  const top = projectRootOf(join(import.meta.dirname, '..'));
  const fromSub = projectRootOf(import.meta.dirname);
  if (top !== fromSub || top === import.meta.dirname) { fail++; console.error(`FAIL projectRootOf top=${top} sub=${fromSub}`); }
  const total = cases.length + 1;
  if (fail > 0) { console.error(`self-test FAIL ${fail}/${total}`); process.exit(1); }
  console.log(`self-test PASS ${total}/${total}`);
}

function isAlive(agentId: string): boolean {
  try {
    execFileSync('pgrep', ['-f', '--', `--agent-id ${agentId}`], { stdio: ['ignore', 'pipe', 'pipe'] });
    return true;
  } catch (e) {
    const status = (e as { status?: number }).status;
    if (status === 1) return false; // pgrep: 매칭 0건
    throw new Error(`pgrep 실패(status=${status}): ${String(e)}`);
  }
}

function unreadCount(teamDir: string, name: string): number {
  const path = join(teamDir, 'inboxes', `${name}.json`);
  let raw: string;
  try { raw = readFileSync(path, 'utf8'); } catch { return 0; } // 받은 메시지가 없으면 파일이 없다
  const messages = JSON.parse(raw) as InboxMessage[];
  return messages.filter((m) => m.read !== true).length;
}

function capturePane(socket: string, pane: string): string {
  return execFileSync('tmux', ['-L', socket, 'capture-pane', '-p', '-t', pane], { encoding: 'utf8' });
}

type Row = { name: string; state: State; unread: number; why: string };

function measure(teamName: string): Row[] {
  const teamDir = join(homedir(), '.claude', 'teams', teamName);
  const team = JSON.parse(readFileSync(join(teamDir, 'config.json'), 'utf8')) as Team;
  const socket = `claude-swarm-${team.leadProcess.pid}`;
  const logs = transcriptMtimes(projectRootOf(process.cwd()), teamName);
  const rows: Row[] = [];
  for (const m of team.members) {
    if (m.name === 'team-lead') continue;
    const unread = unreadCount(teamDir, m.name);
    if (!isAlive(m.agentId)) {
      // 샌드박스 셸에서는 pgrep이 남의 프로세스를 못 본다(QA 실측) — 작업 기록이 갱신 중이면 DEAD로 단정하지 않는다
      const age = Date.now() - (logs.get(m.name) ?? 0);
      if (age < LOG_FRESH_MS) rows.push({ name: m.name, state: 'UNKNOWN', unread, why: `프로세스 조회 불가(작업 기록은 ${Math.round(age / 1000)}초 전 갱신)` });
      else rows.push({ name: m.name, state: 'DEAD', unread, why: '프로세스 없음' });
      continue;
    }
    if (!m.tmuxPaneId?.startsWith('%')) { rows.push({ name: m.name, state: 'UNKNOWN', unread, why: 'tmux 팬 아님(in-process)' }); continue; }
    try {
      const v = classifyPane(capturePane(socket, m.tmuxPaneId));
      const age = Date.now() - (logs.get(m.name) ?? 0);
      if (v.state === 'IDLE' && age < LOG_FRESH_MS) {
        rows.push({ name: m.name, unread, state: 'WORKING', why: `작업 기록 ${Math.round(age / 1000)}초 전 갱신` });
      } else rows.push({ name: m.name, unread, ...v });
    } catch (e) {
      rows.push({ name: m.name, state: 'UNKNOWN', unread, why: `팬 캡처 실패: ${String(e).slice(0, 80)}` });
    }
  }
  return rows;
}

const SKIP_DIRS = new Set(['node_modules', '.git', 'dist', 'build', 'coverage', 'shots', '.turbo', '.vite']);

// 프로젝트 트리에서 가장 최근 파일 수정 시각(ms). 팀 정지 판정용.
export function newestMtime(dir: string): number {
  let newest = 0;
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (e.isDirectory()) { if (!SKIP_DIRS.has(e.name)) newest = Math.max(newest, newestMtime(join(dir, e.name))); continue; }
    if (e.isFile()) newest = Math.max(newest, statSync(join(dir, e.name)).mtimeMs);
  }
  return newest;
}

const fmt = (r: Row): string => `${r.name} ${r.state} unread=${r.unread} ${r.why}`;
const now = (): string => new Date().toLocaleTimeString('ko-KR', { hour12: false });

// --team 이 없으면 가장 최근에 바뀐 팀(~/.claude/teams/*/config.json)을 쓴다. 고른 팀 이름을 stderr에 밝힌다.
function newestTeam(): string {
  const dir = join(homedir(), '.claude', 'teams');
  let best = { name: '', mtime: 0 };
  for (const name of readdirSync(dir)) {
    let mtime = 0;
    try { mtime = statSync(join(dir, name, 'config.json')).mtimeMs; } catch { continue; } // config 없는 폴더는 팀이 아니다
    if (mtime > best.mtime) best = { name, mtime };
  }
  if (!best.name) throw new Error(`팀이 없다: ${dir}`);
  console.error(`team-check: --team 생략 → 가장 최근 팀 ${best.name}`);
  return best.name;
}

function main(): void {
  const args = process.argv.slice(2);
  if (args.includes('--self-test')) { selfTest(); return; }
  const ti = args.indexOf('--team');
  const team = ti >= 0 ? args[ti + 1] : newestTeam();
  if (!args.includes('--watch')) { for (const r of measure(team)) console.log(fmt(r)); return; }

  const last = new Map<string, string>();
  const pending = new Map<string, string>();
  const idleSince = new Map<string, number>();
  const IDLE_WARN_MS = 5 * 60_000;
  const ei = args.indexOf('--expect-idle');
  const expectIdle = new Set(ei >= 0 ? args[ei + 1].split(',') : []);
  const idleUnreadSince = new Map<string, number>();
  const tick = (): void => {
    let rows: Row[];
    try { rows = measure(team); } catch (e) { console.log(`${now()} 측정 실패: ${String(e).slice(0, 120)}`); return; }
    for (const r of rows) {
      const key = `${r.state}|${r.unread > 0}`;
      // BLOCKED·DEAD·UNKNOWN 은 즉시, WORKING↔IDLE 은 2회 연속일 때만(화면 전환 순간 오판 억제)
      const urgent = r.state !== 'WORKING' && r.state !== 'IDLE';
      const confirmed = urgent || pending.get(r.name) === key || !last.has(r.name);
      pending.set(r.name, key);
      if (last.get(r.name) !== key && confirmed) { console.log(`${now()} ${fmt(r)}`); last.set(r.name, key); }
      if (r.state === 'IDLE' && !expectIdle.has(r.name)) {
        const since = idleSince.get(r.name) ?? Date.now();
        idleSince.set(r.name, since);
        if (Date.now() - since > IDLE_WARN_MS) { console.log(`${now()} ${r.name} 경고: ${IDLE_WARN_MS / 60_000}분째 대기 — 누군가의 답을 기다리는지 확인`); idleSince.set(r.name, Date.now()); }
      } else idleSince.delete(r.name);
      if (r.state === 'IDLE' && r.unread > 0) {
        const since = idleUnreadSince.get(r.name) ?? Date.now();
        idleUnreadSince.set(r.name, since);
        if (Date.now() - since > 180_000) { console.log(`${now()} ${r.name} 경고: 미읽음 ${r.unread}건인데 3분째 대기`); idleUnreadSince.set(r.name, Date.now()); }
      } else idleUnreadSince.delete(r.name);
    }
    if (rows.some((r) => r.state === 'WORKING')) lastActivity = Date.now();
    lastActivity = Math.max(lastActivity, newestMtime(projectRoot));
    if (Date.now() - lastActivity > STALL_MS && Date.now() - lastStallWarn > STALL_MS) {
      console.log(`${now()} 경고: 팀 전원 ${STALL_MS / 60_000}분째 작업·파일 변경 없음 (${rows.map((r) => `${r.name}=${r.state}`).join(', ')})`);
      lastStallWarn = Date.now();
    }
  };
  const STALL_MS = 10 * 60_000;
  const projectRoot = projectRootOf(process.cwd());
  let lastActivity = Date.now();
  let lastStallWarn = 0;
  tick();
  setInterval(tick, 30_000);
}

main();
