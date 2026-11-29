---
type: Project Knowledge Card
project: health-app-momplugi
title: 몸풀기 — 운동 전후 스트레칭 가이드 + 종목별 PR 기록 웹앱(PWA)
status: DONE
stack: [TypeScript 6, NestJS 12 + Drizzle 0.45 + PostgreSQL 18, React 19 + React Router 프레임워크 모드(사전 렌더) + Vite, TanStack Query, zod 4 계약 패키지 → OpenAPI, Vitest + Testcontainers, workbox PWA]
summary: 공개(비로그인·SEO) 가이드 26루틴·44동작·응급처치 6부위 + Google 로그인 회원의 운동 세션 상태기계와 PR 기록. 식약처 회피를 위한 웰니스 포지셔닝(금지 표현 자동 검사, 부상 정보 저장 안 함). 7인 팀, 리더 무인 진행 + 사용량 한도 정지 후 재개.
tags: [pwa, seo, prerender, nestjs, drizzle, wellness-regulation, korean, agent-team, unattended]
timestamp: 2026-11-29T00:00:00Z
---

## 핵심 결정
- **공개 페이지 = `ssr:false` + 빌드 시 사전 렌더 + 개인 경로 SPA 폴백**(ADR-0050). loader가 있는 라우트는 전부 사전 렌더해야 한다(RR 실측) → 플레이어도 noindex로 사전 렌더.
- **계약 단일 소스 = 공유 zod 패키지**(백엔드 검증·OpenAPI 생성·프론트 응답 검증 모두 같은 스키마) + gate 드리프트 검사.
- **INV-1(진행 중 세션 1개) = DB 부분 유니크 인덱스 단독**으로 지킨다 — 앱 검사를 빼도 동시성 테스트 통과로 증명.
- **PR은 저장하지 않고 매번 계산**, "먼저 남긴 기록" 판정은 `createdAt`이 아니라 DB `save_order`(같은 밀리초면 UUID 순서로 비결정적이었다).
- **가짜 Google IdP는 루프백 출처에서만 부팅**(NODE_ENV 무관) — `.env.example` 복사 배포 사고 방지.
- **웰니스 규제**: 금지 표현 검사를 콘텐츠·UI 문자열·서버 문장·응급처치 모든 문자열 필드(구조 테스트로 누락 방지)에 걸고, 응급처치 문장은 원문 유사도 테스트(LCS ≥10자 또는 3-gram ≥0.4, 10자 미만 라벨 제외)로 공공누리 4유형 원문 복사를 막는다.
- **리더 결정 D9~D20**(무인 진행 중): 검색어 포함 h1, 삭제 확인 문구는 양을 줄여 말하지 않기("남긴 기록 N개"), 홈 3클릭 도달성은 기준 완화 대신 `/moves` 페이지, 게스트 `/api/me` 401은 정상, 입력 초안은 쓴 사용자에 묶기, 전부 건너뛴 루틴에 "모두 따라 했어요"라고 말하지 않기.

## Gotcha (근본 원인)
- **TanStack Query 기본 `networkMode:'online'`은 오프라인에서 쓰기를 일시정지**한다 — "다시 시도"가 안 뜨고 복귀하면 몰래 저장. 모킹한 네트워크 오류 단위 테스트는 못 잡고 실브라우저 E2E가 잡았다 → `'always'`.
- **앱 코드가 빌드 전용 모듈(node:path를 쓰는 sw-config)을 import → dev 서버 전 화면 빈 화면.** 운영 빌드 게이트는 통과. → 브라우저 코드의 node: import 금지 lint + dev 기동 스모크.
- **ESLint flat config에서 뒤 블록의 `no-restricted-imports`가 앞 블록을 통째로 덮어** 레이어 규칙이 꺼져 있었다.
- **세션 저장소(sessionStorage)가 OAuth 왕복 + 브라우저 주도 이동(주소창·북마크와 같은 종류)이 섞이면 앞 시점으로 돌아간다**(Chrome, 원인 미확정) → 입력 초안은 localStorage + 60분 + 사용자별 키 + 로그아웃 삭제.
- **CDP 오프라인 에뮬레이션은 서비스 워커 요청에 안 걸린다** — SW 경로는 서버 프로세스 종료로만 잰다.
- **헬스-부위 CHECK 제약이 NULL에서 통과**(SQL CHECK는 NULL을 통과시킴) → 직접 SQL로 모든 CHECK를 찌르는 테스트.

