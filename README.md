# 네이버 블로그 글 준비 자동화 (1단계)

매일 아침 뉴스 봇 커밋과 짧은 메모로 블로그 초안을 만들어 PR로 올립니다. 머지하면 스마트에디터에 붙여 넣을 자료를 만들고 텔레그램으로 알려 줍니다.

네이버 로그인, 붙여넣기, 발행은 직접 합니다. 이 저장소는 네이버에 접속하지 않고 네이버 계정 정보도 받지 않습니다.

```
06:50 초안 만들기(Actions) → 초안 PR → 읽고 고쳐 머지 → 붙여넣기 묶음 + 알림 → 직접 붙여넣고 예약 발행
```

## 처음 한 번 설정하기

### 1. 비공개 저장소 만들기

메모에 공개하지 않을 내용이 섞일 수 있으니 **Private**으로 만드세요. 이 폴더의 파일을 숨김 폴더 `.github`까지 모두 올립니다.

```bash
cd blog-autopost
git init -b main
git add -A
git commit -m "블로그 글 준비 자동화 1단계"
git remote add origin https://github.com/<계정>/<저장소>.git
git push -u origin main
```

### 2. Secrets 넣기

저장소 **Settings → Secrets and variables → Actions → New repository secret**에서 넣습니다. 값은 채팅이나 파일에 적지 말고 여기에만 직접 넣으세요.

| 이름 | 필요한 때 | 얻는 곳 |
|---|---|---|
| `ANTHROPIC_API_KEY` | 꼭 필요 | Claude Console의 API Keys |
| `SOURCE_REPO_TOKEN` | 뉴스 봇 커밋을 쓸 때 | GitHub Settings → Developer settings → Fine-grained tokens. 뉴스 봇 저장소 하나만 고르고 권한은 **Contents: Read-only**만 |
| `TELEGRAM_BOT_TOKEN` | 알림을 받을 때 | 텔레그램에서 @BotFather에게 `/newbot` |
| `TELEGRAM_CHAT_ID` | 알림을 받을 때 | 만든 봇에게 아무 말이나 보낸 뒤 브라우저에서 `https://api.telegram.org/bot<토큰>/getUpdates`를 열어 `chat` 안의 `id` |

텔레그램 두 값이 없으면 알림만 빠지고 나머지는 그대로 돌아갑니다.

### 3. Actions가 PR을 열 수 있게 하기

**Settings → Actions → General → Workflow permissions**에서 **Allow GitHub Actions to create and approve pull requests**를 켭니다. 꺼져 있으면 초안 PR 단계에서 실패합니다.

### 4. 뉴스 봇 저장소 적기

`config.yml`의 `source.repo`에 `"계정/저장소"`를 적습니다. 비워 두면 메모만으로 글을 만듭니다.

### 5. 시험 실행

`memos/`에 메모를 하나 올리고 **Actions → 1. 매일 초안 만들기 → Run workflow**를 누릅니다.

말투를 맞추려면 직접 쓴 글 2~3편을 `style/`에 넣어 주세요.

## 매일 하는 일

1. **메모:** 떠오를 때 `memos/`에 파일을 하나 추가합니다. 쓰는 요령은 `memos/README.md`에 있습니다.
2. **승인:** 초안 PR에서 `post.md`를 읽고 고친 뒤 머지합니다. 쓰지 않을 글이면 PR을 닫습니다.
3. **게시:** 알림의 링크에서 묶음을 내려받아 압축을 풀고, PC 브라우저로 `paste.html`을 열어 순서대로 복사해 붙여 넣습니다.
4. **기록:** 올린 뒤 `meta.json`의 `status`를 `"posted"`로, `posted_url`을 글 주소로 바꿉니다. 하지 않아도 다음 글은 나옵니다.

사진을 넣으려면 PR에서 글 폴더의 `images/`에 올리고 본문에 `![설명](images/사진.jpg)`를 적습니다. 묶음을 만들 때 위치 정보를 지우고 가로 1,200px로 줄여 번호를 붙입니다.

## 알아 둘 동작

- 승인을 기다리는 초안 PR이 있으면 새 초안을 만들지 않습니다.
- 소재가 모자라거나 글이 될 내용이 없으면 그날은 건너뛰고, 이유를 Actions 실행 요약에 남깁니다.
- 이미 쓴 소재와 닫은 PR의 소재는 다시 쓰지 않습니다. 닫은 소재를 다시 쓰려면 수동 실행에서 "닫은 PR의 소재도 다시 쓰기"를 켭니다.
- 글로 쓰지 않은 커밋은 14일 동안 후보로 남습니다.
- 검사에 걸리면 한 번 다시 쓰고, 그래도 남은 문제는 PR에 적습니다. 키·토큰·이메일·전화번호 모양은 Claude에 보내기 전과 저장하기 전에 가립니다.
- 실패한 실행을 **Re-run failed jobs**로 다시 돌리면 끝난 단계는 건너뜁니다.
- 묶음은 30일 뒤 지워집니다. **2. 붙여넣기 묶음 만들기**를 글 폴더 이름으로 수동 실행하면 다시 만들어집니다.
- 안전 분류기가 본문 쓰기를 거절하면 Claude API가 다른 Claude 모델로 한 번 더 시도합니다. 끄려면 `config.yml`의 `refusal_fallback`을 `false`로 바꾸세요.

## 붙여넣기 결과에 맞춰 고치기

스마트에디터에서 깨진 것이 있으면 `naver_rules.yml`의 값만 바꿉니다.

| 깨진 것 | 바꿀 값 |
|---|---|
| 제목이 본문과 구분되지 않음 | `heading: tag` |
| 코드 줄바꿈이나 들여쓰기가 사라짐 | `code_block: pre` 또는 `table` |
| 표가 깨지거나 모바일에서 넘침 | `table: list` |
| 인용이나 목록이 사라짐 | `blockquote: plain`, `list: text` |
| 링크가 사라짐 | `link: text_url` |
| 문단 사이가 너무 넓음 | `blank_line_between_blocks: false` |

## 내 컴퓨터에서 돌려 보기

Python 3.12 이상이 필요합니다.

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt -r requirements-dev.txt
python -m pytest                 # 전체 시험
python -m tests.run_sample       # 키 없이 샘플로 전체 흐름. dist/sample에 붙여넣기 페이지가 생깁니다
```

## 파일

| 위치 | 하는 일 |
|---|---|
| `config.yml` | 저장소, 예약 시각, 모델, 분량, 금지어 |
| `naver_rules.yml` | 스마트에디터용 변환 규칙 |
| `prompts/` | 개요와 본문 프롬프트 |
| `src/collect/` | 커밋, 메모, 이미 쓴 소재 |
| `src/write/`, `src/llm.py` | 개요(Haiku 5.5), 본문(Sonnet 5.5) |
| `src/check/` | 분량, 링크, 키 모양, 금지어, 중복 검사 |
| `src/convert/`, `src/package/` | 네이버용 변환, 사진 정리, 붙여넣기 페이지와 zip |
| `src/notify/` | 텔레그램 알림 |
| `samples/`, `tests/` | 샘플 소재와 시험 |

2단계에서 할 일: 사진 자동 수집, AI 사실 검사, Batch API.
