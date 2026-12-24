뉴스 요약 봇에서 같은 기사가 매일 또 저장되는 문제를 고쳤다.

- 처음에는 Firestore에 자동 ID로 저장해서, 다음 날 같은 기사가 RSS에 다시 나오면 문서가 두 개가 됐다.
- 기사 URL을 sha256으로 바꿔 앞 20자를 문서 ID로 쓰니 같은 기사는 항상 같은 문서가 됐다.
- 덤으로 저장 전에 문서가 있는지 먼저 보고, 있으면 Claude 요약도 건너뛴다. 요약 비용이 안 든다.
- 정각(7시)에 돌리면 GitHub Actions가 늦게 시작하는 날이 있어서 6시 47분으로 옮겼다.
- Firestore 문서: https://firebase.google.com/docs/firestore/manage-data/add-data