## 이 빌드의 지배적 실패 (회고 핵심)
> **팀이 멈췄는데 리더가 몰랐다** — 시니어 2명이 폴더 신뢰 확인창에 75분, 메시지 미수신 1.5시간, 사용량 한도 3.5시간.

리더가 실측 없이 "설계 중"이라 보고해 사용자가 격분했다. 처방은 메모가 아니라 장치였다: 팀 상태 실측기(`scripts/team-check.ts`, 자기 검사 8/8)를 Monitor로 상시 걸자, 이후 막힘·대기·미수신을 리더가 먼저 발견했다. 관련: [[turn-boundary-messaging]] · [[checker-self-test-or-not-a-checker]]

**부수 집계**: 공유 트리 사고 6(공유 git 인덱스 혼입 3 · 공유 build 재빌드 · pkill 패턴 · Bash로 남의 파일) · 리더 착수 미확인 재배정 1 · 추정 시각 보고 3(시니어 2·리더) · 리더 대행 리뷰 6.

## v2 — 디자인·문구 다시 만들기 (2026-11-29, 인증 611f54b)
사용자: "디자인, 문구가 너무 클로드로 만든 티가 나는데 … 내가 준 디자인 사이트 참고한거 맞아?" → 레퍼런스(토스·플랜핏) 실측 토큰 표 + "AI 티" 목록(시각 V1~V14·문구 C1~C11) + 문구 가이드·덱·검사기 → A안=라이트·B안=다크(D23), 동작 그림 F2 실루엣(D24), 아이콘 교체(D27). 디자이너 충실도 대조 4라운드(13 → 10 → 6 → 0)가 테스트가 못 잡은 blocker 2·major 1을 잡았다.

### Gotcha (v2 근본 원인)
- **헤드리스 Chrome CLI `--window-size=390`은 최소 폭 500으로 배치하고 390만 잘라 찍는다** → 가짜 "가로 넘침". 모바일 폭은 CDP `Emulation.setDeviceMetricsOverride`로만.
- **React 19 + 사전 렌더: Suspense 경계 안의 fallback/자리 상자는 HTML 문서 끝의 숨은 조각으로 나가고 첫 그림 뒤(rAF)에 드러난다** → 늦게 오는 회원 영역의 자리를 잡아도 CLS가 남는다. 자리 상자는 경계 밖, 첫 그림 HTML 인라인에. 우연히 0이 나온 측정은 stylesheet 10개가 첫 그림을 막아 준 덕이었다.
- **Lighthouse·스크립트가 실행마다 새 프로필** → localStorage 힌트가 없어 "재방문"이 아니라 "첫 방문"을 잰다. 브라우저 하나 유지(`--port --disable-storage-reset`).
- **웹 서버 프록시: 브라우저가 진행 중 /api 요청을 끊으면 닫힌 응답에 `pipeline` → `ERR_STREAM_UNABLE_TO_PIPE`로 프로세스 종료**(1차 인증 통과한 결함). 정적 파일 `file.pipe(res)`는 죽지 않지만 끊기면 파일 핸들 누수.
- **시안 `mt-8`=8px, 앱 `.mt-8`=4px 단위 32px** — 이름을 그대로 옮긴 3화면이 수십 px 어긋남 → 앱 이름을 px로 + "이름 = 값" 테스트.
- **리스킨 중 클래스 이름 변경이 빌드 산출물 검사 50건을 Red로** — 검사가 `.updated` 클래스로 날짜를 찾았다. 의미 요소(`<time datetime>`)로 찾게.
- **다크 모드에서 색 리터럴 `#fff`가 흰 바탕+흰 글자**(119 버튼 대비 3.23:1, 토스트, 일시정지 표시) → 공통·화면 CSS 색 리터럴 0 테스트.

### 이 빌드의 지배적 실패
> **근거를 확인하지 않은 중계** — 리더가 팀원 측정을 두 번 사실로 사용자에게 전했다(390px 넘침, CLS 0.000), 시니어 반려 근거도 조건이 다른 측정이었다. 처방: 측정 조건 고정(`_workspace/tools/fxc-measure`), 보고에 [리더 실측]/[팀원 보고] 표시. 관련: [[measure-under-fixed-conditions]] · 공유 인덱스 혼입 4번째 → `scripts/commit-own.sh`.
