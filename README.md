# 사내 신청 관리 (휴가 · 식대 · 비용)

Supabase + GitHub Pages로 만든 사내 신청·승인 시스템입니다.

## 파일 구성

| 파일 | 설명 |
|---|---|
| `index.html` | 웹 화면 (GitHub Pages로 배포) |
| `schema.sql` | Supabase 데이터베이스 설정 (테이블, 보안 규칙, 영수증 저장소) — 처음 설치할 때 |
| `receipts.sql` | 영수증 기능만 추가 — 이미 schema.sql(v2)을 실행해 둔 경우 |
| `meal-limit.sql` | 식대 한도 (고정 12,000원) — settings.sql로 대체됨 |
| `settings.sql` | 관리 화면 설정 (식대 1건당 최대 금액 변경) — 이미 운영 중인 경우 |
| `README.md` | 이 설명서 |

## 기능

**직원**
- 휴대폰 번호 + 비밀번호로 회원가입 / 로그인
- 휴가 · 식대 · 비용 신청, 내 신청 내역 확인, 대기 중인 신청 취소
- 식대 · 비용 신청에 영수증 첨부 (휴대폰으로 바로 촬영하거나 사진 · PDF 업로드, 최대 5장)
- 이름 · 부서 · 비밀번호 변경

**관리자**
- 신청 승인 / 반려 (의견 입력, 여러 건 일괄 승인), 첨부된 영수증 보기
- 월별 집계 (부서 · 직원별 휴가 일수, 식대 · 비용 합계) 및 엑셀(CSV) 다운로드
- 관리 화면
  - 설정: 식대 1건당 최대 금액 변경 (비워 두면 제한 없음)
  - 직원 관리: 가입 승인, 사용 중지, 관리자 지정, 비밀번호 초기화

## 설정 방법

### 1. Supabase 데이터베이스
1. Supabase 대시보드 → **SQL Editor** → New query
2. `schema.sql` 전체를 붙여넣고 아무것도 선택하지 않은 상태로 **Run**
3. "Success"가 나오는지 확인

> 이미 schema.sql(v2)을 실행해서 쓰고 있다면, 데이터를 지우지 않도록 `receipts.sql`만 실행하세요.

### 2. 휴대폰 로그인 설정
1. **Authentication → Auth Hooks → Add hook → Send SMS hook**
   - 종류: Postgres / 함수: `public.send_sms_noop`
2. **Authentication → Sign In / Providers → Phone**
   - Enable Phone provider: **켜기**
   - Confirm phone: **끄기**
3. **Allow new users to sign up**: **켜기**

### 3. index.html 연결 정보
`index.html`에서 아래 두 줄을 본인 프로젝트 값으로 바꿉니다. (Supabase 상단 **Connect** 버튼에서 확인)

```js
const SUPABASE_URL = 'https://YOUR-PROJECT.supabase.co';
const SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_YOUR_KEY';
```

> publishable 키는 공개되어도 괜찮습니다. **secret 키(`sb_secret_...`)는 절대 넣지 마세요.**

### 4. 첫 관리자 지정
웹 화면에서 회원가입한 뒤, SQL Editor에서 실행합니다.
번호는 맨 앞 0을 빼고 82를 붙입니다. (010-1234-5678 → 821012345678)

```sql
update public.profiles set role = 'admin', approved = true where phone = '821012345678';
```

### 5. GitHub Pages 배포
저장소 **Settings → Pages** → Branch: `main` / `(root)` → **Save**
1~2분 뒤 `https://사용자이름.github.io/저장소이름/` 주소로 접속할 수 있습니다.

## 참고
- 영수증을 필수로 하려면 `index.html`의 `RECEIPT_REQUIRED = { meal: false, expense: false }`에서 원하는 항목을 `true`로 바꾸세요.
- 처리(승인/반려)된 신청의 영수증은 직원이 지울 수 없도록 보존됩니다.
- 휴가 일수는 주말을 빼고 계산합니다 (공휴일은 반영하지 않음).
- 비밀번호를 잊은 직원은 관리자가 **관리 → 직원 관리 → 비밀번호 초기화**로 임시 비밀번호를 정해 줍니다.
