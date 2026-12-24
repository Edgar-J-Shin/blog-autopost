#!/usr/bin/env bash
# 초안 글을 draft/ 브랜치에 커밋하고 PR을 엽니다. 다시 실행해도 PR이 두 개 생기지 않습니다.
# 필요한 환경 변수: POST, BRANCH, TITLE, BASE, GH_TOKEN
set -euo pipefail

git config user.name "blog-autopost[bot]"
git config user.email "blog-autopost@users.noreply.github.com"
git checkout -B "$BRANCH"
git add -- "posts/$POST"
git commit -m "초안: $TITLE"
git push --force origin "HEAD:refs/heads/$BRANCH"

url=$(gh pr list --head "$BRANCH" --state open --json url --jq '.[0].url // empty')
if [ -z "$url" ]; then
  url=$(gh pr create --base "$BASE" --head "$BRANCH" --title "초안: $TITLE" --body-file work/pr_body.md)
fi
echo "url=$url" >> "$GITHUB_OUTPUT"
